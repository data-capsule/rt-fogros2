---
venue: ICRA
year: 2025
repo: data-capsule__rt-fogros2
url: https://github.com/data-capsule/rt-fogros2
commit: 8550244
paper: "FogROS2-PLR: Probabilistic Latency-Reliability for Cloud Robotics"
languages: Rust, Python
ros: ROS 2 Humble
upstream_docker: "Dockerfile broken (release.Dockerfile: cargo cannot resolve librice 0.0.4 because librice-proto 0.0.4 is yanked and the workspace has no Cargo.lock)"
replication_files: docker/Dockerfile.demo, docker/cargo-lock-seed.toml, docker/configs/plr-demo.yaml, docker/demo/run_demo.sh, docker/demo/plr_client.py, docker/demo/stun_server.py
base_image: ros:humble
gpu_required: "no"
data: none
demo: one container runs a local STUN and signaling server plus 3 SGC routers (client and 2 redundant AddThreeInts servers, each in its own ROS domain); 10 requests with both servers up, then server A is killed and 10 more requests are sent
run_command: docker build --progress=plain -f docker/Dockerfile.demo -t osrr/data-capsule__rt-fogros2:demo . && docker run --rm --name osrr_fogros2plr -e NVIDIA_VISIBLE_DEVICES=void -e ROS_DOMAIN_ID=94 osrr/data-capsule__rt-fogros2:demo
result: partial
result_detail: "20/20 cross-domain service calls answered through SGC (phase 1: 10/10 answered by both servers 6/4, phase 2 with server A killed: 10/10 by B); each request fanned out to both servers, first response forwarded, 40 duplicate responses dropped by GUID; RTT about 6 ms"
fixes: seeded Cargo.lock with yanked librice-proto 0.0.4; patched image copy of fogrs-core udp.rs so the hard-coded STUN server (offline 3.18.194.127:3478) is read from SGC_STUN_SERVER_ADDRESS; local minimal STUN server; local fogrs-signaling instead of offline 20.172.64.185:8000 (set in demo YAML); skipped realsense/rtabmap apt packages; added lsof (needed by sgc_node)
image_size: 5.3 GB
build_minutes: 6
work_minutes: 60
date: "2026-12-11"
---

## Summary

rt-fogros2 is the code of FogROS2-PLR, built on FogROS2-SGC. A Rust router (`gdp-router`) proxies ROS 2 topics and services between separate ROS networks that share a task certificate. Peers find each other through a signaling server and STUN, then connect over KCP/UDP, one socket per network interface. The PLR part sends each service request to every running server over every connection, forwards the first response to the robot and drops later duplicates by GUID. A replica can fail and the robot is still served.

The upstream `release.Dockerfile` no longer builds: cargo cannot resolve a dependency that has been yanked from crates.io. Both Berkeley servers the code depends on are also offline: the signaling server 20.172.64.185:8000 and the STUN server 3.18.194.127:3478, which is hard-coded. `docker/Dockerfile.demo` reproduces the upstream build and fixes these three problems. The demo runs everything in one container, with no outside infrastructure. All 20 service calls succeeded, and calls kept succeeding after one of the two servers was killed. CPU only; there is no GPU path.

## Repository

- `fog_rs/`: Cargo workspace with no lockfile. It holds `gdp-router` (fogrs-core: REST API, ROS bridge via the r2r fork `KeplerC/r2r@85f6ab046`, routing manager, service FIB with request fan-out and duplicate suppression), `fogrs-signaling` (TCP signaling server), a vendored `fogrs-kcp`, and common/utils crates.
- `sgc_launch/`: the `sgc_router` ROS node. It generates crypto, runs `cargo build`, starts `gdp-router router`, and applies the YAML state machine and assignment through REST. Also `sgc_policy_scheduler`, `sgc_time_analyzer` (profiling/latency-bound switching) and `configs/*.yaml`.
- `sgc_msgs/`, `examples/` (`bench` package: talker/listener, add_three_ints client/service, profiler, launch files).
- Upstream Docker: `release.Dockerfile` and `dev.Dockerfile` (ros:humble + rustup), and `docker-compose.yaml`, which references a `./Dockerfile` that does not exist.

## Steps

1. Read the README and code. The active network path needs only the signaling server (`SGC_SIGNAL_SERVER_ADDRESS`, or `addresses.signaling_server_address` in the YAML) and STUN (`get_socket_stun`, hard-coded to `3.18.194.127:3478`). Redis (RIB) appears only in unused code. Checked both Berkeley endpoints: TCP 20.172.64.185:8000 refused the connection, and the STUN binding request timed out.
2. Built the upstream `release.Dockerfile` without changes. apt, rustup and colcon (6 packages) succeeded. `cargo build --release` failed:
   ```
   error: failed to select a version for the requirement `librice-proto = "^0.0.4"`
     version 0.0.4 is yanked
   required by package `librice v0.0.4` ... of package `fogrs-core`
   ```
   Both librice-proto versions (0.0.4 and 0.0.5) are yanked, and `librice = "^0.0.4"` pins librice to exactly 0.0.4.
