#!/bin/sh
# FreeDOS 1.4 with an NE2000; hda = installed FreeDOS disk, hdb = cdrive/ (vvfat)
cd "$(dirname "$0")/.."
exec qemu-system-i386 -M pc -m 16 -display none -vga std \
  -drive file=${FDHDA:-images/fd14/fdhd.img},format=raw,if=ide,index=0 \
  ${FDINST:+-drive file=images/fd14/FD14LITE.img,format=raw,if=ide,index=2,snapshot=on} \
  -drive file=fat:rw:cdrive,format=raw,if=ide,index=1 \
  -boot ${FDBOOT:-c} -monitor unix:run/mon.sock,server,nowait \
  -netdev dgram,id=n0,local.type=inet,local.host=127.0.0.1,local.port=7111,remote.type=inet,remote.host=127.0.0.1,remote.port=7110 \
  -device ne2k_isa,netdev=n0,iobase=0x300,irq=5,mac=52:54:00:00:02:01 "$@"
