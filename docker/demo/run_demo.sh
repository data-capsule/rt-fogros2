#!/bin/bash
# FogROS2-PLR headless demo (one container, no external infrastructure):
#   - local STUN server (replaces defunct 3.18.194.127:3478)
#   - local fogrs-signaling server (replaces defunct 20.172.64.185:8000)
#   - 3 SGC routers (sgc_launch/sgc_router + Rust gdp-router), each in its own
#     ROS domain: client (ROS_DOMAIN_ID=$BASE), server A ($BASE+100), server B ($BASE+101)
#   - bench add_three_ints_service in each server domain
#   - phase 1: N requests from the client domain, fanned out by SGC to both servers
#   - phase 2: server A is killed; N more requests must still be served by B
# Prints "[demo] RESULT: PASS|FAIL".
set +u
N=${DEMO_REQUESTS:-10}
BASE=${ROS_DOMAIN_ID:-94}
D_CLIENT=$BASE; D_A=$((BASE+100)); D_B=$((BASE+101))
LOG=/tmp/demo_logs; mkdir -p $LOG
CFG_DIR=/fog_ws/rt-fogros2/docker/configs
CFG=plr-demo.yaml
export PATH="/root/.cargo/bin:$PATH"
export ROS_LOCALHOST_ONLY=1
export RUST_LOG=${RUST_LOG:-info}
source /opt/ros/humble/setup.bash
source /fog_ws/install/setup.bash
cd /fog_ws

IP=$(hostname -I | awk '{print $1}')
export SGC_STUN_SERVER_ADDRESS="${SGC_STUN_SERVER_ADDRESS:-$IP:3478}"
echo "[demo] container IP $IP; STUN $SGC_STUN_SERVER_ADDRESS; domains client=$D_CLIENT A=$D_A B=$D_B"

python3 /fog_ws/rt-fogros2/docker/demo/stun_server.py 0.0.0.0 3478 > $LOG/stun.log 2>&1 &
/fog_ws/rt-fogros2/fog_rs/target/release/fogrs-signaling > $LOG/signaling.log 2>&1 &
sleep 2

router() {  # $1 domain, $2 whoami
  ROS_DOMAIN_ID=$1 setsid ros2 run sgc_launch sgc_router --ros-args \
    -p config_path:=$CFG_DIR -p config_file_name:=$CFG -p whoami:=$2 -p release_mode:=true \
    > $LOG/router_$2.log 2>&1 &
  echo $!
}
service() {  # $1 domain, $2 tag
  ROS_DOMAIN_ID=$1 setsid ros2 run bench add_three_ints_service > $LOG/service_$2.log 2>&1 &
  echo $!
}

RA=$(router $D_A machine_server_a); SA=$(service $D_A a)
RB=$(router $D_B machine_server_b); SB=$(service $D_B b)
sleep 8
RC=$(router $D_CLIENT machine_client)
sleep 10

echo "[demo] ===== phase 1: both servers up, $N requests ====="
ROS_DOMAIN_ID=$D_CLIENT timeout 300 python3 /fog_ws/rt-fogros2/docker/demo/plr_client.py $N 120 | tee $LOG/client1.log
P1=$(grep -o 'SUMMARY ok=[0-9]*' $LOG/client1.log | grep -o '[0-9]*$'); P1=${P1:-0}

echo "[demo] ===== phase 2: killing server A (router + service), $N more requests ====="
kill -TERM -- -$RA -$SA 2>/dev/null
# kill only server A's Rust router: the one launched with SGC_API_PORT=3000+D_A
for p in $(pgrep -f "gdp-router router"); do
  grep -qz "SGC_API_PORT=$((3000+D_A))" /proc/$p/environ 2>/dev/null && kill $p
done
sleep 5
ROS_DOMAIN_ID=$D_CLIENT timeout 300 python3 /fog_ws/rt-fogros2/docker/demo/plr_client.py $N 30 | tee $LOG/client2.log
P2=$(grep -o 'SUMMARY ok=[0-9]*' $LOG/client2.log | grep -o '[0-9]*$'); P2=${P2:-0}

echo "[demo] ===== router-side evidence ====="
for f in $LOG/router_*.log; do
  echo "--- $(basename $f): $(grep -c '^REQUEST,' $f) request fan-outs, $(grep -c '^RESPONSE,' $f) first responses forwarded, $(grep -c '^RESPONSE-DUP' $f) duplicate responses dropped, $(grep -c 'found visible address' $f) STUN candidates"
done
echo "[demo] served by A: $(grep -c 'Incoming request' $LOG/service_a.log), by B: $(grep -c 'Incoming request' $LOG/service_b.log)"
echo "[demo] phase1 ok=$P1/$N phase2 (A down) ok=$P2/$N"
if [ "$P1" = "$N" ] && [ "$P2" = "$N" ]; then echo "[demo] RESULT: PASS"; RC_=0; else echo "[demo] RESULT: FAIL"; RC_=1; fi
[ -n "${DEMO_VERBOSE:-}" ] && tail -n 40 $LOG/*.log
exit $RC_
