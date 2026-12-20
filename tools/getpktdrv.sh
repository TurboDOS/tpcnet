#!/bin/sh
# Fetch the PCI packet drivers for NIC= run/mkfloppy.sh from the FreeDOS 1.3
# repository into cdrive/ (zips kept in refs/pktdrv/, not in git):
#   e1000pkt.com  Intel E1000PKT (GPL v2, sources in the zip)
#   rtspkt.com    Realtek RTL8139 RTSPKT (from crynwr.zip)
#   pcntpk.com    AMD PCnet PCNTPK (Crynwr, GPL v1, sources in crynwr.zip)
#   undipd.com    UNDIPD 11.1: packet driver on the PXE UNDI stack the boot
#                 ROM leaves behind (any NIC, PXE boot with keeppxe only);
#                 from shikadi.net's DOS network shims page
set -e
cd "$(dirname "$0")/.."
R=https://www.ibiblio.org/pub/micro/pc-stuff/freedos/files/repositories/1.3/net
D=refs/pktdrv; mkdir -p $D cdrive
get() {
    [ -f $D/$1 ] || curl -fsSL -A 'Mozilla/5.0' -o $D/$1 $R/$1
    echo "$2  $D/$1" | sha256sum -c --quiet
}
get e1000pkt.zip a17448b2e489159fbf4d3e80679baf44613e2105f98a89b70b9868dce0e8f04c
get crynwr.zip   fd18758586d3efa7cf9cd9a69f3b61a79f2d5d5f46a97cc781a66bd28a5b5ec2
unzip -p $D/e1000pkt.zip DRIVERS/E1000PKT/E1000PKT.COM > cdrive/e1000pkt.com
unzip -p $D/crynwr.zip DRIVERS/CRYNWR/RTSPKT.COM > cdrive/rtspkt.com
unzip -p $D/crynwr.zip DRIVERS/CRYNWR/PCNTPK.COM > cdrive/pcntpk.com
[ -f $D/undipd.com ] || curl -fsSL -A 'Mozilla/5.0' -o $D/undipd.com \
    http://files.shikadi.net/malv/files/network/undi2pd/undipd.com
echo "eb669c7ca3cbcfd8589764b1596d93f8384ef0a0e39e7293085e2ccda19ca810  $D/undipd.com" | sha256sum -c --quiet
cp $D/undipd.com cdrive/undipd.com
ls -l cdrive/e1000pkt.com cdrive/rtspkt.com cdrive/pcntpk.com cdrive/undipd.com
