# TurboDOS/PC on FreeDOS: what it would take

Assessment, 2026-12-19.

**Outcome (same day):** John chose option 2. TPCRDR.COM (`src/tpcrdr.asm`,
see the README) is that redirector; it works on MS-DOS 3.31 and FreeDOS 1.4
in QEMU. It took about a day, not weeks: the link code and the TurboDOS/PC
message formats were already worked out. Printing and locks are still to do.

## How TURBOPC2 hooks DOS (from its code)

* It is an **INT 21h front end**, not a DOS network redirector. At install it
  writes the INT 20h and INT 21h vectors directly and patches the PSP's
  CALL 5 entry. It does not read the List of Lists, the SFT, the CDS or the
  SDA, and it never checks the DOS version.
* Its INT 21h handler dispatches on AH through a table for AH 00h-5Ch only.
  It handles these itself (for remote drives and its own handles) and passes
  everything else to DOS:
  `00 0D-17 19 1A 21-23 27-29 36 39-47 4C 4E 4F 55-57 59-5C`
* Everything from **AH=5Dh up goes straight to DOS**: 5Dh/5Eh/5Fh, 60h
  (truename), 65h/66h, 67h, 68h (commit), 6Ch (extended open/create), and
  71xxh (long file names). DOS doesn't know the remote drives (they sit past
  LASTDRIVE), so these fail on them. That is why DOS 3.31 COPY broke, and
  why TPCNAME answers AH=60h.
* It is not reentrant: a second INT 21h while it is busy gets AL=FFh.
* It keeps its own file handles and remote file table (20 handles, 32 open
  remote files) and its own device name list (CON, PRN, NUL, ...).

TURBOPC3 replaces EXEC (AH=4Bh), because the DOS 3 kernel opens and reads
the program file internally rather than through INT 21h, so TURBOPC2 never
sees it. TURBOPC3 loads the program itself with AH=48h, 55h (create PSP),
1Ah, 33h, 51h and 49h. All of these exist in FreeDOS.

## What changes on FreeDOS

* The **FreeDOS kernel** also opens EXEC files internally, so TURBOPC3 is
  still needed. It only uses documented calls plus 55h, which FreeDOS has.
  It is probably fine, but that needs a test with .COM and .EXE files.
* **FreeCOM and the FreeDOS utilities** use newer calls much more than
  MS-DOS 3.31's COMMAND.COM does: 60h truename (almost everywhere),
  6Ch extended open, 71xxh LFN probes, and sometimes 68h and 6Ch for
  creates. TURBOPC2 never sees these, so the kernel answers "invalid drive"
  for F: and up. That is the main breakage to expect.
* **Drive checks**: FreeCOM and some tools check a drive through the CDS
  (via 60h or the kernel's own tables) rather than through 0Eh/19h. A drive
  past LASTDRIVE that the kernel knows nothing about may be refused before
  any INT 21h call that TURBOPC2 handles.

## Three ways to do it

1. **Shim (small, keeps TURBOPC2/3 as they are).** Grow TPCNAME into a
   TSR that, for drives past LASTDRIVE, answers:
   * 60h (done)
   * 6Ch, mapped to 3Ch/3Dh/5Bh
   * 71xxh with AX=7100h ("not supported"), so programs fall back to the
     short-name calls
   * 68h/6Ah commit as a no-op
   * 5Fh/5Dh where tools ask
   This is a few hundred lines of assembly. The risk is in the unknowns:
   whatever FreeCOM checks through kernel tables can't be fixed by an
   INT 21h shim. A test run would show quickly how far this gets.
2. **A new redirector on the DOS network redirector API (big, clean).**
   The INT 2Fh AX=11xxh interface, the one MSCDEX, LANtastic and EtherDFS
   use. It marks the drives as network drives in the CDS, and the kernel
   then does truename, 6Ch, EXEC, FCB calls and drive checks itself. No
   TURBOPC3 or TPCNAME would be needed, and it would work on MS-DOS 3.1+
   and FreeDOS (FreeDOS packages EtherDFS, which uses this API). It means
   writing a new TurboDOS/PC: about 25 redirector subfunctions mapped onto
   TurboDOS C- and T-functions (FCB files, 8.3 names, user-number
   sub-directories, T44-T49 byte lengths and locks), plus printing. Reusing
   TPCPKT's link code and tdfsd's server side as they are, this is a
   project of weeks rather than days.
3. **No TurboDOS/PC on FreeDOS.** Use EtherDFS (packet driver, raw
   Ethernet) with its Linux server on the same directories. That works
   today, but it is a different protocol: no TurboDOS sessions, locks or
   printing.

Recommendation: test first. Boot FreeDOS in this QEMU rig with TURBOPC2,
TURBOPC3 and TPCNAME and see what breaks. If only a handful of calls fail,
do option 1. If FreeCOM's drive checks block it, option 2 is the real fix.

## Sources

* Ralf Brown's Interrupt List, INT 2Fh redirector functions, e.g.
  [AX=111Eh](https://mirror.cs.msu.ru/oldlinux.org/Linux.old/docs/interrupts/int-html/rb-4335.htm)
  and [AX=110Fh](https://mirror.cs.msu.ru/oldlinux.org/Linux.old/docs/interrupts/int-html/rb-4320.htm)
* Schulman, *Undocumented DOS* (1990): CDS, SDA and the network redirector
  ([PDF](https://ftp.mirrorservice.org/sites/www.bitsavers.org/pdf/microsoft/msdos_4.0/Schulman_-_Undocumented_DOS_1990.pdf))
* [EtherDFS](https://etherdfs.sourceforge.net/), packaged for FreeDOS
  ([FreeDOS package](https://ftp.icm.edu.pl/packages/freedos/repositories/latest/pkg-html/etherdfs.html))
