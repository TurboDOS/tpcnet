#!/usr/bin/env python3
"""Test TPCRDR and TURBOPC.DRV on emulated DOS PCs against a private tdfsd.

  run/dostest.py [-k] TEST ...      TEST = loss, prompt, abort, locks, functions, print, net,
                                  gone (-k keeps the work directory)

Needs qemu-system-i386, nasm and:
  TDFSD   the tdfsd program            (default tdfsd/tdfsd)
  IMAGES  directory with the floppies  (default images/): dos331rdr.img and
          dos331.img as run/mkfloppy.sh makes them, fd14.img for FreeDOS.
          They are copied, never changed.
  TPCFILES  directory with the TurboDOS/PC programs, for the tests abort and print
          (and net, which leaves out printing without them)
The programs under test are assembled from src/ and replace those on the
floppies. Everything runs in a temporary directory; the lab is not touched.
"""
import os, re, shutil, socket, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
TOP = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(TOP, 'tools'))
from fat12 import Fat12
from dosctl import KEYS

IMAGES = os.environ.get('IMAGES', os.path.join(TOP, 'images'))
TDFSD = os.path.abspath(os.environ.get('TDFSD', os.path.join(TOP, 'tdfsd', 'tdfsd')))
PORT = 7300 + os.getpid() % 500 * 4
# programs the tests don't use, to make room on the floppy
SPARE = ('LINK.EXE GWBASIC.EXE EGA.CPI FDISK.COM KEYBOARD.SYS RESTORE.COM BACKUP.COM DATACOPY.EXE '
         'PRINT.COM PRINTER.SYS COUNTRY.SYS 4201.CPI').split()
fails = []
KIDS = []


def spawn(cmd, log):
    KIDS.append(subprocess.Popen(cmd, stdout=open(log, 'w'), stderr=subprocess.STDOUT))
    return KIDS[-1]


def check(what, ok, show=''):
    print(('ok    ' if ok else 'FAIL  ') + what, flush=True)
    if not ok:
        fails.append(what)
        if show:
            print('      | ' + show.replace('\n', '\n      | '), flush=True)


def assemble(src, out):
    subprocess.check_call([os.environ.get('NASM', 'nasm'), '-f', 'bin', '-i', TOP + '/src/', '-o', out, src])


class Server:
    def __init__(self, d):
        self.d, self.p, self.n = d, None, 0
        for s in ('A', 'B', 'spool', 'sys'):
            os.mkdir(os.path.join(d, s))
        with open(d + '/tdfsd.conf', 'w') as f:
            f.write(f'listen = none\nnode = 0x0101\nsysdir = {d}/sys\ndrive A = {d}/A\ndrive B = {d}/B\n'
                    f'spooldir = {d}/spool\nether = udp:127.0.0.1:{PORT}\n')
        self.start()

    def start(self):
        self.n += 1
        self.p = spawn([TDFSD, '-c', self.d + '/tdfsd.conf', '-v', '-t', f'{self.d}/trace{self.n}.txt'],
                       f'{self.d}/tdfsd{self.n}.log')

    def stop(self):
        self.p.terminate()
        self.p.wait()


