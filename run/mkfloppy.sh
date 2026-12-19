#!/bin/sh
# Build a bootable MS-DOS 3.31 floppy with the packet driver and TurboDOS/PC:
#   run/mkfloppy.sh OUT.img [IRQ]          TurboDOS/PC (TURBOPC2/3, TPCNAME)
#   RDR=1 run/mkfloppy.sh OUT.img [IRQ]    TPCRDR instead (LASTDRIVE=Z)
# Needs images/MSDOS331.img and, in cdrive/, ne2000q.com and the TurboDOS/PC
# files (turbopc2/3.com); build.sh puts turbopc.drv and tpcname.com there.
set -e
cd "$(dirname "$0")/.."
OUT=$1; IRQ=${2:-5}
F="python3 tools/fat12.py $OUT"
cp images/MSDOS331.img "$OUT"
for f in ne2000q.com turbopc.drv turbopc2.com turbopc3.com tpcname.com tpcrdr.com; do
    $F put cdrive/$f $(echo $f | tr a-z A-Z)
done
T=$(mktemp -d)
if [ -n "$RDR" ]; then
printf 'FILES=20\r\nBUFFERS=10\r\nLASTDRIVE=Z\r\n' > $T/CONFIG.SYS
printf '@ECHO OFF\r\nPROMPT $P$G\r\nNE2000Q 0x60 %s 0x300\r\nTPCRDR\r\nCTTY AUX\r\n' "$IRQ" > $T/AUTOEXEC.BAT
else
printf 'FILES=20\r\nBUFFERS=10\r\n' > $T/CONFIG.SYS
printf '@ECHO OFF\r\nPROMPT $P$G\r\nNE2000Q 0x60 %s 0x300\r\nTURBOPC2\r\nTURBOPC3\r\nTPCNAME\r\nCTTY AUX\r\n' "$IRQ" > $T/AUTOEXEC.BAT
fi
$F put $T/CONFIG.SYS CONFIG.SYS
$F put $T/AUTOEXEC.BAT AUTOEXEC.BAT
rm -r $T
$F ls | tail -1
