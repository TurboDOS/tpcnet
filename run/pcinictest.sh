#!/bin/sh
# Boot a PCI-NIC floppy (NIC=rtl8139 run/mkfloppy.sh) the way a Proxmox VM
# does from pxe01: QEMU PCI NIC (DEV), the floppy loaded by memdisk, against the
# lab's tdfsd on nexus2 (UDP port 7011). Types a DIR into a file on tdfsd's
# J: and checks it arrived in ~/src/turbodos-lab/drives/E.
#   [DEV=rtl8139|pcnet|e1000] run/pcinictest.sh IMAGE [MEMDISK]
# MEMDISK: Syslinux memdisk (Debian package syslinux-common); without it the
# image boots as a plain floppy.
cd "$(dirname "$0")/.."
IMG=$1; MD=$2; LAB=$HOME/src/turbodos-lab
N=E1KTEST; MON=run/e1k-mon.sock; SHOT=run/nic-$(basename "$IMG" .img).ppm
if [ -n "$MD" ]; then BOOT="-kernel $MD -initrd $IMG -append floppy"
else BOOT="-drive file=$IMG,if=floppy,format=raw,snapshot=on -boot a"; fi
rm -f $MON "$LAB"/drives/E/[Ee]1[Kk][Tt][Ee][Ss][Tt].[Tt][Ss][Tt]
qemu-system-i386 -M pc -m 16 -display none -vga std $BOOT \
  -monitor unix:$MON,server,nowait \
  -netdev dgram,id=n0,local.type=inet,local.host=127.0.0.1,local.port=7039,remote.type=inet,remote.host=127.0.0.1,remote.port=7011 \
  -device ${DEV:-rtl8139},netdev=n0,mac=52:54:00:00:02:09 &
Q=$!
mon() { printf '%s\n' "$1" | socat - UNIX-CONNECT:$MON >/dev/null; }
keys() { python3 - "$1" <<'EOF' | socat - UNIX-CONNECT:$MON >/dev/null
import sys, time
K = {' ': 'spc', '\n': 'ret', '.': 'dot', '\\': 'backslash', ':': 'shift-semicolon', '>': 'shift-dot'}
for c in sys.argv[1]:
    print('sendkey', K.get(c) or ('shift-' + c.lower() if c.isupper() else c), flush=True); time.sleep(0.05)
time.sleep(0.3)
EOF
}
sleep 25
keys "DIR G:\\README.TXT > J:\\$N.TST
"
ok=; for _ in $(seq 20); do
    sleep 1; f=$(ls "$LAB"/drives/E/* 2>/dev/null | grep -i "/$N.tst$")
    [ -n "$f" ] && grep -q "README  *TXT" "$f" && { ok=1; break; }
done
mon "screendump $SHOT"; sleep 1
kill $Q; wait $Q 2>/dev/null
[ -n "$f" ] && { cat "$f"; rm -f "$f"; }
if [ -n "$ok" ]; then echo "$IMG ok"; else echo "$IMG FAILED (screen: $SHOT)"; exit 1; fi
