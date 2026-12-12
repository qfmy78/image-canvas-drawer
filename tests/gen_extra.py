#!/usr/bin/env python3
"""Extra fixtures that force dynamic-Huffman blocks, long back-references,
edge-case sizes, and sub-byte palettes. Prints int32-safe pixel hashes."""
import os, zlib, struct, random

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures")
os.makedirs(OUT, exist_ok=True)
random.seed(11)

def chunk(t, d):
    c = t + d
    return struct.pack(">I", len(d)) + c + struct.pack(">I", zlib.crc32(c) & 0xFFFFFFFF)

def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)

def pack_rows(rows, depth, stride, bpp, ftypes):
    out = b""
    prev = bytes(stride)
    for y, row in enumerate(rows):
        ft = ftypes[y % len(ftypes)]
        f = bytearray()
        for x in range(stride):
            v = row[x]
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
    if depth == 8: return bytes(samples)
    if depth == 16:
        out = bytearray()
        for s in samples: out += struct.pack(">H", s)
        return bytes(out)
    out = bytearray(); acc = 0; n = 0
    for s in samples:
        acc = (acc << depth) | (s & ((1 << depth) - 1)); n += depth
        while n >= 8:
            n -= 8; out.append((acc >> n) & 0xFF)
    if n: out.append((acc << (8 - n)) & 0xFF)
    return bytes(out)

def emit(name, w, h, depth, ctype, ch, samp_rows, plte=None, trns=None, ftypes=(0,), level=9):
    stride = (w * ch * depth + 7) // 8
    bpp = max(1, (ch * depth) // 8)
    rowbytes = [pack_samples(r, depth) for r in samp_rows]
    data = pack_rows(rowbytes, depth, stride, bpp, ftypes)
    z = zlib.compress(data, level)
    ihdr = struct.pack(">IIBBBBB", w, h, depth, ctype, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
    if plte: png += chunk(b"PLTE", plte)
    if trns: png += chunk(b"tRNS", trns)
    png += chunk(b"IDAT", z) + chunk(b"IEND", b"")
    open(os.path.join(OUT, name), "wb").write(png)

# 9) smooth RGB gradient -> dynamic huffman, long back references
w, h = 200, 150
rows = []
for y in range(h):
    r = []
    for x in range(w):
        r += [x % 256, y % 256, (x + y) % 256]
    rows.append(r)
emit("grad_rgb8.png", w, h, 8, 2, 3, rows, ftypes=(2,), level=9)

# 10) large flat RGBA -> huge back references (RLE-ish)
w, h = 300, 200
rows = []
for y in range(h):
    rows.append([7, 9, 11, 255] * (w // 1))
emit("flat_rgba8.png", w, h, 8, 6, 4, rows, ftypes=(0,), level=9)

# 11) palette 4-bit
w, h = 41, 27
pal = bytes([i * 16 % 256 for i in range(16 * 3)])
rows = [[random.randrange(16) for _ in range(w)] for _ in range(h)]
emit("pal4.png", w, h, 4, 3, 1, rows, plte=pal, ftypes=(1,), level=9)

# 12) gray 2-bit
w, h = 37, 19
rows = [[random.randrange(4) for _ in range(w)] for _ in range(h)]
emit("gray2.png", w, h, 2, 0, 1, rows, ftypes=(4,), level=9)

# 13) 1x1 pixel
emit("tiny1x1.png", 1, 1, 8, 6, 4, [[10, 20, 30, 255]], ftypes=(0,), level=9)

# 14) 1xN tall
w, h = 1, 64
rows = [[random.randrange(256) for _ in range(3)] for _ in range(h)]
emit("col1x64.png", w, h, 8, 2, 3, rows, ftypes=(1, 2, 3, 4), level=9)

# 15) Nx1 wide, width not byte aligned for 1-bit
w, h = 53, 1
rows = [[random.randrange(2) for _ in range(w)]]
emit("row53x1_gray1.png", w, h, 1, 0, 1, rows, ftypes=(0,), level=9)

print("fixtures written")
