#!/usr/bin/env python3
"""Re-renders the app icon from Aang's campfire (pixel art, 2 screen pixels per art pixel at 180x180) as a crisp
1024x1024 PNG: no libraries, no smoothing. Each art pixel becomes an 11x11 block (990 px); the 17 px left over on each
side repeat the art's own edge pixels, so there is no frame. Transparent pixels (the art's empty last row) take the
colour of the pixel above. Run from ios/App: python3 tools/appicon.py <path to fire-icon-180.png>"""
import struct, sys, zlib

def read_png(path):
    d = open(path, 'rb').read(); i = 8; idat = b''
    while i < len(d):
        n, = struct.unpack('>I', d[i:i + 4]); t = d[i + 4:i + 8]; c = d[i + 8:i + 8 + n]; i += 12 + n
        if t == b'IHDR': w, h, bd, ct = struct.unpack('>IIBB', c[:10])
        elif t == b'IDAT': idat += c
    assert bd == 8 and ct == 6, 'expects 8-bit RGBA'
    raw = zlib.decompress(idat); st = w * 4; rows = []; prev = bytearray(st); o = 0
    for _ in range(h):
        f = raw[o]; line = bytearray(raw[o + 1:o + 1 + st]); o += 1 + st
        for x in range(st):
            a = line[x - 4] if x >= 4 else 0; b = prev[x]; c = prev[x - 4] if x >= 4 else 0
            if f == 1: line[x] = (line[x] + a) & 255
            elif f == 2: line[x] = (line[x] + b) & 255
            elif f == 3: line[x] = (line[x] + (a + b) // 2) & 255
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append([tuple(line[k:k + 4]) for k in range(0, st, 4)]); prev = line
    return w, h, rows

def write_png(path, rows):
    h, w = len(rows), len(rows[0])
    raw = b''.join(b'\0' + b''.join(bytes(p[:3]) for p in r) for r in rows)
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
                           + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))

src = sys.argv[1] if len(sys.argv) > 1 else sys.exit(__doc__)
w, h, px = read_png(src)
art = [[px[y * 2][x * 2] for x in range(w // 2)] for y in range(h // 2)]           # back to one value per art pixel
assert all(px[y][x] == art[y // 2][x // 2] for y in range(h) for x in range(w)), 'not a clean 2x pixel grid'
for y in range(len(art)):
    for x in range(len(art[0])):
        if art[y][x][3] == 0: art[y][x] = art[y - 1][x]                              # icons must be opaque
n = len(art); scale = 1024 // n; pad = (1024 - n * scale) // 2
def at(i): return min(n - 1, max(0, (i - pad) // scale))                             # edge pixels repeat into the pad
out = [[art[at(y)][at(x)] for x in range(1024)] for y in range(1024)]
write_png('App/Assets.xcassets/AppIcon.appiconset/AppIcon-512@2x.png', out)
print(f'icon written: {n}x{n} art at {scale}x, {pad} px edge each side')
