# AGENTS.md: working on tpcnet

tpcnet puts the drives of [tdfsd](https://github.com/TurboDOS/tdfsd), the
Linux TurboDOS file server, on an MS-DOS or FreeDOS PC through a DOS packet
driver (an NE2000 in practice). Two clients share one link layer:

* **TPCRDR.COM**: a new network redirector on the DOS INT 2Fh AX=11xxh
  interface (as MSCDEX and EtherDFS use). MS-DOS 3.1 and later, FreeDOS.
  This is the direction John wants: new code on the DOS redirector API, not
  on the old TurboDOS/PC drivers.
* **TURBOPC.DRV**: a network driver for the original TurboDOS/PC 1.08
  redirector (TURBOPC2/TURBOPC3). MS-DOS 3.x only.

Read README.md, DESIGN.md and FREEDOS.md before changing behaviour.

## Git workflow (required)

These rules apply to every agent and every change, including one-line and
documentation changes. They are the same in all TurboDOS repositories. Only
John can waive one, for the change at hand.

"The default branch" is `main`, except in emu2-cpm86-TurboDOS, where it is
`local/cpm86`.

**Branch, commit, pull request**

1. **Never commit or push to the default branch.** Check with
   `git status -sb` before the first edit and again before each commit. If
   you are on the default branch, make a branch first.
2. **Start from the current default branch:** `git fetch origin`, then
   `git switch -c TOPIC origin/DEFAULT`. Use a short topic name
   (`assign-keep-node`), or the branch your session was given. If the
   checkout has someone else's changes, or another agent is using it, leave
   it alone and work in your own `git worktree` or clone.
3. **One subject per branch.** Put unrelated fixes in their own branch and
   pull request. Split large work into commits that each build.
4. **Stage files by name** and read `git diff --cached` before you commit.
   Leave out build outputs, logs, credentials and stray edits.
5. **Push the branch and open a pull request** to the default branch. Work
   that is only in a local clone is not finished.
6. **Don't merge until John says so for that pull request.** Passing checks
   are not permission. Merge with a merge commit, as the history does.
7. **Don't rewrite shared history.** No force-push to the default branch or
   to a branch someone else uses, and no deleting branches, tags or commits
   you didn't make.

If you find you have committed to the default branch but not pushed, move
the commits to a branch. If you have pushed, stop and tell John: don't
revert or force-push on your own.

**Check your work before you ask for a merge**

1. Run the checks in this file that cover what you changed, on the commit
   you push. If you change anything afterwards, run them again.
2. For a bug fix or a new feature, show it working: add or extend a test
   where the repository has a place for one, otherwise run the real program.
3. Read the whole diff against the default branch (`git diff
   origin/DEFAULT...HEAD`) as a reviewer would. Look for leftovers, files
   that don't belong, and documentation the change makes wrong.
4. If the change affects another repository (see "Related repositories"),
   open its pull request too and link the two.
5. In the pull request, say what changed and why, list the commands you ran
   with their results, and list what you did **not** test and why (no
   hardware, no TurboDOS tools, and so on).
6. Report failures as they are. Never skip, weaken or delete a test to make
   it pass, and never write "verified" about something you didn't run.

## Read the TurboDOS manuals first (required)

Before you plan any code, read what the TurboDOS manuals say about the
part you are changing, starting with the Implementor's Guide. TurboDOS
already decides where most things belong: which module, which driver
entry, which message. A plan made from memory, or from how other systems
work, puts things in the wrong place. Example: a plan put the slave
download in the wrong place, while the Implementor's Guide (chapter 5,
"Driver Interface") makes failure recovery and the download the circuit
driver's job, and the CompuPro master circuit driver MCNCPS (TurboDOS86
`MCNCPS.A`) shows how it is done.

Say in your plan, and in the pull request, which chapters you read. If
the manuals and existing code disagree, tell John before you pick one.

