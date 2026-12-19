#!/bin/sh
# rebuild TPCRDR, reboot DOS 3.31 (LASTDRIVE=Z floppy) and load it
cd "$(dirname "$0")/.."
~/src/turbodos-lab/tools/bin/nasm -f bin -i src/ $NASMFLAGS -o build/TPCRDR.COM -l build/tpcrdr.lst src/tpcrdr.asm || exit 1
cp build/TPCRDR.COM cdrive/tpcrdr.com
DOSIMG=${DOSIMG:-images/rdr331.img} run/restart.sh
python3 tools/dosctl.py run 'tpcrdr' >/dev/null
