#!/bin/sh
# Build TURBOPC.DRV, TPCRDR.COM, NET.COM and TPCNAME.COM into build/
# and copy them to the test C: drive.
set -e
cd "$(dirname "$0")"
NASM=${NASM:-$HOME/src/turbodos-lab/tools/bin/nasm}
mkdir -p build
$NASM -f bin -i src/ -o build/TURBOPC.DRV -l build/tpcpkt.lst src/tpcpkt.asm
cp build/TURBOPC.DRV cdrive/turbopc.drv
$NASM -f bin -i src/ -o build/TPCRDR.COM -l build/tpcrdr.lst src/tpcrdr.asm
cp build/TPCRDR.COM cdrive/tpcrdr.com
$NASM -f bin -i src/ -o build/NET.COM src/net.asm
cp build/NET.COM cdrive/net.com
$NASM -f bin -o build/TPCNAME.COM src/tpcname.asm
cp build/TPCNAME.COM cdrive/tpcname.com
ls -l build/TURBOPC.DRV build/TPCRDR.COM build/NET.COM build/TPCNAME.COM
