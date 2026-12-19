#!/usr/bin/env python3
"""Minimal FAT12 floppy-image tool (root directory only).

  fat12.py IMG ls
  fat12.py IMG put FILE [NAME]   add or replace a file (NAME = 8.3 name)
  fat12.py IMG del NAME
  fat12.py IMG get NAME OUT
"""
import os, struct, sys


class Fat12:
    def __init__(self, path):
        self.path = path
        self.d = bytearray(open(path, 'rb').read())
        (self.bps, self.spc, self.res, self.nf, self.nroot, self.tot, _, self.spf) = \
            struct.unpack('<HBHBHHBH', self.d[11:24])
        self.fat0 = self.res * self.bps
        self.root = (self.res + self.nf * self.spf) * self.bps
        self.data = self.root + self.nroot * 32
        self.csize = self.spc * self.bps
        self.nclus = (self.tot * self.bps - self.data) // self.csize + 2

    def fat(self, n):
        o = self.fat0 + n * 3 // 2
        v = self.d[o] | self.d[o + 1] << 8
        return v >> 4 if n & 1 else v & 0xFFF

    def setfat(self, n, v):
        for f in range(self.nf):
            o = self.fat0 + f * self.spf * self.bps + n * 3 // 2
            w = self.d[o] | self.d[o + 1] << 8
            w = (w & 0x000F) | (v << 4) if n & 1 else (w & 0xF000) | v
            self.d[o], self.d[o + 1] = w & 0xFF, w >> 8

    def entries(self):
        for i in range(self.nroot):
            o = self.root + i * 32
            if self.d[o] == 0:
                return
            yield i, o

    @staticmethod
    def name83(n):
        n = n.upper()
        b, _, e = n.partition('.')
        return (b[:8].ljust(8) + e[:3].ljust(3)).encode()

    def find(self, name):
        want = self.name83(name)
        for i, o in self.entries():
            if self.d[o] != 0xE5 and bytes(self.d[o:o + 11]) == want:
                return o
        return None

    def free_chain(self, c):
        while 2 <= c < 0xFF8:
            n = self.fat(c)
            self.setfat(c, 0)
            c = n

    def delete(self, name):
        o = self.find(name)
        if o is None:
            return False
        self.free_chain(struct.unpack('<H', self.d[o + 26:o + 28])[0])
        self.d[o] = 0xE5
        return True

    def put(self, data, name):
        self.delete(name)
        slot = None
        for i in range(self.nroot):
            o = self.root + i * 32
            if self.d[o] in (0, 0xE5):
                slot = o
                break
        if slot is None:
            raise SystemExit('root directory full')
        need = (len(data) + self.csize - 1) // self.csize
        free = [c for c in range(2, self.nclus) if self.fat(c) == 0][:need]
        if len(free) < need:
            raise SystemExit('disk full')
        for k, c in enumerate(free):
            self.setfat(c, free[k + 1] if k + 1 < len(free) else 0xFFF)
            o = self.data + (c - 2) * self.csize
            chunk = data[k * self.csize:(k + 1) * self.csize]
            self.d[o:o + self.csize] = chunk.ljust(self.csize, b'\0')
        e = bytearray(32)
        e[0:11] = self.name83(name)
        e[11] = 0x20
        e[22:26] = struct.pack('<HH', 0, (2026 - 1980) << 9 | 12 << 5 | 19)
        e[26:28] = struct.pack('<H', free[0] if free else 0)
        e[28:32] = struct.pack('<I', len(data))
        self.d[slot:slot + 32] = e

    def get(self, name):
        o = self.find(name)
        c = struct.unpack('<H', self.d[o + 26:o + 28])[0]
        size = struct.unpack('<I', self.d[o + 28:o + 32])[0]
        out = bytearray()
        while 2 <= c < 0xFF8:
            p = self.data + (c - 2) * self.csize
            out += self.d[p:p + self.csize]
            c = self.fat(c)
        return bytes(out[:size])

    def save(self):
        open(self.path, 'wb').write(self.d)


if __name__ == '__main__':
    f = Fat12(sys.argv[1])
    cmd = sys.argv[2]
    if cmd == 'ls':
        tot = 0
        for i, o in f.entries():
            if f.d[o] != 0xE5:
                sz = struct.unpack('<I', f.d[o + 28:o + 32])[0]
                print(f.d[o:o + 11].decode('latin1'), sz)
        print('free bytes:', sum(1 for c in range(2, f.nclus) if f.fat(c) == 0) * f.csize)
    elif cmd == 'put':
        name = sys.argv[4] if len(sys.argv) > 4 else os.path.basename(sys.argv[3])
        f.put(open(sys.argv[3], 'rb').read(), name)
        f.save()
    elif cmd == 'del':
        print('deleted' if f.delete(sys.argv[3]) else 'not found')
        f.save()
    elif cmd == 'get':
        open(sys.argv[4], 'wb').write(f.get(sys.argv[3]))
