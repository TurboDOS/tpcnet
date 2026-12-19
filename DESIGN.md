# TurboDOS/PC over a packet driver: design

Goal: an MS-DOS 3.31 PC with an NE2000 card uses tdfsd drives and printers
through the original TurboDOS/PC 1.08 redirector (TURBOPC2.COM).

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
4. **Parameter block**: PC = 0x0100, server = 0x0101 (tdfsd defaults);
   local drives = auto, remote drives mapped to tdfsd drives, one printer and
   one queue on tdfsd. These sit at a fixed, documented place so a small
   host-side tool (and maybe CFGTPC) can change them without reassembling.

Later, if wanted: link protocol version 2 (ACK carried in DATA) for half the
frames per request; the COMMAND.COM program-lookup patch (CMPAT310.DOC) for
faster program loads from remote drives; a real PC test over AF_PACKET.

## Test rig (all in ~/src/tpcnet, John's originals untouched)

* `run/qemu-dos.sh`: MS-DOS 3.31 floppy (snapshot), C: = `cdrive/` via
  QEMU vvfat, `ne2k_isa` at 0x300 IRQ 3, frames over UDP.
* `tools/dosctl.py`: type keys and read the text screen over the QEMU
  monitor, for scripted tests.
* A separate tdfsd instance with its own config and directories, so the
  running lab is not disturbed.
* `refs/`: clones of isa8_eth and mTCP (reference only; mTCP's packet
  driver code shows the calling conventions).