class PC:
    """kind: rdr = DOS 3.31 with TPCRDR, pc = TurboDOS/PC, fd = FreeDOS with TPCRDR"""
    count = 0

    def __init__(self, d, kind, files=(), load=()):
        PC.count += 1
        self.kind, n = kind, PC.count
        self.dir = f'{d}/{kind}{n}'
        os.mkdir(self.dir)
        self.img = self.dir + '/a.img'
        shutil.copyfile(f"{IMAGES}/{dict(rdr='dos331rdr', pc='dos331', fd='fd14')[kind]}.img", self.img)
        f = Fat12(self.img)
        for s in SPARE:
            f.delete(s)
        for s in ('TPCRDR.COM', 'TURBOPC.DRV', 'TPCNAME.COM'):
            if f.find(s):
                f.put(open(f'{d}/build/{s}', 'rb').read(), s)
        for path in files:
            f.put(open(path, 'rb').read(), os.path.basename(path))
        net = ['TPCRDR F:=A G:=B'] if kind != 'pc' else ['TURBOPC2', 'TURBOPC3', 'TPCNAME']
        bat = ['@ECHO OFF', 'PROMPT $P$G', 'NE2000Q 0x60 5 0x300'] + net + list(load) + ['ECHO READY', '']
        f.put('\r\n'.join(bat).encode(), 'AUTOEXEC.BAT')
        f.save()
        self.mon = self.dir + '/mon'
        self.p = spawn(
            ['qemu-system-i386', '-M', 'pc', '-m', '4', '-rtc', 'base=1999-05-05', '-display', 'none', '-vga', 'std',
             '-drive', f'file={self.img},if=floppy,format=raw', '-boot', 'a',
             '-monitor', f'unix:{self.mon},server,nowait',
             '-netdev', f'dgram,id=n0,local.type=inet,local.host=127.0.0.1,local.port={PORT + n},'
                        f'remote.type=inet,remote.host=127.0.0.1,remote.port={PORT}',
             '-device', f'ne2k_isa,netdev=n0,iobase=0x300,irq=5,mac=52:54:00:00:03:{n:02x}'],
            self.dir + '/qemu.log')
        while not os.path.exists(self.mon):
            time.sleep(0.1)

    def hmp(self, cmd):
        s = socket.socket(socket.AF_UNIX)
        s.settimeout(5)
        s.connect(self.mon)
        for c in (None, cmd):
            if c:
                s.sendall(c.encode() + b'\n')
            b = b''
            while not b.endswith(b'(qemu) '):
                b += s.recv(65536)
        s.close()

    def mem(self, addr, n):
        self.hmp(f'pmemsave {addr} {n} "{self.dir}/mem"')
        return open(self.dir + '/mem', 'rb').read()

    def screen(self):
        # FreeDOS scrolls by moving the start of the page (0040:004E)
        d = self.mem(0xB8000 + int.from_bytes(self.mem(0x44E, 2), 'little'), 4000)
        rows = [bytes(d[i * 160:i * 160 + 160:2]).decode('cp437').rstrip() for i in range(25)]
        return '\n'.join(rows).rstrip()

    def type(self, text):
        for c in text:
            self.hmp('sendkey ' + KEYS.get(c, 'shift-' + c.lower() if c.isupper() else c))
            time.sleep(0.03)

    def wait(self, text, secs=60):
        end = time.time() + secs
        while time.time() < end:
            sc = self.screen()
            if text(sc) if callable(text) else text in sc:
                return sc
            time.sleep(0.2)
        return self.screen() + '\n[timeout]'

    def start(self, cmd):
        self.type('cls\n')
        self.wait(lambda s: s.strip() in ('A:\\>', 'F:\\>'), 20)
        self.type(cmd + '\n')

    def end(self, secs=60):
        return self.wait(lambda s: s.count('\n') > 0 and s.endswith(':\\>'), secs)

    def run(self, cmd, secs=60):
        self.start(cmd)
        return self.end(secs)

    def file(self, name):
        f = Fat12(self.img)
        return f.get(name) if f.find(name) else None


def booted(*pcs):
    for p in pcs:
        s = p.wait('READY', 90)
        if 'READY' not in s:
            check(f'{p.kind}: DOS starts', False, s)
            raise SystemExit(1)


