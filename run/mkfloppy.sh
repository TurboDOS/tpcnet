#!/bin/sh
# Build a bootable MS-DOS 3.31 floppy with the packet driver and TurboDOS/PC:
#   run/mkfloppy.sh OUT.img [IRQ]          TurboDOS/PC (TURBOPC2/3, TPCNAME)
#   RDR=1 run/mkfloppy.sh OUT.img [IRQ]    TPCRDR instead (LASTDRIVE=Z)
#   FD=1 run/mkfloppy.sh OUT.img [IRQ]     FreeDOS 1.4 with TPCRDR
#   NIC=rtl8139|pcnet|e1000 ...            a PCI card instead of the NE2000:
#     rtl8139  Realtek RTL8139 (RTSPKT)    Proxmox "Realtek RTL8139"
#     pcnet    AMD PCnet (PCNTPK)          Proxmox pcnet (qm set only)
#     e1000    Intel PRO/1000 (E1000PKT)   real 82540-82547 cards only: QEMU's
#              (and so Proxmox's) e1000 has no I/O ports, which E1000PKT needs
#     undi     any NIC, through the PXE ROM's UNDI stack (UNDIPD): only when
#              PXE-booted with memdisk keeppxe (e1000e, I219, virtio ...)
#   These have no CTTY AUX: the PC uses its own screen (a VM's console),
#   and IRQ is not used (PCI).
# FreeDOS has no serial console (FreeCOM ignores CTTY AUX input): use its screen.
# FreeDOS: images/FD14BOOT.img is a blank floppy that FreeDOS 1.4's
# "SYS C: A:" made bootable (KERNEL.SYS, COMMAND.COM); the tools in
# images/fd14/bin (ATTRIB, FC, MEM, MORE, EDIT, XCOPY, DELTREE) are
# copied from FD14LITE.img's FREEDOS\BIN.
# Needs images/MSDOS331.img and, in cdrive/, ne2000q.com and the TurboDOS/PC
# files (turbopc2/3.com); build.sh puts turbopc.drv, tpcname.com, tpcrdr.com and net.com there.
set -e
cd "$(dirname "$0")/.."
OUT=$1; IRQ=${2:-5}
case $NIC in
e1000)   PKTF=cdrive/e1000pkt.com; PKT='E1000PKT 0x60' ;;
rtl8139) PKTF=cdrive/rtspkt.com; PKT='RTSPKT 0x60' ;;
pcnet)   PKTF=cdrive/pcntpk.com; PKT='PCNTPK INT=0x60' ;;
undi)    PKTF=cdrive/undipd.com; PKT='UNDIPD 0x60' ;;
'')
    PKTF=cdrive/ne2000q.com; PKT="NE2000Q 0x60 $IRQ 0x300"; CTTY='CTTY AUX\r\n' ;;
*)  echo "NIC=$NIC: unknown" >&2; exit 1 ;;
esac
F="python3 tools/fat12.py $OUT"
T=$(mktemp -d)
if [ -n "$FD" ]; then
cp images/FD14BOOT.img "$OUT"
for f in $PKTF cdrive/tpcrdr.com cdrive/net.com images/fd14/bin/*; do
    $F put $f $(basename $f | tr a-z A-Z)
done
printf 'FILES=20\r\nBUFFERS=10\r\nLASTDRIVE=Z\r\n' > $T/CONFIG.SYS
printf '@ECHO OFF\r\nPROMPT $P$G\r\n%s\r\nTPCRDR\r\n' "$PKT" > $T/AUTOEXEC.BAT
else
cp images/MSDOS331.img "$OUT"
for f in $PKTF cdrive/turbopc.drv cdrive/turbopc2.com cdrive/turbopc3.com cdrive/tpcname.com cdrive/tpcrdr.com cdrive/net.com; do
    $F put $f $(basename $f | tr a-z A-Z)
done
fi
if [ -n "$FD" ]; then :
elif [ -n "$RDR" ]; then
printf 'FILES=20\r\nBUFFERS=10\r\nLASTDRIVE=Z\r\n' > $T/CONFIG.SYS
printf "@ECHO OFF\r\nPROMPT \$P\$G\r\n%s\r\nTPCRDR\r\n$CTTY" "$PKT" > $T/AUTOEXEC.BAT
else
printf 'FILES=20\r\nBUFFERS=10\r\n' > $T/CONFIG.SYS
printf "@ECHO OFF\r\nPROMPT \$P\$G\r\n%s\r\nTURBOPC2\r\nTURBOPC3\r\nTPCNAME\r\n$CTTY" "$PKT" > $T/AUTOEXEC.BAT
fi
$F put $T/CONFIG.SYS CONFIG.SYS
$F put $T/AUTOEXEC.BAT AUTOEXEC.BAT
rm -r $T
$F ls | tail -1