Where to find them: the Markdown manuals (converted from the original
manuals, with the 1.43 release updates) are in the TurboDOS86 repository,
[`docs/manuals/`](https://github.com/TurboDOS/TurboDOS86/tree/main/docs/manuals),
which every agent can read; start at its README.md. In a TurboDOS86
checkout they are at `docs/manuals/`. The roadmap and its plans are in
TurboDOS86 [`docs/plans/`](https://github.com/TurboDOS/TurboDOS86/tree/main/docs/plans),
starting at `ROADMAP.md`: read those too before planning bigger work.

Other copies: `/home/jrl/turbodos_docs/markdown/` on nexus2 (the
working copy, with `pdf/` and `docx/` next to it) and
`/mnt/project-files/turbodos_markdown/` in cloud sessions of John's
TurboDOS project. A correction to a manual goes into TurboDOS86
`docs/manuals/` through a pull request, like any other change.

What to read:

| Manual (folder in `docs/manuals/`) | Read it for |
|---|---|
| 8086 Implementor's Guide (`8086-implementors-guide/`) | architecture, system generation (TLINK, .GEN/.PAR), coding conventions, the driver interface (console, disk, circuit, download), the sample drivers |
| Z80 Implementor's Guide (`z80-implementors-guide/`) | the same for Z80 (GEN, M80 drivers): RomWBW work |
| 8086 and Z80 Programmer's Guides | file system, C-functions and T-functions, TASM, TLINK, TBUG |
| User's Guide (`users-guide/`) | commands and what the user sees |
| TurboDOS/PC Guide (`turbodos-pc-guide/`) | TurboDOS/PC and its network driver: tpcnet work |
| `release-1.43-bulletin.md` | what 1.43 changed (T-functions 44-49 and more) |

The module sources in TurboDOS86 (8086) and TurboDOS_Z80 show how the
shipped system does what the manuals describe.

## Layout

| Path | What it is |
|---|---|
| `src/tpcrdr.asm` | TPCRDR, the INT 2Fh redirector (TSR) |
| `src/tpcpkt.asm` | TURBOPC.DRV for TurboDOS/PC |
| `src/tpcname.asm` | TPCNAME.COM: INT 21h AH=60h truename for TurboDOS/PC drives |
| `src/net.asm` | NET.COM: drives, printer, clock, unloading, for a loaded TPCRDR or CKTRDR |
| `src/netapi.inc` | the table of offsets that TPCRDR gives NET |
| `src/tdfn.inc` | INT 21h AX=FF00h/FF01h and print routing, part of TPCRDR |
| `src/link.inc`, `linkdef.inc`, `linkdata.inc` | tdfsd link protocol over a packet driver, shared by TPCRDR and TPCPKT |
| `build.sh` | assembles all of them into `build/` and copies them to `cdrive/` |
| `run/` | QEMU test rig: DOS 3.31 and FreeDOS VMs, a private tdfsd, `mkfloppy.sh` |
| `W5300.md`, `run/make-w53-zip.sh` | guide for users of the S-100 W5300 card with DOS, and the zip for them. A change in how TPCRDR or NET is used goes into the guide too |
| `tools/` | `dosctl.py` (keys and screen over the QEMU monitor), `shot.sh`, `trace.py` (decode a tdfsd frame trace), `fat12.py` |
| `patches-tdfsd/` | the tdfsd changes DOS clients need; all are in tdfsd main now (PR 4, PR 6) |

Not in git: `cdrive/` (TurboDOS/PC files, `ne2000q.com`), `images/` (DOS
disk images), `refs/` (mTCP, isa8_eth, EtherDFS clones), `tdfsd/` (a
working copy), `srv/` (test drives), `build/`. Several are third-party or
commercial files: never add them.

## Build and test

```sh
./build.sh                    # NASM=/path/to/nasm ./build.sh
```

build.sh defaults to the lab's nasm (`~/src/turbodos-lab/tools/bin/nasm`)
and copies its outputs into `cdrive/`, so it fails where `cdrive/` does not
exist. In a fresh clone, run the `nasm` lines from build.sh yourself
with `NASM=nasm`, or `mkdir cdrive` first. A clean assemble of all
is the only check that runs without the DOS images.

The QEMU rig (needs the images and `cdrive/`, so John's machine only):

```sh
run/start-tdfsd.sh            # private tdfsd on UDP 7110, drives in srv/, trace in run/trace.txt
run/restart.sh                # MS-DOS 3.31 with TurboDOS/PC files on C:
tools/dosctl.py run 'tpcrdr' 'dir f:'
run/rdrtest.sh                # rebuild TPCRDR, boot DOS 3.31 with LASTDRIVE=Z, load it
FDHDA=copy-of-FD14LITE.img run/qemu-fd.sh   # FreeDOS 1.4
tools/trace.py run/trace.txt
```

`run/dostest.py TEST ...` is the automatic one. It needs only qemu, nasm, a
tdfsd (`TDFSD=`) and the boot floppies (`IMAGES=`), so it also runs in a
cloud session with copies of the lab's floppies; its header says how. Run it
after any change to `src/`; `KINDS=rdr`, `pc` or `fd` picks one kind of PC,
and several can run at the same time. The `functions`, `print` and `abort` tests
also need the TurboDOS/PC files (`TPCFILES=`), `net` its printing part: never commit those.

The rig's tdfsd is separate from the lab's (UDP 7110, not 7011), so tests
here don't disturb the running lab. The lab's dos-1 and fdos-1 boot
floppies come from `run/mkfloppy.sh` (`RDR=1` for TPCRDR, `FD=1` for
FreeDOS); rebuild them after a change and copy them to the lab's `images/`.
`NIC=rtl8139` (or `pcnet`, `e1000`) builds the PCI-card floppies that
pxe01 serves to Proxmox VMs; `tools/getpktdrv.sh` fetches their drivers
into `cdrive/`, and `run/pcinictest.sh` boots one with memdisk against
the lab's tdfsd (UDP 7011, it writes and removes `drives/E/E1KTEST.TST`).
QEMU's `e1000` can't run E1000PKT (no working I/O-port window).

## Rules and gotchas

* **8086 only.** Every source says `cpu 8086`; keep it so (real PCs, 8-bit
  NE2000 cards).
* **INT 2Fh and DOS versions.** TPCRDR reads the swappable data area and
  SFT with offsets chosen by the DOS version: one layout for DOS 3.1-3.3,
  another for DOS 4 and later (EtherDFS's DOSSTRUC.H is the reference). It
  refuses DOS 3.0 and older. Tested: MS-DOS 3.31 and FreeDOS 1.4 in QEMU.
  Everything else in the README table is untested; say so in any claim.
* **Two links, one redirector.** TurboDOS86 `pcsmp/freedos-ap/cktrdr.asm`
  defines `CKTSMP` and includes `src/tpcrdr.asm` to make CKTRDR.COM, for
  FreeDOS on a processor of a TurboDOS86 PC. Its link (`cktlink.inc`,
  `cktinst.inc`) is there. That processor may not use I/O ports: keep them
  out of the common code. After a change to `tpcrdr.asm` or `tdfn.inc`,
  assemble CKTRDR too and run TurboDOS86 `pcsmp/tests/fdaptest.py`.
* **NET.COM writes into TPCRDR's tables.** After a change to the drive
  tables, `ftab`, `clen`, `live`, the hooks or the packet driver handle,
  check `netapi.inc` and net.asm, and raise `NA_VER` if an old NET would do
  harm. Whatever TPCRDR caches per drive, `setmap` in net.asm must reset.
  A new interrupt hook must be put back by NET STOP.
* **FCB opens** need INT 2Fh AX=120Ch after the SFT is filled, or DOS
  reports "FCB unavailable".
* **Not re-entrant.** TPCRDR runs on its own 768-byte stack and refuses a
  nested call (`busy`). Don't call DOS from inside a redirector handler
  unless the call is known to be safe there.
* **[busy]** is taken before anything is saved and given back with the last
  instruction, because TURBOPRN calls us from the timer interrupt. It is 2
  while DOS asks Abort, Retry, Fail; INT 2Fh 1122h (a program ends) frees it
  after Abort, and ends the print job.
* **Functions for programs** use process id 1, DOS files process id 0, so
  that tdfsd keeps their searches apart. The current directory is one per
  drive for both: `setdrv` goes to the root, and `resolve` caches that.
* **A server that goes away.** A call that gets no answer ends with error
  15h; `lost` then runs it again from the start, so a handler must not
  change the SFT or the search block before its last request has worked.
  The prompt is INT 2Fh AX=1206h. FreeDOS 1.4 loses its answer from the
  second time on, so there TPCRDR catches it at INT 24h.
* **Control frames are padded to 60 bytes in their buffer** by `xmit`, so
  `ctlbuf` must be that long. When it was 34, each ACK and HELLO wiped the
  start of `databuf`, and a request sent again after a restart was empty.
* **Reads** ask for at most 128 records per request (`MAXRD`): tdfsd
  queues all continuation replies at once.
* **Receive queue.** When the 4-message queue is full, frames stay in the
  packet ring; dropping them cost a 500 ms resend on 8% of frames.
* **Link protocol version 1** (`LKVER` in linkdef.inc): plain ACKs, no ACK
  in DATA, no node assignment. HELLO flags bit 0 = polled peer: the client
  only runs the link during DOS calls, so tdfsd must not PING it or drop its
  sessions after 8 s of quiet. It claims node 0x0100 without ASSIGN, so
  tdfsd keeps its link private (tdfsd PR 8, "Addressing"). If you move it to
  version 2 or 3, follow tdfsd docs/link-protocol.md exactly and test
  against tdfsd main.
* **One tdfsd per Ethernet segment.** A client broadcasts HELLO until a
  tdfsd answers, and a second tdfsd on the segment could take it over.
  Each PC needs its own MAC: tdfsd keeps one link per MAC.
* **Sub-directories** are TurboDOS/PC style: an empty file with f2 and t1
  whose last-record byte count is the user number holding its files, with
  "." and ".." entries. tdfsd keeps those in `.TPCDOT`/`.TPCDOTDOT` and the
  `user.turbodos.lrbc` xattr.
* **QEMU NE2000.** The isa8_eth packet driver uses word I/O on a 386 while
  the card is in byte mode, which QEMU's `ne2k_isa` can't take. The rig uses
  `ne2000q.com`, the same driver with its 186 check off (byte 0x199F = 0).
* **FreeDOS** has no serial console: FreeCOM takes no input after
  `CTTY AUX`. Use the screen (VNC, `tools/shot.sh`). TurboDOS/PC does not
  run on FreeDOS at all; only TPCRDR does.
* Not done yet: any real-hardware test of locks and printing.

## Conventions

* NASM syntax, 8-space indent, comments on the right. The header of each
  .asm file says what it is and how to assemble it.
* Commit messages: a subject line, then a short body on what changed and
  why.
* Update README.md (and DESIGN.md for design changes) when behaviour, the
  DOS support table or the commands change.

## Nightly and stable systems (required)

John (2026-12-28): the systems built from these repositories come in two
kinds, so that none of them falls behind and visitors only get tested
builds.

* **Nightly: the lab** on nexus2 follows the default branch of every
  repository. It is rebuilt from them every night and checked with
  `./lab test`.
* **Stable: everything else.** The live demo, the board zips, the release
  images, pxe01's images and floppies, turbodos01, `tdfsd-member` on the
  Pi and the boards themselves change only at a release that John tags
  (`v1.44`, `v1.45` and so on). The published manuals are the exception: see
  "Manuals and PDFs".

**Nightly**

1. A nightly job on nexus2 pulls each default branch, rebuilds the lab
   machines the new commits reach (table below), runs `./lab test`, and
   reports the result. It keeps the build it replaces, as
   `work/lab-before-<commit>/RESTORE.txt` does, and puts it back if the test
   fails. The job runs at 04:00 (`nightly/nightly.py` in the lab, see "The
   nightly update" in its README), so don't rebuild the lab by hand after a
   merge. `./lab nightly` shows the last result.
2. A failed nightly is a bug in the default branch: fix it with a pull
   request, as any other.
3. The lab's pcsmp-fat: check for Telnet and VNC users before a restart. If
   someone is connected, leave it for the next night (the job) or ask John
   (by hand).
4. After a new tdfsd binary in the lab, John reruns `setcap` with sudo. The
   nightly job leaves the running tdfsd alone until he has.

**Stable**

1. Only when John tags a release, build every stable system from that tag,
   not from the default branch, and test each as its README says.
2. Files in git (the zips and images) go into a follow-up pull request.
   Every version stays in the history, so they change only at a release.
   Copy them to `/mnt/project-files/` as well, beside the copies that are
   already there.
3. Running machines get the new build only then. First keep what you
   replace, and say where the copy is.
4. Proxmox only through proxmox-iac, never by hand. Files on a board's own
   disk (the Min-eZ's M:, the Agon's SD card) need John's yes each time.
5. If a session can't reach a machine (nexus2, the Pi, a board), say so and
   list what is still to be updated.

| Source | Nightly (the lab) | Stable (at a release) |
|---|---|---|
| tdfsd `src/` | the lab's tdfsd | `tdfsd-member` on the Pi |
| tdfsd `turbodos/`, `boot/` | x86-1 to x86-3, the pcsmp machines | the live demo, the pcsmp image (`pcsmp/build.sh` takes `CONANS.A`), pxe01's images, turbodos01 |
| RomWBW | z80-1 to z80-3, sc126-1 (`./lab build z80`, `sc126`) | `turbodos-VERSION-z80-simh.zip` in TurboDOS_Z80 `images/` (`release/mkz80.sh`) |
| TurboDOS86 OS modules, `pcsmp/`, `tools/` | pcsmp, pcsmp-fat, smp, smp-sa, the x86 slaves | the live demo (`live-demo/`), `images/turbodos-VERSION-pcsmp.zip` (`release/mkpcsmp.sh`), the SMP PCs that pxe01 boots, turbodos01 |
| TurboDOS86 `docs/manuals/` | none | the manuals in the live demo (the PDFs and nexus2: at every change, see "Manuals and PDFs") |
| TurboDOS_Z80 OS modules, `cmds/` | every Z80 machine in the lab | the Z80 SIMH image, the Min-eZ and Agon zips, the Z80 part of the pcsmp image, the Min-eZ, the Agon |
| TurboDOS_Z80 `Min-Ez/`, `Agon/` | none (the boards are not in the lab) | that board's zip, that board (John's yes for its disk) |
| tpcnet | the dos-1 and fdos-1 floppies | the live demo (TPCRDR, and CKTRDR built from `tpcrdr.asm`), pxe01's floppies, turbodos01 |
| emu2-cpm86-TurboDOS | the lab's tools (`./lab build tools`) | none: it builds the others |

## Manuals and PDFs (required)

John (2026-12-28): whenever the manuals change, make their PDFs again and
put them in the repository and on nexus2. This also holds between releases.
The quick start guides count as manuals.

| Text (the master) | PDF | Command |
|---|---|---|
| TurboDOS86 `docs/manuals/` | TurboDOS86 `docs/pdf/` | `python3 docs/tools/build_pdfs.py docs/manuals docs/pdf` |
| TurboDOS_Z80 `Min-Ez/package/Min-eZ-Quick-Start.md`, `Agon/package/AgonLight2-Quick-Start.md` | beside the text | `DOCTOOLS=.../TurboDOS86/docs/tools package/mkpackage.py --guide BOARD` |

1. Commit the new PDFs in the same pull request as the text, and look at the
   changed pages first. Commit only the PDFs whose text changed.
2. After the merge, copy the changed PDFs from the default branch to
   `/home/jrl/turbodos_docs/pdf/` on nexus2, and the changed files of its
   `markdown/`, `wiki/` and `docx/` too. If you can't reach nexus2, say so and
   list the files.
3. A change in another repository that changes what a manual says needs the
   manual's pull request, with the PDFs, too.

TurboDOS86 `docs/tools/README.md` has the requirements and the details.

## Related repositories

All in the TurboDOS GitHub organisation:

| Repository | What it is |
|---|---|
| [tdfsd](https://github.com/TurboDOS/tdfsd) | Linux file server: node 0x0101, the link protocol, the 8086 drivers (CKTSER, CKTNE2, CKTVIO) and boot loaders |
| [RomWBW](https://github.com/TurboDOS/RomWBW) | Z80 TurboDOS drivers for RomWBW boards (M80), incl. CKTWBW (serial) and CKTW55 (W5500) to tdfsd |
| [tpcnet](https://github.com/TurboDOS/tpcnet) | DOS clients of tdfsd over a packet driver: TPCRDR (INT 2Fh redirector) and TURBOPC.DRV |
| [emu2-cpm86-TurboDOS](https://github.com/TurboDOS/emu2-cpm86-TurboDOS) | CP/M-86 emulator with TurboDOS T-functions; runs TASM, TLINK, PACKAGE, and Z80 tools (M80, GEN) under TZ80.CMD |
| [TurboDOS86](https://github.com/TurboDOS/TurboDOS86) | TurboDOS 8086 OS module sources (.A), verified against the shipped .O files |
| [TurboDOS_Z80](https://github.com/TurboDOS/TurboDOS_Z80) | TurboDOS Z80 OS module sources (.MAC), verified against the shipped .REL files, and the Min-eZ (eZ80) drivers |

How they depend on each other:

* The link protocol lives in tdfsd `docs/link-protocol.md`. A change to it
  goes into `src/link.c`, the three 8086 drivers, CKTWBW and CKTW55 in
  RomWBW, and `src/link.inc` in tpcnet (which still speaks version 1).
* All TurboDOS system builds (8086 sysgen, Z80 M80/GEN) run under emu2 from
  emu2-cpm86-TurboDOS. Use a build from its default branch `local/cpm86`:
  older emus lack fixes the builds need (C-152 parse leaves DX at the end of
  the name, needed for GEN options under TZ80).

## The lab (John's machine)

`~/src/turbodos-lab` on nexus2 runs everything together: one tdfsd, three
8086 slaves in QEMU (serial, NE2000, virtio-net), three Z80 RomWBW masters
in SIMH, an SC126 (Z180, W5500) in EmulatorKit, and MS-DOS and FreeDOS PCs
with TPCRDR or TurboDOS/PC. Its README.md is the reference.

* `./lab up` / `./lab down` start and stop it, `./lab test` checks that
  every machine answers and sees the shared drive, `./lab status`,
  `./lab restart NAME`, `./lab log NAME`, `./lab build x86|z80|sc126|rom|tools`.
  Settings are in `lab.conf`; `./lab down; ./lab up` after a change.
* Its `tdfsd/`, `RomWBW/` and `emu2-cpm86-TurboDOS/` are clones of these
  repositories, and `./lab build` builds from them. tpcnet is in `~/src/tpcnet`.
* nexus2 can push to GitHub: `gh` is signed in as John and is git's
  credential helper for github.com. Push a branch and open the PR from
  there; git bundles are no longer needed.
* Consoles are telnet ports 2301-2303 (8086), 2311-2313 (Z80), 2321
  (SC126), 2331 (dos-1); fdos-1 is VNC only.