def test_loss(d, srv):
    """The server goes away and comes back, in use and idle."""
    big = os.urandom(300000)
    open(d + '/A/BIG.DAT', 'wb').write(big)
    open(d + '/A/ONE.TXT', 'w').write('first file\r\n')
    open(d + '/B/TWO.TXT', 'w').write('second file\r\n')
    out = os.urandom(200000)
    open(d + '/OUT.DAT', 'wb').write(out)
    # another BIG.DAT in a directory: a file must not turn into its namesake
    big2 = os.urandom(300000)
    os.mkdir(d + '/A/SUB')
    open(d + '/A/SUB/BIG.DAT', 'wb').write(big2)
    pcs = [PC(d, k, [d + '/OUT.DAT']) for k in KINDS]
    booted(*pcs)

    def sane(when):
        for p in pcs:
            for i in (1, 2):
                s = p.run('dir f:')
                check(f'{p.kind}: DIR F: {when} ({i})', all(x in s for x in ('ONE ', 'BIG ', 'bytes free')) and
                      re.search('300,?0(00|32)', s) and 'TWO' not in s and s.count('TXT') == 1, s)
                s = p.run('type g:two.txt')
                check(f'{p.kind}: TYPE G: {when} ({i})', 'second file' in s, s)

    for down, when in ((12, 'after a long loss'), (0.3, 'after a quick restart')):
        for p in pcs:
            p.start('copy f:big.dat a:big.dat')
        time.sleep(1.0)
        srv.stop()
        time.sleep(down)
        srv.start()
        for p in pcs:
            s = p.end(60)
            got = p.file('BIG.DAT')
            if p.kind != 'pc':  # TURBOPC2 itself takes a failed read for the end of the file
                check(f'{p.kind}: COPY from F: fails or is whole ({when}, {len(got or b"")} bytes)',
                      '1 File' not in s and '1 file' not in s or got == big, s)
        sane(when)
    for p in pcs:
        if p.kind != 'pc':
            p.run('del a:big.dat')
            p.run('dir f:\\sub')
            p.start('copy f:\\sub\\big.dat a:big.dat')
    time.sleep(1.0)
    srv.stop()
    srv.start()
    for p in pcs:
        if p.kind != 'pc':
            s = p.end(60)
            check(f'{p.kind}: COPY from a directory is whole after a quick restart', p.file('BIG.DAT') == big2, s)
            p.run('del a:big.dat')
    sane('after a restart in a directory')
    for p in pcs:
        if p.kind != 'pc':
            p.run('dir f:\\sub')
    srv.stop()
    srv.start()
    for p in pcs:
        if p.kind != 'pc':
            s = p.run('copy f:\\sub\\big.dat a:big.dat')
            check(f'{p.kind}: COPY from a cached directory after an idle restart', p.file('BIG.DAT') == big2, s)
    sane('after a restart while idle')
    for p in pcs:
        p.start(f'copy a:out.dat f:out{p.kind}.dat')
    time.sleep(1.0)
    srv.stop()
    srv.start()
    for p in pcs:
        s = p.end(60)
        f = f'{d}/A/OUT{p.kind.upper()}.DAT'
        n = open(f, 'rb').read() if os.path.exists(f) else b''
        check(f'{p.kind}: COPY to F: fails or is whole ({len(n)} bytes)', '1 File' not in s and '1 file' not in s or n == out, s)
    for p in pcs:
        p.run('del a:big.dat')  # FreeDOS asks before it overwrites
        s = p.run('copy f:big.dat a:big.dat', 90)
        check(f'{p.kind}: COPY from F: is whole again', p.file('BIG.DAT') == big, s)


def test_prompt(d, srv):
    """No server: DOS asks Abort, Retry, Fail, and each answer works."""
    open(d + '/A/ONE.TXT', 'w').write('first file\r\n')
    big = os.urandom(300000)
    open(d + '/A/BIG.DAT', 'wb').write(big)
    pcs = [PC(d, k) for k in KINDS if k != 'pc']
    booted(*pcs)

    def asked(s):
        return s.endswith('?') and 'bort' in s

    def ask(cmd):
        for p in pcs:
            p.start(cmd)
        for p in pcs:
            s = p.wait(asked, 60)
            check(f'{p.kind}: {cmd}: DOS asks', 'bort' in s and 'etry' in s and 'ail' in s and 'drive F' in s and 'ot ready' in s, s)

    def answer(key, good, what):
        time.sleep(0.5)
        for p in pcs:
            p.type(key)
        for p in pcs:
            s = p.end(60)
            check(f'{p.kind}: {what}', good(p, s), s)

    srv.stop()
    ask('type f:one.txt')
    srv.start()
    answer('r', lambda p, s: 'first file' in s, 'Retry carries on when the server is back')
    for p in pcs:
        p.start('copy f:big.dat a:big.dat')
    time.sleep(1.0)
    srv.stop()
    for p in pcs:
        s = p.wait(asked, 60)
        check(f'{p.kind}: COPY: DOS asks', asked(s), s)
    srv.start()
    answer('r', lambda p, s: p.file('BIG.DAT') == big, 'COPY is whole after Retry')
    srv.stop()
    ask('type f:one.txt')
    answer('f', lambda p, s: 'first file' not in s, 'Fail ends the command')
    ask('type f:one.txt')
    answer('a', lambda p, s: 'first file' not in s, 'Abort ends the command')
    ask('type f:one.txt')
    srv.start()
    answer('r', lambda p, s: 'first file' in s, 'Retry works after an Abort')
    for p in pcs:
        s = p.run('dir f:')
        check(f'{p.kind}: DIR F: still works', 'ONE ' in s and 'bytes free' in s, s)


