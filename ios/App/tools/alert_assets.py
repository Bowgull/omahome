# Makes the lock-screen alert's button icons (13x13 pixel art, one colour) and its chime. Run from ios/App.
import json, math, os, struct, wave, zlib
ICONS = {
 'act-reply': ['.............','....#........','...##........','..###........','.#########...','##########...','.##########..','..###...###..','...##....##..','....#....##..','.........##..','.........#...','.............'],
 'act-sec': ['.##.......##.','###.#####.###','##.#.....#.##','..#...#...#..','.#...##....#.','.#....#....#.','.#....#....#.','.#....#....#.','.#...###...#.','..#.......#..','...#.....#...','..#.#####.#..','.##.......##.'],
 'act-invite': ['.............','...###.......','..#####......','..#####...#..','..#####...#..','...###..#####','..........#..','..#####...#..','.#######.....','#########....','#########....','#########....','.............'],
}
def png(path, rows, k):
    n = len(rows) * k
    raw = b''.join(b'\0' + b''.join((b'\0\0\0\xff' if rows[y // k][x // k] == '#' else b'\0\0\0\0') for x in range(n)) for y in range(n))
    chunk = lambda t, d: struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
    open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', n, n, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))
for name, rows in ICONS.items():
    assert len(rows) == 13 and all(len(r) == 13 for r in rows), name
    d = f'App/Assets.xcassets/{name}.imageset'; os.makedirs(d, exist_ok=True)
    for s in (1, 2, 3): png(f'{d}/{name}@{s}x.png', rows, 2 * s)
    json.dump({'images': [{'idiom': 'universal', 'filename': f'{name}@{s}x.png', 'scale': f'{s}x'} for s in (1, 2, 3)], 'info': {'author': 'xcode', 'version': 1}, 'properties': {'template-rendering-intent': 'template'}}, open(f'{d}/Contents.json', 'w'), indent=2)
# two soft notes, like a small bell by the fire
R, notes = 44100, [(0.0, 659.26, 0.5), (0.16, 987.77, 0.42)]
out = []
for i in range(int(R * 1.5)):
    t, v = i / R, 0.0
    for at, f, g in notes:
        u = t - at
        if u >= 0: v += g * min(1, u / 0.008) * sum(a * math.exp(-u * d) * math.sin(2 * math.pi * f * m * u) for m, a, d in ((1, 0.7, 3.6), (2, 0.18, 6), (3.01, 0.07, 10)))
    v *= min(1, (1.5 - t) / 0.15)
    out.append(int(max(-1, min(1, v)) * 32000 * 0.75))
os.makedirs('App/Sounds', exist_ok=True)
with wave.open('App/Sounds/oma-chime.wav', 'wb') as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(R); w.writeframes(struct.pack(f'<{len(out)}h', *out))
