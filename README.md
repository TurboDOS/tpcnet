# tpcnet: TurboDOS/PC on MS-DOS over a packet driver, served by tdfsd

An MS-DOS PC with an NE2000 (or any card with a DOS packet driver) uses
tdfsd drives and programs through the original TurboDOS/PC 1.08 redirector.
Design notes: [DESIGN.md](DESIGN.md).

## Pieces

| File | What it is |
|---|---|
| `src/tpcpkt.asm` → `TURBOPC.DRV` | TurboDOS/PC network driver: tdfsd link protocol in raw Ethernet frames (EtherType 0x88B5) through the packet driver |
| `src/tpcname.asm` → `TPCNAME.COM` | small TSR that answers INT 21h AH=60h (truename) for the remote drives, so DOS 3.31 COPY works |
| `tdfsd/` (branch `tpc-polled-peer`) | tdfsd with the server-side changes TurboDOS/PC needs (see below) |
| `run/`, `tools/` | QEMU test rig |

## On the PC

```
NE2000 0x60 3 0x300     (packet driver: INT 60h, IRQ, I/O base)
TURBOPC2                (loads TURBOPC.DRV from the current drive)
TURBOPC3                (needed on DOS 3.x to run programs from remote drives)
TPCNAME
```

Remote drives start after LASTDRIVE (DOS 3.31 default E:, so F: is tdfsd A:,
G: is tdfsd B:, and so on, 8 drives). The PC is network address 0x0100,
tdfsd 0x0101. All of this is in the network parameter block in
`tpcpkt.asm`; the header at offset 2 ("TPCPKT") holds the packet driver INT
(0 = search 60h-80h), a fixed tdfsd MAC (0 = learn it) and the HELLO flags.
Don't run CFGTPC on this TURBOPC.DRV: it is not the ICM driver.

## On tdfsd

`ether = eth0` (real NIC, CAP_NET_RAW) or `ether = udp:HOST:PORT` (QEMU), as
for the CKTNE2 slaves. Use the `tpc-polled-peer` branch:

* HELLO flags bit 0 marks a polled peer. TurboDOS/PC only runs the link
  while DOS is in a network call, so tdfsd must not PING it or drop its
  sessions after 8 s of silence.
* MKDIR's "." and ".." entries are stored as hidden host files `.TPCDOT`
  and `.TPCDOTDOT` in the sub-directory's user area (host directory `n`).
* The user number a sub-directory entry points to is its last-record byte
  count (set by C30 with f6, read back by T44 BL=1 in CR). Empty host files
  keep it in the `user.turbodos.lrbc` xattr.

## Test rig (QEMU)

```
./build.sh                 # TURBOPC.DRV and TPCNAME.COM into build/ and cdrive/
run/start-tdfsd.sh         # own tdfsd on UDP 7110, drives in srv/
run/restart.sh             # DOS 3.31 floppy, C: = cdrive/, packet driver loaded
tools/dosctl.py run 'turbopc2' 'turbopc3' 'tpcname' 'dir f:'
tools/trace.py run/trace.txt   # decode tdfsd's frame trace
```

`cdrive/` needs the TurboDOS/PC files and `ne2000q.com`: the isa8_eth
NE2000.COM with its 186 check forced off (byte at file offset 0x199F = 0).
On a 386 it uses `rep outsw` while the card is in byte mode, which QEMU's
ne2k_isa can't take, so every send fails. Real 8-bit cards are fine.

## Tested (QEMU, DOS 3.31)

DIR, TYPE, COPY in all directions (local/remote, remote/remote, into
remote directories, 80 KB binary byte-identical), MD, CD, RD,
sub-directories, DEL, and running programs (PRINT.COM, GW-BASIC) from
remote drives.

Not yet: remote printing (TURBOPRN, spooling), record locking with SHARE,
a real PC on real Ethernet, and link protocol version 2 (ACK carried in
DATA: half the frames per request).
