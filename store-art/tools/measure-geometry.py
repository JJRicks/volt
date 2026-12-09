#!/usr/bin/env python3
"""Re-measure the charging pictures' placement numbers on the drawings and on the photos, side by side.

    python3 -I store-art/tools/measure-geometry.py        (from the repository root; needs numpy and dwebp)

The folded stills (ChargeFolded): each picture's size and its tyre row, the last row with alpha at least 128. That rule
gives 13 of the photos' 15 table rows; the ST3 Pro's and the N65i's photos have a soft floor edge, and their table rows
are the alpha box's bottom. A drawing whose row differs from its photo's gets its own row in
ios/VoltKit/Sources/VoltKit/Charging/ScooterArt.swift (ChargeFolded.DRAWING_TYRE_Y).

The charging pictures (ChargeWireModels): the alpha box, the tyres' last opaque rows, the cable's measured centre at six
points of the table's centre line, the cells' edges, and whether the UT5 Ultra X's alpha equals the UT5 MAX's.
"""
import os, subprocess, sys, tempfile
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..'))
PHOTOS = os.path.join(ROOT, 'res', 'drawable-nodpi')
DRAWINGS = os.path.join(ROOT, 'store-art', 'res', 'drawable-nodpi')
# ChargeFolded's table: key -> tyreY (Android's, measured on the photos).
FOLDED = {'st3pro': 474, 'n65i': 351, 'gt3max': 480, 'gt5max': 537, 'xt5ultra': 524, 'g5pro': 505, 'gt3': 481,
          'gt3pro': 481, 'gt5pro': 491, 'k100max': 551, 'n65iii': 522, 'v25series': 336, 'v40series': 348,
          'xt5max': 475, 'xt5pro': 522}
# ChargeWireModels.UT5_MAX's cable centre line and cells' box.
WIRE = [[412.0, 436.7, 565.67, 425.13, 719.33, 365.97, 873.0, 343.77],
        [873.0, 343.77, 1061.33, 316.55, 1249.67, 344.84, 1438.0, 373.12]]


def read_webp(path):
    fd, tmp = tempfile.mkstemp(suffix='.pam'); os.close(fd)
    try:
        subprocess.run(['dwebp', '-quiet', path, '-pam', '-o', tmp], check=True)
        d = open(tmp, 'rb').read()
    finally:
        os.remove(tmp)
    end = d.index(b'ENDHDR\n') + 7
    h = dict(l.split() for l in d[:end].decode().split('\n') if len(l.split()) == 2)
    return np.frombuffer(d[end:], np.uint8).reshape(int(h['HEIGHT']), int(h['WIDTH']), int(h['DEPTH'])).astype(float)


def tyre_row(a):
    return int(np.nonzero((a[:, :, 3] >= 128).any(1))[0][-1])


def last_rows(a, x0, x1):
    return int(np.nonzero((a[:, x0:x1, 3] >= 128).sum(1) >= 2)[0][-1])


def bez(s, t):
    x0, y0, x1, y1, x2, y2, x3, y3 = s; u = 1 - t
    return (u**3 * x0 + 3 * u * u * t * x1 + 3 * u * t * t * x2 + t**3 * x3,
            u**3 * y0 + 3 * u * u * t * y1 + 3 * u * t * t * y2 + t**3 * y3)


def charge(name, a):
    al = a[:, :, 3]; lum = a[:, :, 0] * .299 + a[:, :, 1] * .587 + a[:, :, 2] * .114
    h, w = al.shape
    ys = np.nonzero((al > 0).any(1))[0]; xs = np.nonzero((al > 0).any(0))[0]
    print(f'  {name}: {w}x{h}, alpha box x {xs[0]}-{xs[-1]} y {ys[0]}-{ys[-1]}, tyres touch rows '
          f'{last_rows(a, 0, int(w * .35))} (front) {last_rows(a, int(w * .65), w)} (rear)')
    pts = []
    for seg in WIRE:
        for t in (.2, .5, .8):
            x, y = bez(seg, t); xi = int(round(x)); y0 = int(y) - 10
            col = lum[y0:y0 + 21, xi] * al[y0:y0 + 21, xi] / 255
            c = y0 + np.nonzero(col >= .75 * col.max())[0].mean()
            pts.append(f'x {xi}: {c - y:+.1f}')
    print('    cable centre against the table:', ', '.join(pts))
    col = lum[420:570, 600]; row = lum[500, 400:800]
    print(f'    cells: top edge row {420 + int(np.argmax(np.diff(col))) + 1}, bottom {420 + int(np.argmin(np.diff(col))) + 1}; '
          f'left edge col {400 + int(np.argmax(np.diff(row))) + 1}, right {400 + int(np.argmin(np.diff(row))) + 1} '
          f'(table: 434, 442, 776, 551)')


def main():
    print('Folded stills (ChargeFolded): size, table row, photo row, drawing row')
    for key, table in FOLDED.items():
        n = key + '_folded.webp'
        p, d = read_webp(os.path.join(PHOTOS, n)), read_webp(os.path.join(DRAWINGS, n))
        same = p.shape == d.shape
        pr, dr = tyre_row(p), tyre_row(d)
        note = '' if dr == table else '  <- the drawing differs'
        print(f'  {key:10} {p.shape[1]}x{p.shape[0]} {"same size" if same else "SIZE DIFFERS"}  table {table}  photo {pr}  '
              f'drawing {dr}{note}')
    print('Charging pictures (ChargeWireModels.UT5_MAX)')
    for setname, folder in (('photo', PHOTOS), ('drawing', DRAWINGS)):
        charge(setname, read_webp(os.path.join(folder, 'ut5max_charge.webp')))
        same = (read_webp(os.path.join(folder, 'ut5max_charge.webp'))[:, :, 3]
                == read_webp(os.path.join(folder, 'ut5ultrax_charge.webp'))[:, :, 3]).all()
        print(f'    UT5 Ultra X alpha equals the UT5 MAX\'s: {bool(same)}')


if __name__ == '__main__':
    sys.exit(main())