def test_abort(d, srv):
    """Abort while TURBOPRN (in TPCFILES) has something to print: it calls
    TPCRDR from the timer during the question."""
    shutil.copyfile(os.environ['TPCFILES'] + '/turboprn.com', d + '/TURBOPRN.COM')
    shutil.copyfile(os.environ['TPCFILES'] + '/print.com', d + '/PRINT.COM')
    open(d + '/A/ONE.TXT', 'w').write('first file\r\n')
    open(d + '/A/BIG.TXT', 'w').write('a line to print\r\n' * 20000)
    for k in KINDS:
        if k == 'pc':
            continue
        p = PC(d, k, [d + '/TURBOPRN.COM', d + '/PRINT.COM'], ['A:TURBOPRN'])
        booted(p)
        p.run('a:print p=a')
        p.start('copy f:big.txt prn')
        time.sleep(2)
        srv.stop()
        s = p.wait(lambda s: s.endswith('?') and 'bort' in s, 60)
        check(f'{k}: DOS asks', 'bort' in s, s)
        time.sleep(2)
        p.type('a')
        p.end(60)
        srv.start()
        time.sleep(2)
        s = p.run('type f:one.txt')
        check(f'{k}: F: works after Abort', 'first file' in s, s)
        p.p.kill()


def test_locks(d, srv):
    """Two PCs lock regions of one file, with every kind on either side."""
    open(d + '/A/LOCK.DAT', 'wb').write(bytes(1000))
    com = d + '/LOCKS.COM'
    assemble(HERE + '/dos/locks.asm', com)
    pcs = [PC(d, k, [com]) for k in KINDS + KINDS[:1]]
    booted(*pcs)
    for one, two in [(a, b) for i, a in enumerate(pcs) for b in pcs[i + 1:]]:
        for p in (one, two):
            p.start('locks')
            p.wait('= ok', 20)

        def key(p, k, want, what):
            p.type(k)
            s = p.wait(lambda s: re.search(rf'\n{k} (ok|[0-9A-F]{{4}})$', s), 20)
            check(f'{one.kind}/{two.kind}: {what}', s.endswith(f'{k} {want}'), s)

        key(one, 'a', 'ok', 'the first locks record 0')
        key(two, 'b', '0021', 'the second is refused in record 0')
        key(two, 'c', 'ok', 'the second locks record 1')
        key(one, 'd', '0021', 'the first is refused over records 0 and 1')
        key(one, 'e', 'ok', 'a lock past the end of the file')
        key(two, 'e', '0021', 'the second is refused there')
        key(one, 'F', '0021', 'unlock of a region that is not locked')
        key(one, 'A', 'ok', 'the first unlocks record 0')
        key(two, 'b', 'ok', 'the second gets it')
        two.type('q')
        two.end(20)
        key(one, 'd', 'ok', 'locks go when the program ends')
        one.type('q')
        one.end(20)


def test_functions(d, srv):
    """TurboDOS functions: the same answers as with TurboDOS/PC."""
    com = d + '/TFN.COM'
    assemble(HERE + '/dos/tfn.asm', com)
    out = {}
    for k in ['pc'] + [k for k in KINDS if k != 'pc']:
        for n in os.listdir(d + '/A'):
            os.remove(f'{d}/A/{n}')
        open(d + '/A/ONE.TXT', 'wb').write(b'1' * 128 + b'2' * 128)
        open(d + '/B/TWO.TXT', 'wb').write(b'3' * 128)
        p = PC(d, k, [com])
        booted(p)
        p.run('a:tfn > a:out.txt')
        p.run('type a:out.txt')     # and it is on the disk
        out[k] = (p.file('OUT.TXT') or b'').decode('cp437').splitlines()
        p.p.kill()
    for k in out:   # not the same: where DOS loads TFN, and the first spool drive
        out[k] = [re.sub('^(C33.{16})....', r'\1', l) for l in out[k]]
        out[k][4:5] = [re.sub('FF..', 'FF', l, count=1) for l in out[k][4:5]]
    for k in out:
        if k == 'pc':
            continue
        same = [a == b for a, b in zip(out[k], out['pc'])]
        check(f'{k}: {len(same)} calls answer as with TurboDOS/PC', out[k] and len(out[k]) == len(out['pc']) and all(same),
              '\n'.join(f'{a}\n{b}   <- TurboDOS/PC' for a, b in zip(out[k], out['pc']) if a != b))


