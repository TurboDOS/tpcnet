# TurboDOS/PC over a packet driver: design

Goal: an MS-DOS 3.31 PC with an NE2000 card uses tdfsd drives and printers
through the original TurboDOS/PC 1.08 redirector (TURBOPC2.COM).

This was the first design (TPCPKT, below). The second piece, TPCRDR, is a
new redirector on the DOS INT 2Fh AX=11xxh interface that sends the same
messages itself; see the end of this file and the README.

## What is already there

* **TURBOPC2.COM** (TurboDOS/PC 1.08) is the drive and print redirector. It
  installs on MS-DOS 3.31 (checked in QEMU with the ICM ARCnet driver).
* It talks to the network only through a separate **network driver** file,
  `TURBOPC.DRV`, which it loads into its own memory. The interface is in the
  TurboDOS/PC Guide, chapter 4 (Implementor's Guide), and the sample is
  `TURBOARC.A`:
  * far call to offset 0, `CL=FF` init (return AX = resident length,
    BX = network parameter block), `CL=0` receive into DS:DX (wait),
    `CL=1` send from DS:DX. AL = 0 ok, FF failure.
  * Messages are plain TurboDOS 1.4x network messages (byte 0 = length,
    11-byte header, body up to 184 bytes).
* **tdfsd** already serves TurboDOS 1.43 messages, including the TPCSUP
  T-functions 44-49 that TurboDOS/PC 1.08 uses for byte-exact lengths and
  byte-range locks. It already speaks Ethernet: link frames in raw Ethernet
  frames with EtherType 0x88B5 (docs/link-protocol.md), from QEMU over UDP or
  from a real NIC over AF_PACKET.
* **NE2000.COM** (Crynwr, 8-bit mod from isa8_eth) is a standard packet
  driver. It loads on DOS 3.31 in QEMU at INT 60h.

## The new piece: TPCPKT, a TURBOPC.DRV that uses the packet driver

One small NASM flat binary, `TURBOPC.DRV`, no TSR of its own (TURBOPC2 keeps
it resident).

1. **Init (CL=FF)**: find the packet driver (scan INT 60h-80h for
   `PKT DRVR`), `access_type` for EtherType 0x88B5 with a receive upcall
   inside the driver, `get_address`, pick a boot id, send HELLO to broadcast.
   Print one banner line. Return the length (code + buffers) and the
   parameter block.
2. **Receive upcall** (packet driver calls it at interrupt time): copies
   frames into a small ring of slots inside the driver; drops when full
   (the link protocol retry is the flow control).
3. **Link protocol**, the same as CKTNE2 (tdfsd link protocol, version 1 to
   start: plain ACKs, which tdfsd handles for any peer that says version 1):
   * Send: DATA with the alternating seq bit, wait for its ACK, resend after
     500 ms, give up after 6 (AL=FF, TurboDOS/PC reports the error).
   * Receive: wait for a new DATA frame, ACK it, copy it to the caller;
     re-ACK duplicates. While waiting, answer HELLO and PING, and send PING
     after 2 s of silence; 3 unanswered PINGs = server gone, AL=FF.
   * HELLO with a new boot id resets the sequence state. Send to broadcast
     until tdfsd answers, then to its MAC.
   * Timers from the BIOS tick (0040:006C, 55 ms).
   * TURBOPRN calls TURBOPC2, and so the driver, from INT 1Ch, while the
     BIOS still has IRQ 0 in service. The driver ends IRQ 0 first, or the
     tick and the network card's interrupt would stay blocked (`endtim`).
     TURBOPC2 refuses a call while another is running, so the driver is
     never entered twice.
4. **Parameter block**: PC = 0x0100, server = 0x0101 (tdfsd defaults);
   local drives = auto, remote drives mapped to tdfsd drives, one printer and
   one queue on tdfsd. These sit at a fixed, documented place so a small
   host-side tool (and maybe CFGTPC) can change them without reassembling.

Later, if wanted: link protocol version 2 (ACK carried in DATA) for half the
frames per request; the COMMAND.COM program-lookup patch (CMPAT310.DOC) for
faster program loads from remote drives; a real PC test over AF_PACKET.

## Test rig (all in ~/src/tpcnet, John's originals untouched)

* `run/qemu-dos.sh`: MS-DOS 3.31 floppy (snapshot), C: = `cdrive/` via
  QEMU vvfat, `ne2k_isa` at 0x300 IRQ 5, frames over UDP.
* `tools/dosctl.py`: type keys and read the text screen over the QEMU
  monitor, for scripted tests.
* A separate tdfsd instance with its own config and directories, so the
  running lab is not disturbed.
* `refs/`: clones of isa8_eth and mTCP (reference only; mTCP's packet
  driver code shows the calling conventions), and EtherDFS-3 (its
  DOSSTRUC.H has the DOS 3 and DOS 4+ data layouts TPCRDR uses).

## TPCRDR: a new redirector (2026-12-19)

TurboDOS/PC hooks INT 21h itself, uses undocumented DOS 3 details and does
not run on FreeDOS (FREEDOS.md). TPCRDR instead registers its drives with
DOS the way MSCDEX and EtherDFS do:

* At start: find the packet driver, HELLO to tdfsd, T0 with PID FF (drop
  any sessions of an earlier run), set each drive's CDS entry to
  "network + physical" with path `X:\`, hook INT 2Fh, stay resident.
* DOS then builds full path names itself and calls INT 2Fh AX=11xxh for
  every file operation on those drives. TPCRDR reads its arguments from
  the swappable data area (file names, search attributes, open mode, DTA)
  and the SFT, with the offsets for DOS 3.1-3.3 or DOS 4+ chosen by the
  DOS version.
* Each call becomes the TurboDOS messages TurboDOS/PC sends (table in the
  README). Open files are kept in a 24-entry table of TurboDOS FCBs (with
  tdfsd's handle token); the SFT's start-cluster field holds the index.
* A second server may go away while the link to tdfsd is fine. tdfsd then
  sends UNREACH, and a request that waits for that server fails. tdfsd
  answers later requests to it with AL = FFh, which also means "not found"
  or the end of a file, so after UNREACH an FFh from that server counts only
  once it has answered T10 (date and time). Bits 2-4 of MSGPID change after
  every failed call, and a reply with others is dropped: an answer from
  before the failure must not be taken for the next one's.
* Searches: tdfsd keeps one search per session, so the DOS search block
  records how many entries were taken and a search id; if another search
  ran in between, TPCRDR searches again and skips.
* FCB opens (old tools such as DOS 3.31 COMP) need INT 2Fh AX=120Ch after
  the SFT is filled, or DOS reports "FCB unavailable".
* `src/tdfn.inc` gives programs TurboDOS/PC's function interface (INT 21h
  AX=FF00h/FF01h). The routing of C5, T27, T28 and T31 follows LSTMGR and
  SPOOLR of TurboDOS: 128 characters go out as one T32 (direct) or one
  record of `-PRINTq.nnn` (spooled, T30 at the end).
* NET.COM changes the drive tables, the CDS and the interrupt vectors
  itself, so TPCRDR only has to say where they are: INT 2Fh AX=11FEh,
  BX=4E45h returns ES:BX -> a table of offsets (`src/netapi.inc`). A drive
  that changes also loses its FATDIR probe, the cached directory and the
  search. NET STOP releases the packet type first: if the driver refuses,
  the receive upcall must stay in memory, and nothing has changed yet.
* It runs on its own 768-byte stack and refuses to be re-entered.
* `send` waits until tdfsd has answered the HELLO, and drops replies to
  requests that were given up; ACK and DATA from before that HELLO are
  ignored. A request that had its ACK gets no reply after a restart of
  tdfsd, so its call fails at once and is made again.
* Reads ask for at most 128 records at a time: tdfsd queues all the
  continuation replies at once (LK_TXQ 160).

The link code (`src/link.inc`) is shared with TPCPKT. One fix came from
TPCRDR's testing: when the 4-message receive queue is full, the frames now
stay in the packet ring instead of being dropped; before, about 8% of
frames in long reads were lost and cost a 500 ms resend each.

### Protocol v3 node routing and native FAT drives (2026-12-20)

To reach `OSMASTRS` FAT12/FAT16 drives (`O:`/`P:`) directly without
`TURBOPC2`/`TURBOPC3`:

* `TPCRDR` speaks link protocol version 3 (`LK_HF_POLLED | LK_HF_ASSIGN`,
  with `LK_PIGGY` ACK handling in `link.inc`) so `tdfsd` assigns a node ID
  and routes messages when `route = allow`.
* `drvnod[drv]` stores a per-drive destination node (`X:=[HHHH:]Y`, default
  `/N:HHHH` or `0101`).
* `chkfat` lazily probes `T-41` module `"FATDIR  "` (`BL=2`) per drive:
  * **FAT drives**: `resolve` (`BL=0`), `op_mkdir` (`BL=3`), `op_rmdir`
    (`BL=4`), `op_ffirst`/`op_fnext` (`BL=5`, preserving search `dir_cl`
    in the DOS search block `+0Fh`), `op_getattr`/`op_setattr` (`BL=6`),
    and cross-directory `op_rename` (`BL=7`), with `TPCSUP` (`T-44..T-49`)
    handling byte-exact lengths.
  * **CP/M / tdfsd drives**: existing user-area `.TPCDOT` / `C17..C34` path.
