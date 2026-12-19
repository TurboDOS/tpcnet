# tpcnet: tdfsd drives for DOS over a packet driver

An MS-DOS or FreeDOS PC with an NE2000 (or any card with a DOS packet
driver) uses the drives of a tdfsd TurboDOS file server. There are two ways:

* **TPCRDR.COM**, a new network redirector on the DOS INT 2Fh AX=11xxh
  interface (the one MSCDEX and EtherDFS use). Works on MS-DOS 3.1+ and
  FreeDOS. Needs no TurboDOS/PC files.
* The original **TurboDOS/PC 1.08** redirector (TURBOPC2/TURBOPC3) with
  `TURBOPC.DRV` from here as its network driver. MS-DOS 3.x only.

Both send the same TurboDOS 1.4x messages, so a PC can use either, and the
tdfsd drives look the same from TurboDOS machines and from DOS, including
TurboDOS/PC sub-directories. Design notes: [DESIGN.md](DESIGN.md).

## TPCRDR on the PC

```
CONFIG.SYS:    LASTDRIVE=Z
NE2000 0x60 5 0x300     (packet driver: INT 60h, IRQ, I/O base)
TPCRDR                  (F:=A G:=B ... M:=H)
TPCRDR H:=A Q:=C        (or choose: DOS drive = tdfsd drive)
```

It finds the packet driver, says HELLO to tdfsd (it waits 3 s for an
answer; it also works if tdfsd comes up later), marks the drive letters as
network drives in the CDS and stays resident (about 11.5 KB). Letters past
LASTDRIVE or already used are skipped with a message. The PC is network
address 0x0100 and tdfsd 0x0101; those, the packet driver INT and a fixed
tdfsd MAC are in the header at offset 103h ("TPCRDR"), see `src/tpcrdr.asm`.

What it does with each DOS call:

| DOS | TurboDOS |
|---|---|
| DIR (find first/next) | C17/C18 in the directory's user, extent 0; sizes from RC and S1, T44 for files of 16 KB and more |
| CD, paths | each directory level: T44 BL=1 (the entry's byte count = its user number), C16; the last directory is cached |
| open, extended open | T44 BL=FF (32-bit length), sharing vector from the DOS open mode |
| create | C19 + T45 |
| read | C33, up to 128 records per request (continuation replies) |
| write | C34 per record, continuation requests, read-modify-write at the edges, T48 for the byte length |
| close / commit / seek from end | C16 / nothing / from the SFT length |
| DEL, REN, ATTRIB | C19 (wildcards too), C23 (same directory only), C30 (R = t1, H/S = f3, A = t3 clear) |
| MD, RD | as TurboDOS/PC: a free user found by T44 ".", entries made with T45 + C30 (f2, t1, f6 + byte count); RD checks the directory is empty |
| free space | T19 |

Dates are 1-01-80: TurboDOS keeps none. Record locking (INT 21h AH=5Ch)
is accepted and ignored for now.

## TurboDOS/PC on the PC

Pieces:

| File | What it is |
|---|---|
| `src/tpcrdr.asm` → `TPCRDR.COM` | the INT 2Fh redirector (above) |
| `src/link.inc` | tdfsd link protocol over a packet driver, shared by both |
| `src/tpcpkt.asm` → `TURBOPC.DRV` | TurboDOS/PC network driver: tdfsd link protocol in raw Ethernet frames (EtherType 0x88B5) through the packet driver |
| `src/tpcname.asm` → `TPCNAME.COM` | small TSR that answers INT 21h AH=60h (truename) for the remote drives, so DOS 3.31 COPY works |
| `tdfsd/` (branch `tpc-polled-peer`) | tdfsd with the server-side changes TurboDOS/PC needs (see below) |
| `run/`, `tools/` | QEMU test rig |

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
* C30 makes a read-only file writable before it stores the attributes (a
  read-only host file takes no xattr), so ATTRIB -R keeps the other bits.

## Test rig (QEMU)

```
./build.sh                 # TPCRDR.COM, TURBOPC.DRV, TPCNAME.COM into build/ and cdrive/
run/start-tdfsd.sh         # own tdfsd on UDP 7110, drives in srv/
run/restart.sh             # DOS 3.31 floppy, C: = cdrive/, packet driver loaded
tools/dosctl.py run 'turbopc2' 'turbopc3' 'tpcname' 'dir f:'
tools/trace.py run/trace.txt   # decode tdfsd's frame trace
run/rdrtest.sh             # rebuild TPCRDR, boot DOS 3.31 with LASTDRIVE=Z, load it
FDHDA=copy-of-FD14LITE.img run/qemu-fd.sh   # FreeDOS 1.4 (installer: English,
                           # "No - Return to DOS"); D: = cdrive/
tools/shot.sh out.png      # screenshot (FreeDOS text is not at B800:0)
```

`cdrive/` needs the TurboDOS/PC files and `ne2000q.com`: the isa8_eth
NE2000.COM with its 186 check forced off (byte at file offset 0x199F = 0).
On a 386 it uses `rep outsw` while the card is in byte mode, which QEMU's
ne2k_isa can't take, so every send fails. Real 8-bit cards are fine.

## Tested

TPCRDR, MS-DOS 3.31 and FreeDOS 1.4 in QEMU: DIR, TYPE, COPY both ways
(80 KB binary byte-identical, about 3 s), COMP (FCB opens), MD, CD, RD
(refuses a non-empty directory), nested sub-directories, REN, DEL
(refuses read-only files), ATTRIB +R/-R, GW-BASIC run from a remote drive
with SAVE and LOAD there, and tdfsd restarts under a loaded TPCRDR.

TurboDOS/PC, MS-DOS 3.31 in QEMU: DIR, TYPE, COPY in all directions
(local/remote, remote/remote, into remote directories, 80 KB binary
byte-identical), MD, CD, RD, sub-directories, DEL, and running programs
(PRINT.COM, GW-BASIC) from remote drives.

Not yet: printing and record locks in TPCRDR (INT 2Fh 1125h/1126h, 110Ah);
TurboDOS/PC remote printing (TURBOPRN, spooling) and locking with SHARE;
a real PC on real Ethernet; link protocol version 2 (ACK carried in DATA:
half the frames per request).

On the FreeDOS 1.4 live image F: is already taken, so TPCRDR's default
attaches G: to M: there; give letters on the command line instead.