3. Fix: `docker/cargo-lock-seed.toml` is a partial `Cargo.lock` that lists only `librice-proto 0.0.4`, with its checksum from the crates.io index. Cargo accepts a yanked version when it is already locked and resolves everything else. Checked with `cargo fetch` in `rust:latest`, then the full build: Rust 1.100.1, `gdp-router` built in 1m48s and `fogrs-signaling` in 27s. There were warnings only, and no source changes were needed for current crate versions.
4. Wrote `docker/Dockerfile.demo` (FROM ros:humble). It uses the same apt/pip/rustup steps as upstream, minus realsense/rtabmap. It copies the sources (docker/ last), runs colcon build, and patches the image copy of `fogrs-core/src/network/udp.rs` with `sed` so the STUN address comes from `SGC_STUN_SERVER_ADDRESS` (the upstream file is unchanged). It then builds `gdp-router` and `fogrs-signaling` and pre-generates the `test_cert` crypto. It also adds `lsof`, which `sgc_node.py` calls.
5. Demo pieces:
   - `stun_server.py`: a minimal RFC 5389 binding responder (XOR-MAPPED-ADDRESS plus FINGERPRINT), bound on the container IP.
   - `configs/plr-demo.yaml`: the `/add_three_ints` service, with one `client` and two `server` machines. It points the signaling server at 127.0.0.1:8000.
   - `plr_client.py`: a bounded version of the upstream `add_three_ints_client`.
   - `run_demo.sh`: starts the 3 routers in ROS domains 94, 194 and 195 with `ROS_LOCALHOST_ONLY=1`, so DDS cannot connect them directly and only SGC can. It also starts the services in 194 and 195, then runs phase 1, kills server A's router process group and service, and runs phase 2.
6. The first run aborted because of `set -u`: `/opt/ros/humble/setup.bash: AMENT_TRACE_SETUP_FILES: unbound variable`. Removed it. The second run gave PASS. Improved the router-side counters (RESPONSE / RESPONSE-DUP) and ran it again: PASS, in 36 s total.

## Result

```
[demo] container IP 172.17.0.2; STUN 172.17.0.2:3478; domains client=94 A=194 B=195
[demo] ===== phase 1: both servers up, 10 requests =====
[client] req 0: 0+1+2=3 from 816602cb29c157 in 1.7 ms
[client] req 4: 4+5+6=15 from 816602cb29c1407 in 6.3 ms
...
[client] latency ms: mean=5.8 median=6.3 max=6.6
[client] answering servers: {'d8020585b444216': 6, 'd8020585b444805': 4}
[client] SUMMARY ok=10 total=10 servers=2
[demo] ===== phase 2: killing server A (router + service), 10 more requests =====
[client] latency ms: mean=5.7 median=6.1 max=6.8
[client] answering servers: {'d8020585b444216': 10}
[client] SUMMARY ok=10 total=10 servers=1
[demo] ===== router-side evidence =====
--- router_machine_client.log: 120 request fan-outs, 20 first responses forwarded, 40 duplicate responses dropped, 4 STUN candidates
--- router_machine_server_a.log: 30 request fan-outs, 10 first responses forwarded, 20 duplicate responses dropped, 2 STUN candidates
--- router_machine_server_b.log: 60 request fan-outs, 20 first responses forwarded, 40 duplicate responses dropped, 2 STUN candidates
[demo] served by A: 30, by B: 60
[demo] phase1 ok=10/10 phase2 (A down) ok=10/10
[demo] RESULT: PASS
```
(The phase-1 request lines above come from the first passing run, where server names differ. The summary lines come from the final run.)

## How to reproduce

```bash
git clone -b osrr-replication https://github.com/OpenSourceRoboticsRepos/data-capsule__rt-fogros2.git
cd data-capsule__rt-fogros2
docker build --progress=plain -f docker/Dockerfile.demo -t osrr/data-capsule__rt-fogros2:demo .
docker run --rm -e ROS_DOMAIN_ID=94 osrr/data-capsule__rt-fogros2:demo
# options: -e DEMO_REQUESTS=<n>  -e DEMO_VERBOSE=1 (dump all router/service logs)
```
Plain Docker (bridge network) is enough. No GPU, no extra capabilities and no external servers are needed; outbound internet is used only during the build (apt, rustup, crates.io, the GitHub r2r fork).

## Limitations / notes

- All machines run inside one container, and the network is a single bridge interface. The paper's experiments use real robots and cloud VMs (several regions, WiFi/Ethernet interfaces), so the paper's latency-reliability numbers are not reproduced. The demo shows the mechanism: cross-domain service proxying, fan-out to redundant servers, first-response-wins with GUID duplicate suppression, and continued service after a replica fails.
- Every server router executes each request 3 times (once per connection established over eth0/lo candidates), so the service logs show 3x the request count. This is upstream behaviour and is not changed.
- The profiling and policy-scheduler nodes (`sgc_policy_scheduler`, `sgc_time_analyzer`, `bench profiler`) were not exercised. They need extra Python packages (seaborn, sklearn, jenkspy, pynvml) and multi-machine profiling setups.
- The STUN patch is needed for any deployment, because the hard-coded STUN server is gone. Upstream could expose it as an env var or YAML field, and could commit a Cargo.lock.
- During testing, `rust:latest` was used for one `cargo fetch` check (it may have been pulled; left in place because it is a shared tag).

**Result note (reviewer):** recorded as *partial*, not *success*: the mechanism (fan-out to redundant servers, first-response-wins, failover) works, but the paper's probabilistic latency-reliability results with cloud VMs and real networks were not reproduced.
