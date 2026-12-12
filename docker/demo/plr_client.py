#!/usr/bin/env python3
"""Bounded version of examples/bench/.../add_three_ints_client.py: sends N
requests to /add_three_ints (served remotely through FogROS2-SGC), records the
answering server and round-trip latency, and prints a summary."""
import sys, time, statistics, collections
import rclpy
from rclpy.node import Node
from bench_msgs.srv import AddThreeInts


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 10
    wait_service = float(sys.argv[2]) if len(sys.argv) > 2 else 120.0
    rclpy.init()
    node = Node("plr_demo_client")
    cli = node.create_client(AddThreeInts, "add_three_ints")
    t0 = time.time()
    while not cli.wait_for_service(timeout_sec=1.0):
        if time.time() - t0 > wait_service:
            print("[client] service /add_three_ints never appeared", flush=True)
            print("[client] SUMMARY ok=0 total=%d" % n, flush=True)
            return 1
    print(f"[client] /add_three_ints proxy available after {time.time()-t0:.1f}s", flush=True)
    ok, lat, servers = 0, [], collections.Counter()
    for i in range(n):
        req = AddThreeInts.Request(a=i, b=i + 1, c=i + 2)
        ts = time.time()
        fut = cli.call_async(req)
        rclpy.spin_until_future_complete(node, fut, timeout_sec=10.0)
        dt = time.time() - ts
        res = fut.result() if fut.done() else None
        if res is not None and res.sum == 3 * i + 3:
            ok += 1
            lat.append(dt * 1000)
            servers[res.server_name] += 1
            print(f"[client] req {i}: {i}+{i+1}+{i+2}={res.sum} from {res.server_name} in {dt*1000:.1f} ms", flush=True)
        else:
            print(f"[client] req {i}: FAILED (result={res})", flush=True)
        time.sleep(0.5)
    if lat:
        print(f"[client] latency ms: mean={statistics.mean(lat):.1f} "
              f"median={statistics.median(lat):.1f} max={max(lat):.1f}", flush=True)
    print(f"[client] answering servers: {dict(servers)}", flush=True)
    print(f"[client] SUMMARY ok={ok} total={n} servers={len(servers)}", flush=True)
    node.destroy_node()
    rclpy.shutdown()
    return 0 if ok == n else 1


if __name__ == "__main__":
    sys.exit(main())