def test_print(d, srv):
    """TurboDOS/PC's TURBOPRN, PRINT, PRINTER and DATETIME (in TPCFILES)."""
    src = os.environ['TPCFILES']
    files = []
    for n in ('turboprn.com', 'print.com', 'printer.com', 'datetime.com'):
        files.append(f'{d}/{n.upper()}')
        shutil.copyfile(f'{src}/{n}', files[-1])
    open(d + '/A/ONE.TXT', 'w').write('first file\r\n')
    files.append(d + '/LOCAL.TXT')
    open(files[-1], 'w').write('from the PC\r\n' * 20)

    def jobs():
        """the finished jobs in tdfsd's spool directory, oldest first"""
        fs = [f'{d}/spool/{n}' for n in os.listdir(d + '/spool') if n.endswith('.prn')]
        return [open(f, 'rb').read().rstrip(b'\0') for f in sorted(fs, key=os.path.getmtime)]

    for k in KINDS:
        p = PC(d, k, files, ['A:TURBOPRN'])
        booted(p)
        old = len(jobs())
        s = p.run('a:print')
        check(f'{k}: PRINT shows LOCAL at first', 'LOCAL' in s, s)
        s = p.run('a:print p=a')
        check(f'{k}: PRINT P=A', 'PRINTER A' in s, s)
        p.run('copy f:one.txt prn')
        p.run('type f:one.txt >prn')
        time.sleep(2)
        part = [n for n in os.listdir(d + '/spool') if n.endswith('.part')]
        check(f'{k}: the text goes out while the job is open', len(part) == 1 and
              os.path.getsize(f'{d}/spool/{part[0]}') >= 24, str(os.listdir(d + '/spool')))
        s = p.run('a:print')
        new = jobs()[old:]
        check(f'{k}: the job ends with the next program', len(new) == 1 and new[0].count(b'first file') == 2, f'{new} {s}')
        s = p.run('a:print d=f q=a')
        check(f'{k}: PRINT D=F Q=A', 'DRIVE F' in s and 'QUEUE A' in s, s)
        p.run('copy f:one.txt prn')
        spool = os.listdir(d + '/A')
        s = p.run('a:print')
        new = jobs()[old + 1:]
        check(f'{k}: spooled to a file, printed, file deleted', '-PRINT-A.001' in spool and len(new) == 1 and
              b'first file' in new[0] and not [n for n in os.listdir(d + '/A') if n.startswith('-')], f'{spool} {new} {s}')
        p.run('a:print p=a')
        srv.stop()
        s = p.run('copy a:local.txt prn')
        check(f'{k}: the PC goes on when the server is gone', s.endswith(':\\>'), s)
        srv.start()
        time.sleep(2)
        p.run('a:print')
        old = len(jobs())
        p.run('copy a:local.txt prn')
        s = p.run('a:print')
        check(f'{k}: printing works again after that', any(b'from the PC' in j for j in jobs()[old:]), f'{jobs()[old:]} {s}')
        s = p.run('a:print l')
        check(f'{k}: PRINT LOCAL', 'LOCAL' in s, s)
        s = p.run('a:printer a')
        check(f'{k}: PRINTER A', 'QUEUE A' in s, s)
        p.run('a:datetime')
        p.start('date')         # the PC's own clock says 1999
        s = p.wait('nter new date', 20)
        check(f'{k}: DATETIME sets the server\'s date', re.search(time.strftime('%m-%d-(20)?%y'), s) is not None, s)
        p.p.kill()


