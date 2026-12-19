#!/usr/bin/env python3
"""Drive the DOS QEMU via its HMP monitor socket.
  dosctl.py screen            print the 80x25 text screen
  dosctl.py type 'DIR C:\\n'   type text (\\n = Enter)
  dosctl.py hmp 'info ...'    raw monitor command
"""
import socket, sys, time, os
SOCK = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'run', 'mon.sock')
def hmp(cmd):
    s = socket.socket(socket.AF_UNIX); s.connect(SOCK); s.settimeout(2)
    buf = b''
    def rd():
        nonlocal buf
        while not buf.endswith(b'(qemu) '):
            try: c = s.recv(65536)
            except socket.timeout: break
            if not c: break
            buf += c
    rd(); buf = b''
    s.sendall(cmd.encode() + b'\n'); rd(); s.close()
    return buf.decode('latin1')
KEYS = {' ':'spc','\n':'ret','.':'dot',',':'comma','/':'slash','\\':'backslash','-':'minus','=':'equal',
        ':':'shift-semicolon',';':'semicolon','*':'shift-8','?':'shift-slash','>':'shift-dot','<':'shift-comma',
        '"':'shift-apostrophe',"'":'apostrophe','_':'shift-minus','#':'shift-3','|':'shift-backslash','+':'shift-equal',
        '\b':'backspace','\x1b':'esc','[':'bracket_left',']':'bracket_right','!':'shift-1','@':'shift-2','$':'shift-4','%':'shift-5','&':'shift-7','(':'shift-9',')':'shift-0'}
def key(c):
    if c in KEYS: return KEYS[c]
    if c.isupper(): return 'shift-' + c.lower()
    return c
def typ(t):
    for c in t:
        hmp('sendkey ' + key(c)); time.sleep(0.04)
def screen():
    p = os.path.join(os.path.dirname(SOCK), 'scr.bin')
    os.makedirs(os.path.dirname(p), exist_ok=True)
    hmp(f'pmemsave 0xb8000 4000 "{p}"'); time.sleep(0.1)
    d = open(p, 'rb').read()
    lines = [bytes(d[i*160 + j*2] for j in range(80)).decode('cp437').rstrip() for i in range(25)]
    while lines and not lines[-1]: lines.pop()
    return '\n'.join(lines)
def run(cmd, timeout=120):
    """Type one command and wait for the next prompt; return the screen."""
    before = screen()
    typ(cmd + '\n')
    t = time.time()
    time.sleep(0.5)
    while time.time() - t < timeout:
        sc = screen()
        last = sc.split('\n')[-1] if sc else ''
        if sc != before and len(last) == 2 and last[1] == '>':
            return sc
        time.sleep(0.5)
    return screen() + '\n[timeout]'
if __name__ == '__main__':
    c = sys.argv[1]
    if c == 'screen': print(screen())
    elif c == 'type': typ(sys.argv[2].encode().decode('unicode_escape'))
    elif c == 'run':
        for cmd in sys.argv[2:]:
            r = run(cmd)
        print(r)
    elif c == 'hmp': print(hmp(sys.argv[2]))
