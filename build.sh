#!/bin/sh
# Build TURBOPC.DRV and copy it to the test C: drive.
set -e
cd "$(dirname "$0")"
NASM=${NASM:-$HOME/src/turbodos-lab/tools/bin/nasm}
mkdir -p build
$NASM -f bin -o build/TURBOPC.DRV -l build/tpcpkt.lst src/tpcpkt.asm
cp build/TURBOPC.DRV cdrive/turbopc.drv
ls -l build/TURBOPC.DRV