def test_net(d, srv):
    """NET.COM: drives, printer, clock, and removing TPCRDR."""
    com = d + '/LOADSEG.COM'
    assemble(HERE + '/dos/loadseg.asm', com)
    files = [com, d + '/build/NET.COM']
    if 'TPCFILES' in os.environ:
        files.append(d + '/TURBOPRN.COM')
        shutil.copyfile(os.environ['TPCFILES'] + '/turboprn.com', files[-1])
    for x, text in (('A', 'from A'), ('B', 'from B')):
        os.mkdir(f'{d}/{x}/SUB')
        open(f'{d}/{x}/SUB/X.TXT', 'w').write(text + ' sub\r\n')
        open(f'{d}/{x}/X.TXT', 'w').write(text + ' root\r\n')
    for k in KINDS:
        if k == 'pc':
            continue
        p = PC(d, k, files)
        booted(p)

        def net(cmd, want, what, no=None):
            s = p.run('a:' + cmd)
            check(f'{k}: {cmd}: {what}', all(w in s for w in ([want] if isinstance(want, str) else want)) and
                  (no is None or no not in s) and 'timeout' not in s, s)
            return s

        def seg():
            return int(re.search(r'\n([0-9A-F]{4})\n', p.run('a:loadseg'))[1], 16)

        net('net', ['Server 0101 answers, address 02:00:54:44:46:53', 'F: = A\n', 'G: = B\n', 'LPT1: = local printer'],
            'shows everything')
        net('net use h: b', 'H: = B', 'a new drive', 'Warning')
        s = p.run('type h:\\sub\\x.txt')
        check(f'{k}: H: is drive B', 'from B sub' in s, s)
        net('net use h: 0101:a', 'H: = A', 'another drive', 'Warning')
        s = p.run('type h:\\sub\\x.txt')
        check(f'{k}: H: is drive A, not the directory of B from the cache', 'from A sub' in s, s)
        s = p.run('dir h:')
        check(f'{k}: DIR H:', 'SUB' in s and 'bytes free' in s, s)
        s = p.run('copy h:x.txt g:new.txt')
        check(f'{k}: COPY H: to G:', os.path.exists(d + '/B/NEW.TXT') and b'from A root' in open(d + '/B/NEW.TXT', 'rb').read(), s)
        p.run('del g:new.txt')
        net('NET USE I:=B:', 'I: = B', 'written as for TPCRDR')
        net('net use i: /d', 'I: is disconnected', 'gone')
        s = p.run('i:')
        check(f'{k}: DOS has no I: any more', 'nvalid' in s, s)
        net('net', 'H: = A', 'without I:', 'I: =')
        net('net use i: a', 'I: = A', 'and back', 'Warning')
        s = p.run('type i:x.txt')
        check(f'{k}: I: works again', 'from A root' in s, s)
        net('net use j: p', ['J: = P', 'no such drive'], 'a drive the server does not have')
        net('net use j: 0177:a', ['J: = 0177:A', 'does not answer'], 'a server that is not there')
        net('net use j: /delete', 'J: is disconnected', 'gone')
        for cmd, want in (('net use a: a', 'already in use'), ('net use a: /d', 'not a drive of TPCRDR'),
                          ('net use k: /d', 'not a drive of TPCRDR'), ('net use h: q', 'wrong command'),
                          ('net use h: a b', 'wrong command'), ('net use h:', 'wrong command'), ('net foo', 'wrong command'),
                          ('net use lpt1: q', 'wrong command'), ('net stop now', 'wrong command'), ('net /?', 'NET STOP'),
                          ('net use f: /d < f:x.txt', 'a file is open'), ('net stop < f:x.txt', 'a file is open')):
            net(cmd, want, 'refused' if 'net /?' != cmd else 'help')
        p.run('f:')
        net('net use f: /d', 'current drive', 'refused on F:')
        net('net use f: b', 'current drive', 'refused on F:')
        net('net stop', 'current drive', 'refused on F:')
        net('net use h: /d', 'H: is disconnected', 'fine on F:')
        p.run('a:')
        if k == 'rdr':
            p.start('comp f:x.txt i:x.txt')     # opens with FCBs
            p.wait('(Y/N)?', 30)
            p.type('n')
            p.end()
            net('net use i: /d', 'I: is disconnected', 'after COMP')
        else:
            net('net use i: /d', 'I: is disconnected', 'gone')
        s = net('net time', time.strftime('set to %Y-%m-%d %H:'), 'shows the time of the server')
        p.start('date')
        s = p.wait('nter new date', 20)
        check(f'{k}: NET TIME sets the clock', re.search(time.strftime('%m-%d-(20)?%y'), s) is not None, s)
        p.type('\n')
        p.end()

        # printing. The PC has no TURBOPRN yet.
        net('net use lpt1: a', ['LPT1: = printer A', 'Load TURBOPRN'], 'says what is missing')
        net('net use lpt1: /d', 'LPT1: = local printer', 'back')

        # and out of memory, twice
        big = seg()
        net('net stop', 'TPCRDR is removed', 'done')
        small = seg()
        check(f'{k}: NET STOP frees the memory ({(big - small) * 16} bytes)', big - small > 900, f'{big:04X} {small:04X}')
        net('net', 'not loaded', 'nothing there')
        s = [p.run(f'dir {x}:').lower().replace(x + ':', '?:') for x in 'fz']
        check(f'{k}: F: is gone: DOS says the same as for Z:', s[0] == s[1] and 'bytes free' not in s[0], '\n'.join(s))
        s = p.run('tpcrdr f:=b')
        check(f'{k}: TPCRDR loads again', 'F: = B' in s and 'tdfsd at' in s, s)
        s = p.run('type f:x.txt')
        check(f'{k}: and works', 'from B root' in s, s)
        s = p.run('type f:\\sub\\x.txt')
        check(f'{k}: and works in a directory', 'from B sub' in s, s)
        check(f'{k}: at the same place', seg() == big)
        srv.stop()
        net('net', ['0101 does not answer', 'F: = B'], 'without the server')
        net('net time', 'does not tell the time', 'without the server')
        net('net use g: a', ['G: = A', 'does not answer'], 'without the server')
        net('net stop', 'TPCRDR is removed', 'without the server')
        srv.start()
        check(f'{k}: the memory is free again', seg() == small)
        p.run('tpcrdr f:=a')
        s = p.run('type f:x.txt')
        check(f'{k}: loaded a third time', 'from A root' in s, s)
        if 'TPCFILES' not in os.environ:
            continue

        p.run('turboprn')
        n = len([x for x in os.listdir(d + '/spool') if x.endswith('.prn')])

        def job(what):
            nonlocal n
            time.sleep(1)
            fs = sorted((f'{d}/spool/{x}' for x in os.listdir(d + '/spool') if x.endswith('.prn')), key=os.path.getmtime)
            check(f'{k}: {what}', len(fs) == n + 1 and b'from A root' in open(fs[-1], 'rb').read(), fs)
            n = len(fs)

        net('net use lpt1: a', 'LPT1: = printer A', 'direct', 'TURBOPRN')
        p.run('copy f:x.txt prn')
        net('net', 'LPT1: = printer A', 'shown, and it ends the job')
        job('a direct job')
        net('net use lpt1: queue=b', 'LPT1: = spooled on F: for queue B', 'spooled')
        p.run('copy f:x.txt prn')
        net('net use f: b', 'printing is spooled', 'refused')
        job('a spooled job')
        net('net use g: b', 'G: = B', 'another drive')
        net('net use lpt1: /d', 'LPT1: = local printer', 'back')
        net('net use f: /d', 'F: is disconnected', 'the spool drive goes')
        net('net use lpt1: q=a', 'LPT1: = spooled on G: for queue A', 'and G: takes its place')
        net('net use lpt1: /d', 'LPT1: = local printer', 'back')
        net('net use g: /d', 'G: is disconnected', 'no drive is left')
        net('net', 'No drives', 'says so')
        net('net use lpt1: q=a', 'no drive to spool to', 'refused')
        net('net stop', 'TURBOPRN is loaded', 'refused')
        p.p.kill()
    if 'rdr' in KINDS:      # SHARE takes INT 2Fh after TPCRDR
        p = PC(d, 'rdr', files, ['SHARE'])
        booted(p)
        s = p.run('a:net stop')
        check('rdr: NET STOP is refused after SHARE', 'another resident program' in s, s)
        s = p.run('type f:x.txt')
        check('rdr: and TPCRDR still works', 'from A root' in s, s)


