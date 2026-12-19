#!/bin/sh
# Boot MS-DOS 3.31 with an NE2000 (ne2k_isa 0x300 irq 3) and C: = cdrive/ via vvfat.
cd "$(dirname "$0")/.."
exec qemu-system-i386 -M pc -m 1 -display none -vga std \
  -drive file=${DOSIMG:-images/MSDOS331.img},if=floppy,format=raw,snapshot=on \
  -drive file=fat:rw:cdrive,format=raw,if=ide,index=0 \
  -boot a -monitor unix:run/mon.sock,server,nowait \
  -netdev dgram,id=n0,local.type=inet,local.host=127.0.0.1,local.port=${LPORT:-7111},remote.type=inet,remote.host=127.0.0.1,remote.port=${RPORT:-7110} \
  -object filter-dump,id=fd0,netdev=n0,file=run/net.pcap -device ne2k_isa,netdev=n0,iobase=0x300,irq=${NEIRQ:-5},mac=52:54:00:00:02:01 "$@"
