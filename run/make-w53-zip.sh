#!/bin/sh
# Pack TPCRDR, NET, the TurboDOS/PC print commands, tdfsd and the guide W5300.md
# into one zip for a user of the S-100 Ethernet card (W5300) with DOS.
#
#   run/make-w53-zip.sh TDFSDDIR TPCFILES [OUTDIR]
#
# TDFSDDIR is a tdfsd checkout (its origin/main is packed), TPCFILES the
# directory with the TurboDOS/PC programs. The result is
# OUTDIR/turbodos-w5300-dos-DATE.zip (default build/), DATE being that of the
# last commit; files come from the last commit. Needs nasm, zip, pandoc,
# weasyprint and python3.
set -e
cd "$(dirname "$0")/.."
tdfsd=$(cd "$1" && pwd)
tpc=$(cd "$2" && pwd)
mkdir -p "${3:-build}"
out=$(cd "${3:-build}" && pwd)
name=turbodos-w5300-dos-$(git log -1 --format=%cs)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
top=$work/$name
mkdir -p "$top/dos" "$top/linux" "$top/tdfsd" "$top/tpcnet"

# the sources, without the notes for this project's own agents and machines
git archive HEAD -- . ':!AGENTS.md' ':!CLAUDE.md' ':!patches-tdfsd' | tar -x -C "$top/tpcnet"
git -C "$tdfsd" archive origin/main -- . ':!AGENTS.md' ':!CLAUDE.md' ':!.claude' | tar -x -C "$top/tdfsd"
sed -i '/^| `AGENTS.md` |/d; /^| `patches-tdfsd\/` |/d' "$top/tpcnet/README.md" "$top/tdfsd/README.md"

# the DOS programs. Mail services refuse a zip that holds .COM files: .CO_
for p in TPCRDR NET; do
    "${NASM:-nasm}" -f bin -i "$top/tpcnet/src/" -o "$top/dos/$p.CO_" "$top/tpcnet/src/$(echo $p | tr A-Z a-z).asm"
done
for p in TURBOPRN PRINT PRINTER DATETIME; do
    cp "$tpc/$(echo $p | tr A-Z a-z).com" "$top/dos/$p.CO_"
done
# one byte in four is FF, which a card in a bad slot answers by losing two bytes
python3 - "$top/dos/FFTEST.DAT" <<'PY'
import random, sys
r = random.Random(5300)
open(sys.argv[1], 'wb').write(bytes(255 if r.random() < .25 else r.randrange(256) for _ in range(65536)))
PY
chmod 644 "$top"/dos/*

# the example configuration is the one in the guide
awk '/^listen   = none/ {on=1} on && /^```/ {exit} on' W5300.md > "$top/linux/tdfsd.conf"
test -s "$top/linux/tdfsd.conf"

cat > "$work/style.css" <<'CSS'
@page { size: Letter; margin: 20mm 18mm; @bottom-center { content: counter(page) " / " counter(pages); font: 8pt sans-serif } }
body { font: 10pt/1.4 "DejaVu Sans", sans-serif }
h1 { font-size: 17pt } h2 { font-size: 13pt; margin-top: 1.6em; border-bottom: 1px solid #999 }
h1, h2 { break-after: avoid }
code, pre { font-family: "DejaVu Sans Mono", monospace; font-size: 8.5pt }
pre { background: #f3f3f3; padding: 6pt; white-space: pre-wrap; break-inside: avoid }
table { border-collapse: collapse; width: 100% } tr { break-inside: avoid }
th, td { border: 1px solid #aaa; padding: 3pt 5pt; text-align: left; vertical-align: top }
CSS
pandoc -f gfm -t html5 -s --metadata title=" " -c "$work/style.css" W5300.md |
    sed '/<header id="title-block-header">/,/<\/header>/d; s#<title>[^<]*#<title>S-100 Ethernet card (W5300) with DOS and tdfsd#' > "$work/g.html"
weasyprint -q "$work/g.html" "$top/W5300-DOS-Guide.pdf"

sed 's/$/\r/' > "$top/README.txt" <<TXT
S-100 Ethernet card (WIZnet W5300) with DOS: Linux directories as drives
From https://github.com/TurboDOS/tpcnet  commit $(git rev-parse --short=12 HEAD)
 and https://github.com/TurboDOS/tdfsd   commit $(git -C "$tdfsd" rev-parse --short=12 origin/main)

START WITH  W5300-DOS-Guide.pdf  and don't skip part 4, the check of the card.

Tested on MS-DOS 3.31 and FreeDOS 1.4 with NE2000 cards in an emulated PC, not
yet on an S-100 machine or with the W5300 card and its packet driver.

W5300-DOS-Guide.pdf  the guide: packet driver, tdfsd, redirector, check, use
dos/                 for the DOS machine. The programs end in .CO_ because many
                     mail services refuse .COM files: REN *.CO_ *.COM
    TPCRDR.CO_         the redirector: gives DOS the drive letters
    NET.CO_            NET USE, NET TIME, NET STOP
    TURBOPRN.CO_       printing on the Linux machine, with PRINT.CO_ and
                       PRINTER.CO_ (original TurboDOS/PC commands)
    DATETIME.CO_       sets the clock (original TurboDOS/PC command)
    FFTEST.DAT         test file for part 4
linux/tdfsd.conf     example configuration
tdfsd/               the file server for Linux, as source, with its documents
tpcnet/              the source of TPCRDR and NET, with its documents

Not in the package: WIZT186.COM, the packet driver. Use the one you have.
TXT
(cd "$work" && rm -f "${out:?}/$name.zip" && zip -qr "$out/$name.zip" "$name")
echo "$out/$name.zip"
