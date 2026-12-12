#!/usr/bin/env python3
"""Generate test PNGs (various color types / bit depths / filters / zlib levels)
and print the expected checksum computed the same way as test_png.lua."""
import os, zlib, struct, random, sys

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")
os.makedirs(OUT, exist_ok=True)
random.seed(7)

def chunk(t, d):
    c = t + d
    return struct.pack(">I", len(d)) + c + struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF)

def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc: return a
    if pb <= pc: return b
    return c

def filter_rows(rows, bpp, ftypes):
    out = b""
    prev = bytes(len(rows[0]))
    for i, row in enumerate(rows):
        ft = ftypes[i % len(ftypes)]
        f = bytearray()
        for x, v in enumerate(row):
            left = row[x - bpp] if x >= bpp else 0
            up = prev[x]
            ul = prev[x - bpp] if x >= bpp else 0
            if ft == 0: f.append(v)
            elif ft == 1: f.append((v - left) & 0xFF)
            elif ft == 2: f.append((v - up) & 0xFF)
            elif ft == 3: f.append((v - (left + up) // 2) & 0xFF)
            else: f.append((v - paeth(left, up, ul)) & 0xFF)
        out += bytes([ft]) + bytes(f)
        prev = row
    return out

def pack_samples(samples, depth):
    """samples: flat list of ints, pack MSB-first at `depth` bits."""
    if depth == 8:
        return bytes(samples)
    if depth == 16:
        out = bytearray()
        for s in samples: out += struct.pack(">H", s)
        return bytes(out)
    out = bytearray(); acc = 0; nbits = 0
    for s in samples:
        acc = (acc << depth) | (s & ((1 << depth) - 1)); nbits += depth
        while nbits >= 8:
            nbits -= 8
            out.append((acc >> nbits) & 0xFF)
    if nbits: out.append((acc << (8 - nbits)) & 0xFF)
    return bytes(out)

def write_png(name, w, h, depth, ctype, samples_per_row, rows_samples, plte=None, trns=None,
              ftypes=(0,), level=9):
    ihdr = struct.pack(">IIBBBBB", w, h, depth, ctype, 0, 0, 0)
    raw = b""
    prev = None
    data = b""
    for y in range(h):
        row = pack_samples(rows_samples[y], depth)
        if prev is None: prev = bytes(len(row))
        ft = ftypes[y % len(ftypes)]
        bpp = max(1, (samples_per_row * depth) // 8)
        f = bytearray()
        for x, v in enumerate(row):
            left = row[x - bpp] if x >= bpp else 0
            up = prev[x]
            ul = prev[x - bpp] if x >= bpp else 0
            if ft == 0: f.append(v)
            elif ft == 1: f.append((v - left) & 0xFF)
            elif ft == 2: f.append((v - up) & 0xFF)
            elif ft == 3: f.append((v - (left + up) // 2) & 0xFF)
            else: f.append((v - paeth(left, up, ul)) & 0xFF)
        data += bytes([ft]) + bytes(f)
        prev = row
    z = zlib.compress(data, level)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
    if plte: png += chunk(b"PLTE", plte)
    if trns: png += chunk(b"tRNS", trns)
    # split IDAT into 2 chunks to exercise multi-IDAT
    png += chunk(b"IDAT", z[: len(z)//2]) + chunk(b"IDAT", z[len(z)//2:])
    png += chunk(b"IEND", b"")
    path = os.path.join(OUT, name)
    open(path, "wb").write(png)
    pixels = expand(w, h, depth, ctype, rows_samples, plte, trns)
    return path, pixels

def expand(w, h, depth, ctype, rows, plte, trns):
    out = []
    maxv = (1 << depth) - 1
    for y in range(h):
        s = rows[y]
        for x in range(w):
            if ctype == 0:
                v = s[x]
                g = 255 if depth == 8 else (v * 257) >> 8 if depth == 16 else (v * 255) // maxv
                r = gg = b = g; a = 255
            elif ctype == 2:
                ch = 3
                if depth == 8:
                    r, gg, b = s[x*3], s[x*3+1], s[x*3+2]
                else:
                    r, gg, b = [v >> 8 for v in (s[x*3], s[x*3+1], s[x*3+2])]
                a = 255
            elif ctype == 3:
                i = s[x]
                r, gg, b = plte[i*3], plte[i*3+1], plte[i*3+2]
                a = trns[i] if trns and i < len(trns) else 255
            elif ctype == 4:
                if depth == 8:
                    g, a = s[x*2], s[x*2+1]
                else:
                    g, a = s[x*2] >> 8, s[x*2+1] >> 8
                r = gg = b = g
            else:
                if depth == 8:
                    r, gg, b, a = s[x*4], s[x*4+1], s[x*4+2], s[x*4+3]
                else:
                    r, gg, b, a = [v >> 8 for v in (s[x*4], s[x*4+1], s[x*4+2], s[x*4+3])]
            out.append((r, gg, b, a))
    return out

def checksum(pixels):
    s = 0
    for (r, g, b, a) in pixels:
        s = (s * 31 + r * 7 + g * 13 + b * 17 + a) % 1000000007
    return s

cases = []

# 1) RGB8, filter 0, dynamic huffman
w, h = 37, 23
rows = [[random.randrange(256) for _ in range(w*3)] for _ in range(h)]
cases.append(write_png("rgb8_f0.png", w, h, 8, 2, 3, rows, ftypes=(0,), level=9))

# 2) RGBA8 all filters, stored deflate blocks (level 0)
w, h = 64, 40
rows = [[random.randrange(256) for _ in range(w*4)] for _ in range(h)]
cases.append(write_png("rgba8_filters_z0.png", w, h, 8, 6, 4, rows, ftypes=(0,1,2,3,4), level=0))

# 3) palette 8 with tRNS
w, h = 50, 30
pal = bytes([random.randrange(256) for _ in range(256*3)])
trns = bytes([random.randrange(256) for _ in range(256)])
rows = [[random.randrange(256) for _ in range(w)] for _ in range(h)]
cases.append(write_png("pal8_trns.png", w, h, 8, 3, 1, rows, plte=pal, trns=trns, ftypes=(1,2), level=6))

# 4) gray 4-bit
w, h = 33, 17
rows = [[random.randrange(16) for _ in range(w)] for _ in range(h)]
cases.append(write_png("gray4.png", w, h, 4, 0, 1, rows, ftypes=(3,), level=9))

# 5) RGB16
w, h = 21, 13
rows = [[random.randrange(65536) for _ in range(w*3)] for _ in range(h)]
cases.append(write_png("rgb16.png", w, h, 16, 2, 3, rows, ftypes=(4,), level=9))

# 6) gray 1-bit
w, h = 29, 11
rows = [[random.randrange(2) for _ in range(w)] for _ in range(h)]
cases.append(write_png("gray1.png", w, h, 1, 0, 1, rows, ftypes=(0,1,2,3,4), level=9))

# 7) palette 2-bit
w, h = 25, 9
pal = bytes([random.randrange(256) for _ in range(4*3)])
rows = [[random.randrange(4) for _ in range(w)] for _ in range(h)]
cases.append(write_png("pal2.png", w, h, 2, 3, 1, rows, plte=pal, ftypes=(2,), level=9))

# 8) gray+alpha 8
w, h = 19, 7
rows = [[random.randrange(256) for _ in range(w*2)] for _ in range(h)]
cases.append(write_png("ga8.png", w, h, 8, 4, 2, rows, ftypes=(4,1), level=9))

for path, pix in cases:
    print(os.path.basename(path), len(pix), checksum(pix))
