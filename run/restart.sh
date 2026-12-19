#!/bin/sh
# restart the DOS VM and get to a C> prompt with the packet driver loaded
cd "$(dirname "$0")/.."
T=tools/dosctl.py
[ -f run/qemu.pid ] && kill $(cat run/qemu.pid) 2>/dev/null; sleep 1
setsid run/qemu-dos.sh -pidfile run/qemu.pid > run/qemu.log 2>&1 &
sleep 4; $T type '\n'; sleep 0.5; $T type '\n'; sleep 1
$T type 'c:\nne2000q 0x60 5 0x300\ncls\n'; sleep 2
