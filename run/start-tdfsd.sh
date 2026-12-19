#!/bin/sh
# (re)start the rig's own tdfsd (UDP 7110), with a frame trace
cd "$(dirname "$0")/.."
[ -f run/tdfsd.pid ] && kill $(cat run/tdfsd.pid) 2>/dev/null; sleep 0.3
setsid tdfsd/tdfsd -c run/tdfsd.conf -vv -t run/trace.txt > run/tdfsd.log 2>&1 &
echo $! > run/tdfsd.pid
