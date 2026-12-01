#!/usr/bin/env python3
"""Writes the lock-card's pixel icons as PNGs (no libraries): rows of letters -> colours, scaled by whole pixels.
Run from ios/App: python3 tools/pixpng.py"""
import zlib, struct, json, os
def png(path, rows, pal, s):
    h, w = len(rows), len(rows[0])
    raw = b''
    for r in rows:
        line = b''.join((bytes(pal[c]) if c in pal else b'\0\0\0\0') * s for c in r)
        raw += (b'\0' + line) * s
    def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    data = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w*s, h*s, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')
    open(path, 'wb').write(data)
def hexc(h): h = h.lstrip('#'); return [int(h[i:i+2], 16) for i in (0, 2, 4)] + [255]
MIC = ["........oooooooo........",".......oHLLLLLLgo.......","......oHLLLLLLLLgo......","......oLdLdLdLdLgo......","......oHLLLLLLLLgo......","..ooo.oLdLdLdLdLgo.ooo..","..oCo.oHLLLLLLLLgo.oCo..","..oCo.oLdLdLdLdggo.oCo..","..oCoobBbbbbbbbbbcooCo..","..oCo.oPRRRRRRRRro.oCo..","..oCo.oPRRRRRRRrro.oCo..","..oCo.oPRRRBBRRrro.oCo..","..oCo.oPRRRccRRrro.oCo..","..oCo.oPRRRRRRRrro.oCo..","..oCo.orRRRRRRrrro.oCo..","..oCo.oooooooooooo.oCo..","..oCCCCCCCCCCCCCCCCcco..","...ooooooooCCoooooooo...","..........oCco..........","..........oCco..........","......ooooCCccoooo......",".....oCCCCCCCCCCcco.....",".....oooooooooooooo....."]
MICC = {k: hexc(v) for k, v in {'o':'#241509','H':'#ffffff','L':'#dedad2','g':'#9a948a','d':'#4a443e','B':'#fbf7ef','b':'#cfc8bc','c':'#8a8478','P':'#e8705c','R':'#b3342a','r':'#741d17','C':'#d6d1c8'}.items()}
RL = ["....ooooo.o.","..oo.....ooo",".o......oooo",".o..........","o...........","o...........","o...........","o..........o",".o........o.",".o........o.","..oo....oo..","....oooo...."]
RLC = {'o': hexc('#5a4028')}
for name, rows, pal in (('mic', MIC, MICC), ('reload', RL, RLC)):
    d = f'OmaHomeActivity/Assets.xcassets/{name}.imageset'; os.makedirs(d, exist_ok=True)
    for s in (1, 2, 3): png(f'{d}/{name}@{s}x.png', rows, pal, s * (2 if name == 'mic' else 3))
    json.dump({"images": [{"idiom": "universal", "filename": f"{name}@{s}x.png", "scale": f"{s}x"} for s in (1, 2, 3)],
               "info": {"author": "xcode", "version": 1}, "properties": {"preserves-vector-representation": False}}, open(f'{d}/Contents.json', 'w'), indent=1)
json.dump({"info": {"author": "xcode", "version": 1}}, open('OmaHomeActivity/Assets.xcassets/Contents.json', 'w'), indent=1)
print('icons written')
