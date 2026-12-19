#!/bin/sh
# QEMU screendump of the rig VM as PNG: tools/shot.sh OUT.png
cd "$(dirname "$0")/.."
P=$(mktemp --suffix=.ppm)
python3 tools/dosctl.py hmp "screendump $P" >/dev/null 2>&1; sleep 0.5
python3 - "$P" "$1" <<'PY'
import sys,zlib,struct
d=open(sys.argv[1],'rb').read()
parts=d.split(b'\n',3); w,h=map(int,parts[1].split()); px=parts[3]
raw=b''.join(b'\0'+px[y*w*3:(y+1)*w*3] for y in range(h))
def ch(t,b): return struct.pack('>I',len(b))+t+b+struct.pack('>I',zlib.crc32(t+b))
open(sys.argv[2],'wb').write(b'\x89PNG\r\n\x1a\n'+ch(b'IHDR',struct.pack('>IIBBBBB',w,h,8,2,0,0,0))+ch(b'IDAT',zlib.compress(raw))+ch(b'IEND',b''))
PY
rm -f "$P"
