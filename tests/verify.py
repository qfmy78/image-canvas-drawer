#!/usr/bin/env python3
"""Reference PNG decoder (independent of the Lua one) used to produce expected
pixel hashes for build/fixtures/*.png. Hash is int32-safe for fengari."""
import os, sys, zlib, struct

HASH_MOD = 1000003

def paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    return a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)

def decode(path):
    b = open(path, 'rb').read()
    pos = 8; idat = b''; ihdr = None; plte = None; trns = None
    while pos < len(b):
        ln = struct.unpack('>I', b[pos:pos+4])[0]; t = b[pos+4:pos+8]; d = b[pos+8:pos+8+ln]
        if t == b'IHDR': ihdr = struct.unpack('>IIBBBBB', d)
        elif t == b'PLTE': plte = d
        elif t == b'tRNS': trns = d
        elif t == b'IDAT': idat += d
        elif t == b'IEND': break
        pos += 12 + ln
    w, h, depth, ct, _c, _f, il = ihdr
    assert il == 0
    raw = zlib.decompress(idat)
    ch = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ct]
    bitspp = ch * depth; bpp = max(1, bitspp // 8); stride = (w * bitspp + 7) // 8
    prev = bytes(stride); p = 0; rows = []
    for _y in range(h):
        ft = raw[p]; p += 1
        cur = bytearray(raw[p:p+stride]); p += stride
        if ft == 1:
            for i in range(bpp, stride): cur[i] = (cur[i] + cur[i-bpp]) & 0xFF
        elif ft == 2:
            for i in range(stride): cur[i] = (cur[i] + prev[i]) & 0xFF
        elif ft == 3:
            for i in range(stride):
                left = cur[i-bpp] if i >= bpp else 0
                cur[i] = (cur[i] + (left + prev[i]) // 2) & 0xFF
        elif ft == 4:
            for i in range(stride):
                left = cur[i-bpp] if i >= bpp else 0
                ul = prev[i-bpp] if i >= bpp else 0
                cur[i] = (cur[i] + paeth(left, prev[i], ul)) & 0xFF
        rows.append(bytes(cur)); prev = cur
    def sample(cur, idx):
        if depth == 8: return cur[idx]
        if depth == 16: return cur[idx*2] * 256 + cur[idx*2+1]
        bitpos = idx * depth; bp = bitpos // 8; sh = 8 - depth - (bitpos % 8)
        return (cur[bp] >> sh) & ((1 << depth) - 1)
    maxv = (1 << depth) - 1
    out = []
    for y in range(h):
        cur = rows[y]
        for x in range(w):
            if ct == 0:
                v = sample(cur, x)
                g = (v >> 8) if depth == 16 else ((v * 255) // maxv if depth < 8 else v)
                r = gg = bb = g; a = 255
            elif ct == 2:
                if depth == 8:
                    r, gg, bb = sample(cur, x*3), sample(cur, x*3+1), sample(cur, x*3+2)
                else:
                    r, gg, bb = [sample(cur, x*3+k) >> 8 for k in range(3)]
                a = 255
            elif ct == 3:
                i = sample(cur, x)
                r, gg, bb = plte[i*3], plte[i*3+1], plte[i*3+2]
                a = trns[i] if trns and i < len(trns) else 255
            elif ct == 4:
                if depth == 8: g, a = sample(cur, x*2), sample(cur, x*2+1)
                else: g, a = sample(cur, x*2) >> 8, sample(cur, x*2+1) >> 8
                r = gg = bb = g
            else:
                if depth == 8:
                    r, gg, bb, a = (sample(cur, x*4), sample(cur, x*4+1),
                                    sample(cur, x*4+2), sample(cur, x*4+3))
                else:
                    r, gg, bb, a = [sample(cur, x*4+k) >> 8 for k in range(4)]
            out.append((r, gg, bb, a))
    return w, h, out

def main():
    d = os.path.join(os.path.dirname(__file__), 'fixtures')
    for name in sorted(os.listdir(d)):
        if not name.endswith('.png'): continue
        w, h, pix = decode(os.path.join(d, name))
        s = 0
        for (r, g, b, a) in pix:
            s = (s * 7 + r + 3*g + 5*b + 7*a) % HASH_MOD
        print(name, w, h, len(pix), s)

if __name__ == '__main__':
    main()
