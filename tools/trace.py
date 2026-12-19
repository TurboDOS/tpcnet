#!/usr/bin/env python3
"""Decode a tdfsd -t trace: one line per DATA message (dir, fn, user, FCB name, S1, CR, record dir entry)."""
import sys, re
lines = open(sys.argv[1]).read().split('\n')
i = 0
while i < len(lines):
    m = re.match(r'(\S+) link\d+ ([TR]) (\w+)\s+seq=(\d+) len=(\d+)', lines[i])
    i += 1
    if not m: continue
    data = []
    while i < len(lines) and lines[i].startswith('    '):
        data += [int(x, 16) for x in lines[i].split()]; i += 1
    if m.group(3) != 'DATA' or len(data) < 0x38: continue
    d = data; fcb = d[0x13:0x13+36]
    name = ''.join(chr(c & 0x7f) for c in fcb[1:12])
    fn = ('T' if d[0x12] & 0x20 else 'C') + str(d[0x0C])
    s = f"{m.group(2)} {fn:4} AL={d[0x0B]:02X} u={d[0x12]&0x1f:2} {fcb[0]:02X}:{name} S1={fcb[13]:02X} CR={fcb[32]:02X}"
    if len(d) > 0x38 and m.group(2) == 'T' and d[0x0C] in (17, 18) and d[0x0B] < 4:
        e = d[0x38 + 32*d[0x0B]: 0x38 + 32*d[0x0B] + 32]
        s += f"  entry u={e[0]} {''.join(chr(c&0x7f) for c in e[1:12])} attr={''.join('%02X'%(c&0x80) for c in e[1:12])} S1={e[13]:02X}"
    print(s)
