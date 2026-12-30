# tpcnet: tdfsd drives for DOS over a packet driver

An MS-DOS or FreeDOS PC with an NE2000 (or any card with a DOS packet
driver) uses the drives of a [tdfsd](https://github.com/TurboDOS/tdfsd)
TurboDOS file server over plain Ethernet. There are two ways:

* **TPCRDR.COM**, a new network redirector on the DOS INT 2Fh AX=11xxh
  interface (the one MSCDEX, LANtastic and EtherDFS use). Works on MS-DOS
  3.1 and later and on FreeDOS. Needs no TurboDOS/PC files.
* The original **TurboDOS/PC 1.08** redirector (TURBOPC2/TURBOPC3) with
  `TURBOPC.DRV` from here as its network driver. MS-DOS 3.x only.

Both send the same TurboDOS 1.4x messages, so a PC can use either, and the
tdfsd drives look the same from TurboDOS machines and from DOS, including
TurboDOS/PC sub-directories. Design notes: [DESIGN.md](DESIGN.md); why
TPCRDR exists: [FREEDOS.md](FREEDOS.md).

## What is in this repository

| Path | What it is |
|---|---|
| `src/tpcrdr.asm` → `TPCRDR.COM` | the INT 2Fh redirector (TSR) |
| the same with `CKTSMP` defined → `CKTRDR.COM` | TPCRDR for FreeDOS on a processor of a TurboDOS86 PC; `cktrdr.asm`, its link through shared memory and its test are in TurboDOS86 `pcsmp/` |
| `src/tpcpkt.asm` → `TURBOPC.DRV` | network driver for TurboDOS/PC 1.08 |
| `src/tpcname.asm` → `TPCNAME.COM` | INT 21h AH=60h (truename) for TurboDOS/PC's drives, so DOS 3.31 COPY works |
| `src/net.asm` → `NET.COM` | changes TPCRDR's drives and printer, sets the clock, removes TPCRDR; `netapi.inc` is what TPCRDR tells it |
| `src/tdfn.inc` | TurboDOS functions and print routing for programs, part of TPCRDR |
| `src/link.inc`, `linkdef.inc`, `linkdata.inc` | tdfsd link protocol over a DOS packet driver, shared by TPCRDR and TPCPKT |
| `build.sh` | assembles all of them into `build/` (and copies them to `cdrive/`) |
| `patches-tdfsd/` | the tdfsd changes DOS clients need, as patches (all in tdfsd main since PR 4 and PR 6) |
| `run/` | QEMU test rig: MS-DOS 3.31 and FreeDOS 1.4 VMs, a private tdfsd, boot floppy builder |
| `tools/` | `dosctl.py` (type keys, read the screen via the QEMU monitor), `shot.sh` (screenshot), `trace.py` (decode a tdfsd frame trace), `fat12.py` (put files on a floppy image), `getpktdrv.sh` (fetch the PCI packet drivers) |
| `DESIGN.md`, `FREEDOS.md` | design notes, FreeDOS assessment |
| `W5300.md`, `run/make-w53-zip.sh` | guide for DOS on an S-100 machine with the W5300 Ethernet card, and the script that packs it with the programs and tdfsd into a zip for users |

Not in git (see `.gitignore`): DOS disk images, the TurboDOS/PC
distribution files, reference clones (`refs/`), the tdfsd working copy
(`tdfsd/`) and test drives (`srv/`).

## Build

Needs NASM (any 2.x). The binaries are plain 8086 code.

```
./build.sh                       # NASM=/path/to/nasm ./build.sh to pick one
```

gives `build/TPCRDR.COM`, `build/NET.COM`, `build/TURBOPC.DRV` and
`build/TPCNAME.COM`.

## DOS versions

TPCRDR checks the DOS version at start and picks the DOS data layout for it
(swappable data area offsets and the CDS entry size: one layout for DOS
3.1-3.3, another for DOS 4 and later). It refuses DOS 3.0 and older (DOS 3.0's redirector interface is
different, and DOS 2 has none).

| DOS | TPCRDR | TurboDOS/PC + TURBOPC.DRV |
|---|---|---|
| MS-DOS 3.31 | tested (QEMU) | tested (QEMU) |
| FreeDOS 1.4 (FreeCOM 0.86) | tested (QEMU; runs in turbodos-lab as fdos-1) | not tested; expected to fail (see FREEDOS.md) |
| MS-DOS / PC DOS 3.1-3.3 | should work (same layout as 3.31), untested | should work, untested |
| MS-DOS / PC DOS 4.0-6.22 | should work (DOS 4 layout, extended open), untested | untested (TurboDOS/PC 1.08 predates DOS 4) |
| DR-DOS, Windows 9x DOS mode | untested | untested |

"Tested" means the list under [Tested](#tested) below. TPCRDR has no long
file name support (INT 21h AX=71xxh), so under Windows 9x it would only see
8.3 names, and it is not meant to run under Windows itself.

Memory: TPCRDR stays resident in about 15 KB of conventional memory
(it does not load itself high; LOADHIGH should work where DOS has UMBs,
but that is untested).
Any 8086 or later CPU.

## TPCRDR on the PC

```
CONFIG.SYS:    LASTDRIVE=Z  (FreeDOS: FDCONFIG.SYS, already there by default)
NE2000 0x60 5 0x300     (packet driver: INT 60h, IRQ, I/O base)
TPCRDR                  (F:=A G:=B ... M:=H on default server node)
TPCRDR H:=A Q:=C        (or choose: DOS drive = tdfsd drive)
TPCRDR /N:0101 F:=A O:=0120:O P:=0120:P   (per-drive server node in hex)
```

It finds the packet driver, says HELLO to tdfsd using protocol v3 (so tdfsd
assigns it a node ID and routes messages to other nodes when `route = allow`),
marks the drive letters as network drives in the CDS and stays resident
(about 15 KB). Letters past LASTDRIVE or already used are skipped with a
message. `/N:HHHH` sets the default server node (default `0101`), and
`X:=[HHHH:]Y` overrides the target node per drive (e.g. `O:=0120:O` to reach
`OSMASTRS` FAT drives via `tdfsd`).

On first access to a drive, TPCRDR probes T-function 41 module `"FATDIR  "`
(`BL=2`): if the remote server reports a local FAT12/FAT16 drive (such as
`OSMASTRS` `O:`/`P:`), TPCRDR uses native FAT path operations (`T-41 BL=0..7`)
with byte-exact lengths (`TPCSUP` `T-44..T-49`); otherwise it uses the CP/M
user-area subdirectory protocol.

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
| lock, unlock a region (INT 21h AH=5Ch) | T46, T47; error 21h when another machine has it |

Dates are 1-01-80: TurboDOS keeps none. Locks cover whole 128-byte records,
as TurboDOS/PC's do, so both kinds of PC can share a file. They only keep
out other locks: tdfsd doesn't check them on a read or write. A restart of
tdfsd drops them.

When tdfsd stops answering, TPCRDR tries the call a second time, then has
DOS ask `Abort, Retry, Fail?` as for a drive that isn't ready. A short
restart of tdfsd therefore only makes a COPY wait: tdfsd opens the file
again by name. After a longer one, start tdfsd and press R. The same holds
for a second server, whose drives come through the first tdfsd: when it goes
away, DOS asks, and the drives of the first one go on. TurboDOS/PC
doesn't ask: its COPY from a remote drive takes a server that goes away for
the end of the file, and leaves a short file with "1 File(s) copied".

### NET: drives, printer and clock afterwards

`NET.COM` works with a TPCRDR (or CKTRDR) that is loaded. It is an ordinary
program and takes no memory afterwards; TPCRDR grew by 80 bytes for it.

```
NET                      show the server, the drives and the printer
NET USE H: A             H: = drive A of the server
NET USE O: 0120:O        O: = drive O of server 0120
NET USE H: /D            disconnect H:
NET USE LPT1: A          print on printer A of the server
NET USE LPT1: QUEUE=A    print by way of queue A
NET USE LPT1: /D         print on this PC
NET TIME                 set the clock of this PC from the server
NET STOP                 remove TPCRDR from memory
```

* `NET USE` takes a free letter or one that TPCRDR has already, and refuses
  the current drive, a drive with an open file and the drive that printing
  is spooled to. It warns when the server doesn't answer or has no such
  drive, but connects the letter all the same. It can't see files that a
  program opened with the TurboDOS functions below.
* `NET USE LPT1:` does what `PRINT` of TurboDOS/PC does and needs TURBOPRN
  too. Printers and queues are those of the default server. Spool files go
  to the drive that `PRINT DRIVE=` chose last, at first the first one.
  TURBOPRN sends LPT2 and LPT3 the same way as LPT1.
* `NET STOP` gives back all memory. It refuses while a file is open, the
  current drive is on the server, TURBOPRN is loaded, or a program loaded
  later (SHARE) has taken INT 21h or 2Fh. CKTRDR can't be removed.
* The exit code is 1 when a command was refused.

### TurboDOS functions and printing

Programs can call the C-functions and T-functions of TurboDOS/PC with INT
21h AX=FF00h and FF01h (TurboDOS/PC Guide, chapter 3), on TPCRDR's drives
and in the root directory. So these TurboDOS/PC programs work with TPCRDR:

```
TURBOPRN                (once, after TPCRDR: sends LPT output to TurboDOS)
PRINT PRINTER=A         (direct to printer A of the default server)
PRINT DRIVE=F QUEUE=A   (spooled to a file on F:, then queued)
PRINT LOCAL             (the PC's own printer, as at the start)
PRINTER A               (de-spool status)
DATETIME                (set the PC's clock from the server)
```

A print job ends when a program ends; TYPE and COPY are part of COMMAND.COM
and don't end it. If the server goes away, the rest of that job is lost.
Printers and queues A-P are those of the default server (`/N:`). CHANGE and
MASTER are untested with TPCRDR; tdfsd doesn't serve MASTER (T33). TPCRDR
has no print filter of its own: without TURBOPRN all printing is local.

## TurboDOS/PC on the PC

TURBOPC.DRV carries the tdfsd link protocol in raw Ethernet frames
(EtherType 0x88B5) through the packet driver. On MS-DOS 3.x load:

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

Both ways need a tdfsd with the DOS client changes: tdfsd main from
2026-12-19 on (PR 4 and PR 6), or an older tdfsd with `patches-tdfsd/`. In tdfsd.conf:

`ether = eth0` (real NIC, CAP_NET_RAW) or `ether = udp:HOST:PORT` (QEMU), as
for the CKTNE2 slaves, and the default node address 0x0101. The changes:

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
run/dostest.py loss prompt abort locks functions print net gone  # automatic tests on DOS 3.31, TurboDOS/PC and
                           # FreeDOS, in a temporary directory (see its header)
tools/shot.sh out.png      # screenshot (FreeDOS text is not at B800:0)
run/mkfloppy.sh OUT.img 5          # DOS 3.31 boot floppy with TurboDOS/PC
RDR=1 run/mkfloppy.sh OUT.img 5    # ... with TPCRDR (the turbodos-lab dos-1 floppies)
FD=1 run/mkfloppy.sh OUT.img 5     # FreeDOS 1.4 floppy with TPCRDR (turbodos-lab fdos-1)
NIC=rtl8139 run/mkfloppy.sh OUT.img   # any of the above with a PCI card (below)
DEV=rtl8139 run/pcinictest.sh OUT.img memdisk   # boot it like pxe01 does, test it
```

`cdrive/` needs the TurboDOS/PC files and `ne2000q.com` (and, for
`NIC=`, the drivers from `tools/getpktdrv.sh`): the isa8_eth
NE2000.COM with its 186 check forced off (byte at file offset 0x199F = 0).
On a 386 it uses `rep outsw` while the card is in byte mode, which QEMU's
ne2k_isa can't take, so every send fails. Real 8-bit cards are fine.

## PCI network cards (Proxmox VMs)

`NIC=` makes `run/mkfloppy.sh` load a PCI card's packet driver instead
of the NE2000. These floppies leave out `CTTY AUX`: a VM is used from its
own screen (the Proxmox console).

| NIC= | Card | Driver | QEMU / Proxmox model |
|---|---|---|---|
| `rtl8139` | Realtek RTL8139 | `RTSPKT 0x60` | `rtl8139`, in the Proxmox GUI as "Realtek RTL8139" |
| `pcnet` | AMD PCnet | `PCNTPK INT=0x60` | `pcnet` (Proxmox: `qm set` only) |
| `e1000` | Intel PRO/1000 82540-82547 | `E1000PKT 0x60` | real cards only, see below |
| `undi` | any NIC with a PXE ROM | `UNDIPD 0x60` | any (e1000e, virtio, rtl8139 ...), PXE-booted only, see below |

`run/pcinictest.sh` boots a floppy with memdisk and the QEMU card named
by `DEV`, against the turbodos-lab tdfsd (UDP 7011), types
`DIR G:\README.TXT > J:\E1KTEST.TST` and checks the file arrived. All
three floppy kinds (TurboDOS/PC, TPCRDR on DOS 3.31, FreeDOS) pass with
`rtl8139` and with `pcnet`.

E1000PKT does not work with QEMU's `e1000` (Proxmox's "Intel E1000"):
it drives the card only through its I/O-port window (IOADDR/IODATA), and
QEMU's e1000 has that BAR but ignores it (`e1000_io_read` returns 0), so
the card reset never completes and the driver gives up with no message.
It should work on a real 82540-82547 card; not tested.

`tools/getpktdrv.sh` fetches the three drivers into `cdrive/` from the
FreeDOS 1.3 repository (`net/e1000pkt.zip`, `net/crynwr.zip`, checked
by SHA-256): E1000PKT is Intel's (GPL v2, sources in the zip), RTSPKT is
Realtek's, PCNTPK is Crynwr's (GPL v1, sources in crynwr.zip). They are
not kept in git.

### Any PXE NIC: UNDIPD (`NIC=undi`)

`NIC=undi FD=1 run/mkfloppy.sh images/fd14pxe.img` builds a FreeDOS
floppy whose packet driver is UNDIPD 11.1 (Symantec, from shikadi.net's
DOS network shims page; `tools/getpktdrv.sh` fetches it, checked by
SHA-256). UNDIPD drives no hardware itself: it turns the PXE UNDI stack
that the boot ROM (or iPXE) leaves in memory into a packet driver at
INT 60h. So one floppy works with any card that can PXE boot, which is
the way to run TPCRDR on an Intel E1000E (82574L, I217/I219), where
E1000PKT has neither the PCI IDs nor MMIO support.

The UNDI stack must still be there when DOS starts:

* Boot it with memdisk's `keeppxe` option (`floppy raw keeppxe`).
* iPXE unloads its PXE stack before it starts a kernel itself, so
  `kernel memdisk ... keeppxe` straight from iPXE gives
  "PXE UNDI not available". Chain `pxelinux.0` from iPXE instead
  (iPXE stays resident as the UNDI provider), and let pxelinux boot
  memdisk with `keeppxe`. pxe01 does this for the images listed in
  proxmox-iac's `pxe_turbodos_keeppxe`. This is right for machines whose
  boot ROM is iPXE itself (QEMU, Proxmox VMs).
* On real hardware pxe01 first hands the ROM `undionly.kpxe`, an iPXE
  that sits on the ROM's UNDI. Through it UNDIPD can send but receives
  nothing ("tdfsd is not answering yet"): undionly only polls the ROM
  after its own interrupt handler has run, and UNDIPD has taken that
  interrupt. So real machines boot `pxelinux.0` straight from the ROM:
  press F8 at pxe01's PXE prompt and pick "FreeDOS + TPCRDR over PXE UNDI
  (any NIC)"; DOS then uses the ROM's own UNDI.
* Booted from a local floppy or USB stick there is no UNDI, and
  UNDIPD says so.

Tested in QEMU 10 (2026-12-20): iPXE ROM -> pxelinux.0 (TFTP) ->
memdisk keeppxe -> fd14pxe.img; UNDIPD reports PXE 2.1 and the NIC's
MAC, TPCRDR finds tdfsd and maps F:-M:, `DIR F:` lists tdfsd's A:, with
`e1000e`, `virtio-net-pci` and `rtl8139`. On a real PC with an Intel
E1000E (Intel boot agent, F8 menu -> pxelinux.0 straight from the ROM)
TPCRDR reaches the lab tdfsd over the LAN. `lpxelinux.0` (pxelinux over
HTTP) hung after loading under QEMU's user-mode network, so pxe01 uses
plain `pxelinux.0` over TFTP.

## Tested

TPCRDR, MS-DOS 3.31 and FreeDOS 1.4 in QEMU: DIR, TYPE, COPY both ways
(80 KB binary byte-identical, about 3 s), COMP (FCB opens), MD, CD, RD
(refuses a non-empty directory), nested sub-directories, REN, DEL
(refuses read-only files), ATTRIB +R/-R, GW-BASIC run from a remote drive
with SAVE and LOAD there. `run/dostest.py` stops and starts tdfsd during
COPY, DIR and TYPE and while the PC is idle, and answers the Abort, Retry,
Fail prompt; it also locks regions of one file from two PCs, with each pair
of DOS 3.31, FreeDOS and TurboDOS/PC. It compares 43 function calls with
TurboDOS/PC's answers, and prints with the original TURBOPRN and PRINT, both
direct and spooled, also with tdfsd stopped in between. Its test `net` runs
all NET commands, with the refusals, and loads TPCRDR again after NET STOP.

TPCRDR + `OSMASTRS` native FAT12/FAT16 drives (`O:=0120:O`, `P:=0120:P`)
via `tdfsd` (`route = allow`) in QEMU (MS-DOS 3.31): `DIR O:` and `DIR P:`
(exact byte sizes, `<DIR>` entries), `MD`, `COPY` in/out, `DIR` in
subdirectories, `TYPE`, `ATTRIB +R/-R`, cross-directory `INT 21h AH=56h`
rename, `DEL`, `RD`, alongside CP/M `F:=A`.

TurboDOS/PC, MS-DOS 3.31 in QEMU: DIR, TYPE, COPY in all directions
(local/remote, remote/remote, into remote directories, 80 KB binary
byte-identical), MD, CD, RD, sub-directories, DEL, and running programs
(PRINT.COM, GW-BASIC) from remote drives.

TurboDOS/PC printing with TURBOPRN, the same rig: direct (`PRINT
PRINTER=A`) and spooled (`PRINT DRIVE=F QUEUE=A`), also mixed with remote
DIR and COPY. A direct job stays open (`.prn.part` in tdfsd's spool
directory) until a program ends; TYPE and COPY don't end it, PRINT does. If tdfsd is down when TURBOPRN
flushes its buffer, that text is lost, but the PC goes on.

Not yet: MASTER and CHANGE with TPCRDR; printing to an `OSMASTRS`;
TurboDOS/PC locking with SHARE;
a real PC on real Ethernet; link protocol version 2 (ACK carried in DATA:
half the frames per request).

The FreeDOS floppy starts from `images/FD14BOOT.img`, an empty floppy
made bootable with FreeDOS 1.4's `SYS C: A:` (KERNEL.SYS and COMMAND.COM
only), plus a few tools from the LiteUSB image's `FREEDOS\BIN` kept in
`images/fd14/bin`. It has no serial console: FreeCOM does not read
input after `CTTY AUX` (the kernel's AUX read gives up when the BIOS
times out), so use the screen.

On the FreeDOS 1.4 live image F: is already taken, so TPCRDR's default
attaches G: to M: there; give letters on the command line instead.