def test_gone(d, srv):
    """A second tdfsd (0102) goes away while a PC waits for its answer. The first
    one, which passes the requests on, says so with UNREACH."""
    big = os.urandom(300000)
    os.mkdir(d + '/M')
    open(d + '/M/BIG.DAT', 'wb').write(big)
    open(d + '/M/ONE.TXT', 'w').write('on the second server\r\n')
    open(d + '/A/TWO.TXT', 'w').write('on the first server\r\n')
    lan = f'ether = mcast:230.0.0.1:{PORT + 3}\n'
    srv.stop()
    with open(d + '/tdfsd.conf', 'a') as f:
        f.write(lan + 'probe = 1\n')
    srv.start()
    time.sleep(1)
    with open(d + '/member.conf', 'w') as f:
        f.write(f'listen = none\ncontroller = no\nnode = 0x0102\nsysdir = {d}/sys\ndrive A = {d}/M\n'
                f'mac = 02:00:54:44:02:02\n{lan}')

    def member():
        p = spawn([TDFSD, '-c', d + '/member.conf', '-v'], f'{d}/member{len(KIDS)}.log')
        time.sleep(2)
        return p

    def stop(p):
        p.terminate()
        p.wait()

    def asks(s):
        return re.search(r'(Fail|ail)\)?\?\s*$', s) is not None

    def abort(p, s):            # FreeDOS asks several times for one DIR
        while asks(s):
            n = s.count('bort')
            p.type('a')
            s = p.wait(lambda s: s.endswith(':\\>') or asks(s) and s.count('bort') > n, 40)

    m = member()
    for k in KINDS:
        if k == 'pc':       # TurboDOS/PC knows one server only
            continue
        p = PC(d, k, [d + '/build/NET.COM'])
        booted(p)
        s = p.run('net use h: 0102:a')
        s = p.run('type h:one.txt')
        check(f'{k}: reads the second server', 'on the second' in s, s)
        stop(m)
        p.start('dir h:')           # the request that finds out
        s = p.wait(asks, 40)
        check(f'{k}: DOS asks when the second server has gone', asks(s), s)
        m = member()
        p.type('r')
        s = p.end(20)
        check(f'{k}: Retry when it is back', 'BIG ' in s and 'ONE ' in s, s)
        stop(m)
        p.start('dir h:')
        abort(p, p.wait(asks, 40))
        p.start('dir h:')           # tdfsd itself answers now
        s = p.wait(asks, 40)
        check(f'{k}: DOS asks again later', asks(s), s)
        abort(p, s)
        s = p.run('type f:two.txt')
        check(f'{k}: the first server goes on', 'on the first' in s, s)
        m = member()
        s = p.run('type h:one.txt')
        check(f'{k}: the second server is back', 'on the second' in s, s)
        s = p.run('dir h:no.no')
        check(f'{k}: and says itself that a file is not there', 'not found' in s.lower(), s)
        p.start('copy h:big.dat a:big.dat')
        time.sleep(1)
        stop(m)
        s = p.wait(lambda s: asks(s) or s.endswith(':\\>') and s.count('\n') > 0, 60)
        got = p.file('BIG.DAT')
        check(f'{k}: COPY ends, and is not cut short without a word ({len(got or b"")} bytes)',
              'timeout' not in s and ('1 File' not in s and '1 file' not in s or got == big), s)
        m = member()
        abort(p, s)
        p.run('del a:big.dat')
        p.start('copy h:big.dat a:big.dat')
        time.sleep(1)
        stop(m)
        m = member()
        s = p.end(60)
        got = p.file('BIG.DAT')
        check(f'{k}: COPY over a quick restart ends ({len(got or b"")} bytes)',
              'timeout' not in s and ('1 File' not in s and '1 file' not in s or got == big), s)
        s = p.run('type h:one.txt')
        check(f'{k}: and the second server works', 'on the second' in s, s)


def main():
    args = sys.argv[1:]
    keep = '-k' in args
    tests = [a for a in args if a != '-k']
    if not tests or any('test_' + t not in globals() for t in tests):
        raise SystemExit(__doc__)
    for t in tests:
        d = tempfile.mkdtemp(prefix='dostest-')
        os.mkdir(d + '/build')
        for o, s in (('TURBOPC.DRV', 'tpcpkt'), ('TPCRDR.COM', 'tpcrdr'), ('TPCNAME.COM', 'tpcname'), ('NET.COM', 'net')):
            assemble(f'{TOP}/src/{s}.asm', f'{d}/build/{o}')
        print(f'== {t} ({d})', flush=True)
        try:
            globals()['test_' + t](d, Server(d))
        finally:
            for p in KIDS:
                p.kill()
                p.wait()
            if keep or fails:
                print('kept ' + d)
            else:
                shutil.rmtree(d)
    print(f'{len(fails)} failed' if fails else 'all passed')
    return bool(fails)


KINDS = os.environ.get('KINDS', 'rdr pc fd').split()

if __name__ == '__main__':
    sys.exit(main())
