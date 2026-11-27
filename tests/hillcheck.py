"""Valley map self-check: python tests/hillcheck.py src/server/HillMap.luau src/shared/HillLayout.luau [luau.exe]

Parses the map data out of the Luau sources (routes, side roads, driveways, flats, spots,
garages) and resolves the ground the way HillMap.BuildTerrain shapes it: the natural ground
(a copy of HillLayout.Natural), then every flat pad, then every road's cut (carve) and fill
(support). Checks: road grades and corners, every road surface at least ROAD_LIFT above the
ground under it (no terrain over a road), cuts no deeper than CarveHeight, the tunnel's rock
roof, no road in the river, garage pads flat and 8 apart, spots clear and on level ground,
the cable car clear of the ground, hairpin tiles meeting their roads, a triangle estimate;
pads at the ground's height (no drop off any garage, building or Scrapyard pad), driveways on the
ground, and the stepped banks of pads cut into higher ground clear of other pads and spots.
The Python copy of the ground maths is checked against the real HillLayout.luau when a
standalone luau interpreter is given (third argument, $LUAU or `luau` on PATH).
"""
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile

HILLMAP, LAYOUT = sys.argv[1], sys.argv[2]
LUAU = sys.argv[3] if len(sys.argv) > 3 else (os.environ.get('LUAU') or shutil.which('luau'))
src = open(HILLMAP, encoding='utf-8').read()
lay = open(LAYOUT, encoding='utf-8').read()
cfg = open(os.path.join(os.path.dirname(LAYOUT), 'Config.luau'), encoding='utf-8').read()
bad = 0


def fail(*args):
    global bad
    bad += 1
    print('FAIL', *args)


NUM = r'(-?[\d.]+)'


def lnum(name):
    return float(re.search(r'HillLayout\.%s = %s' % (name, NUM), lay).group(1))


def ltable(name):
    m = re.search(r'HillLayout\.%s = \{([^}]*)\}' % name, lay)
    return {k: float(v) for k, v in re.findall(r'(\w+) = ' + NUM, m.group(1))}


def block(text, start, end):
    i = text.index(start)
    return text[i:text.index(end, i)]


def vec(name):
    m = re.search(r'local %s = Vector3\.new\(%s, %s, %s\)' % (name, NUM, NUM, NUM), src)
    return tuple(float(v) for v in m.groups())


def hnum(name):
    return float(re.search(r'local %s = %s' % (name, NUM), src).group(1))


hill_cfg = block(cfg, 'Config.Hill = {', '\n}')


def cnum(name):
    return float(re.search(r'\b%s = %s' % (name, NUM), hill_cfg).group(1))


CELL, ROAD_WIDTH, LIFT = lnum('CELL'), lnum('ROAD_WIDTH'), lnum('ROAD_LIFT')
EXTENT, EDGE = lnum('EXTENT'), lnum('TERRAIN_EDGE')
FLOOR_BASE, RAMP_RISE = lnum('FLOOR_BASE'), lnum('RAMP_RISE')
RAMPS = [float(v) for v in re.search(r'FLOOR_RAMPS = \{([^}]*)\}', lay).group(1).split(',')]
FOOT, FOOT_RUN, FOOT_RISE = lnum('FOOT'), lnum('FOOT_RUN'), lnum('FOOT_RISE')
CREST_X, BACK_X, BACK_DROP = lnum('CREST_X'), lnum('BACK_X'), lnum('BACK_DROP')
END_GRADE, END_RISE = lnum('END_GRADE'), lnum('END_RISE')
RIVER_DEPTH, RIVER_WATER = lnum('RIVER_DEPTH'), lnum('RIVER_WATER')
SPUR, RIVER, POND = ltable('SPUR'), ltable('RIVER'), ltable('POND')
FOOTPRINT, GARAGE_GAP = ltable('GARAGE_FOOTPRINT'), lnum('GARAGE_GAP')
SCRAPYARD = ltable('SCRAPYARD')
crest_block = block(lay, 'HillLayout.CRESTS = {', '\n}')
CRESTS = {}
for side in ('East', 'West'):
    part = re.search(side + r' = \{(.*?)\n\t\}', crest_block, re.S).group(1)
    CRESTS[side] = [(float(z), float(h)) for z, h in re.findall(r'\{ %s, %s \}' % (NUM, NUM), part)]
spots_block = block(lay, 'HillLayout.GARAGE_SPOTS = {', '\n}')
GARAGES = [{k: float(v) for k, v in re.findall(r'(\w+) = ' + NUM, e)} for e in re.findall(r'\{ (X = [^}]*)\}', spots_block)]
SUPPORT_GAP, CARVE, PAD_CARVE = cnum('SupportGap'), cnum('CarveHeight'), cnum('PadCarve')
TUNNEL_H = max(cnum('TunnelHeight'), float(re.search(r'TunnelBore = \{[^}]*Height = ' + NUM, hill_cfg).group(1)))
BATTER_STEP = float(re.search(r'PadBatter = \{ Step = ' + NUM, hill_cfg).group(1))
BATTER_GRADE = float(re.search(r'PadBatter = \{[^}]*Grade = ' + NUM, hill_cfg).group(1))
GRAVEL_WIDTH = cnum('GravelWidth')
EASE_DIP, DRIVE_W, DRIVE_LIFT, PAD_MARGIN = hnum('EASE_DIP'), hnum('DRIVEWAY_WIDTH'), hnum('DRIVEWAY_LIFT'), hnum('PAD_MARGIN')
BUILDING_PAD = tuple(float(v) for v in re.search(r'BUILDING_PAD = Vector2\.new\(%s, %s\)' % (NUM, NUM), src).groups())


# --- the natural ground (a copy of HillLayout's functions) --------------------------------
def floor_at(z):
    return FLOOR_BASE + sum(RAMP_RISE * min(1, max(0, (z - c + CELL / 2) / CELL)) for c in RAMPS)


def crest_at(side, z):
    pts = CRESTS[side]
    if z <= pts[0][0]:
        return pts[0][1]
    for (za, ha), (zb, hb) in zip(pts, pts[1:]):
        if z <= zb:
            return ha + (hb - ha) * (z - za) / (zb - za)
    return pts[-1][1]


def in_river(x, z):
    return any(r['X0'] <= x < r['X1'] and r['Z0'] <= z < r['Z1'] for r in (RIVER, POND))


def range_at(ax, f, c):
    top = FOOT + FOOT_RUN
    if ax <= FOOT:
        return f
    if ax <= top:
        return f + FOOT_RISE * (ax - FOOT) / FOOT_RUN
    if ax <= CREST_X:
        return f + FOOT_RISE + (c - f - FOOT_RISE) * (ax - top) / (CREST_X - top)
    if ax <= BACK_X:
        return c - BACK_DROP * (ax - CREST_X) / (BACK_X - CREST_X)
    return c - BACK_DROP


def natural(x, z):
    f = floor_at(z)
    if in_river(x, z):
        return f - RIVER_DEPTH
    g = range_at(abs(x), f, crest_at('East' if x > 0 else 'West', z))
    over = abs(z) - EXTENT
    if over > 0:
        g = max(g, f + min(END_RISE, over * END_GRADE))
    if SPUR['TIP_X'] <= x < SPUR['X1']:
        def top(fl):
            return fl + (SPUR['TOP'] - fl) * (x - SPUR['TIP_X']) / (SPUR['X0'] - SPUR['TIP_X']) if x < SPUR['X0'] else SPUR['TOP']
        if SPUR['Z0'] <= z < SPUR['Z1']:
            g = max(g, top(f))
        elif x < SPUR['NOTCH_X0'] or x >= SPUR['NOTCH_X1']:
            face = SPUR['Z0'] if z < SPUR['Z0'] else SPUR['Z1']
            g = max(g, top(floor_at(face)) - abs(z - face) * SPUR['SLOPE'])
    return g


def garage_box(g):
    x0, x1 = g['X'] - g['Side'] * FOOTPRINT['Front'], g['X'] + g['Side'] * FOOTPRINT['Back']
    z0, z1 = g['Z'] - g['Side'] * FOOTPRINT['Bay'], g['Z'] + g['Side'] * FOOTPRINT['Far']
    return (min(x0, x1), max(x0, x1), min(z0, z1), max(z0, z1)), g['Z'] - g['Side'] * FOOTPRINT['Drive']


# --- flats (same order as HillMap: FLATS, garages, Scrapyard, buildings) -------------------
flats = []
for e in re.findall(r'\{ (X0 = [^}]*)\}', block(src, 'local FLATS', '\n}')):
    d = {k: float(v) for k, v in re.findall(r'(\w+) = ' + NUM, e)}
    flats.append({'box': (d['X0'], d['X1'], d['Z0'], d['Z1']), 'top': d['Top'], 'name': 'flat'})
for i, g in enumerate(GARAGES):
    (x0, x1, z0, z1), _ = garage_box(g)
    flats.append({'box': (x0 - PAD_MARGIN, x1 + PAD_MARGIN, z0 - PAD_MARGIN, z1 + PAD_MARGIN), 'top': g['Y'], 'name': 'garage%d' % (i + 1)})
back = SCRAPYARD['X'] - SCRAPYARD['Facing'] * 52
scrap_box = (min(SCRAPYARD['X'], back) - 4, max(SCRAPYARD['X'], back) + 4, SCRAPYARD['Z'] - 64, SCRAPYARD['Z'] + 64)
flats.append({'box': scrap_box, 'top': SCRAPYARD['Y'], 'name': 'scrapyard'})


def frange(a, b, step=4):
    out, v = [], a
    while v <= b:
        out.append(v)
        v += step
    return out


def inside(box, x, z, r=0.0):
    return box[0] - r <= x < box[1] + r and box[2] - r <= z < box[3] + r


def flat_at(x, z):
    for f in flats:
        if inside(f['box'], x, z):
            return f['top']
    return natural(x, z)


BUILDINGS = []
for x, z, sign, axis, name in re.findall(r'\{ %s, %s, (-?)Vector3\.(x|z)Axis, "(\w+)" \}' % (NUM, NUM), block(src, 'local BUILDINGS', '\n}')):
    x, z = float(x), float(z)
    fx, fz = ((-1 if sign else 1), 0) if axis == 'x' else (0, (-1 if sign else 1))
    cx, cz = x - fx * 8, z - fz * 8
    hx = abs(fz) * BUILDING_PAD[0] / 2 + abs(fx) * BUILDING_PAD[1] / 2
    hz = abs(fx) * BUILDING_PAD[0] / 2 + abs(fz) * BUILDING_PAD[1] / 2
    top = flat_at(x, z)
    BUILDINGS.append((name, (cx - hx, cx + hx, cz - hz, cz + hz)))
    flats.append({'box': (cx - hx, cx + hx, cz - hz, cz + hz), 'top': top, 'name': name})

# --- roads -------------------------------------------------------------------------------
PNT = r'P\(%s, %s, %s(?:, "(\w+)")?\)' % (NUM, NUM, NUM)


def points(text):
    return [(float(x), float(y), float(z), k or None) for x, y, z, k in re.findall(PNT, text)]


routes_block = block(src, 'local ROUTES = {', '-- Roads that are no truck route')
ROUTES = [points(body) for body in re.findall(r'\{ --[^\n]*\n(.*?)\n\t\}', routes_block, re.S)]
polys = [('Route%d' % (i + 1), r, ROAD_WIDTH, LIFT) for i, r in enumerate(ROUTES)]
extra = block(src, 'local EXTRA_ROADS = {', '-- Where one road ends')
for m in re.finditer(r'Name = "(\w+)", Points = \{([^{}]*)\}', extra):
    polys.append((m.group(1), points(m.group(2)), ROAD_WIDTH, LIFT))
want = extra.count('Name = "')
if len(ROUTES) != 4 or len(polys) != 4 + want:
    sys.exit('FAIL: parsed %d routes + %d extra roads, the source has 4 + %d' % (len(ROUTES), len(polys) - len(ROUTES), want))
DEPOT, TRUCK_END = vec('DEPOT'), vec('TRUCK_END')
for name, pts, _, _ in polys[:4]:
    if pts[0][:3] != DEPOT or pts[-1][:3] != TRUCK_END:
        fail('ROUTE ENDS', name, pts[0][:3], pts[-1][:3])
# Driveways (as HillMap builds them).
for i, g in enumerate(GARAGES):
    _, dz = garage_box(g)
    apron = g['X'] - g['Side'] * FOOTPRINT['Front']
    cands = [x for x in (32, 224, -352) if (apron - x) * g['Side'] > 0]
    road = min(cands, key=lambda x: abs(apron - x))
    # level under the road to its edge, then up or down to the Apron
    edge = road + g['Side'] * ROAD_WIDTH / 2
    polys.append(('Driveway%d' % (i + 1), [(road, floor_at(dz), dz, None), (edge, floor_at(dz), dz, None), (apron, g['Y'], dz, None)], DRIVE_W, DRIVE_LIFT))


def needs_ground(a, b):
    steps = max(1, math.ceil(math.hypot(b[0] - a[0], b[2] - a[2]) / 16))
    for i in range(steps + 1):
        t = i / steps
        x, y, z = (a[k] + (b[k] - a[k]) * t for k in range(3))
        if abs(flat_at(x, z) - y) > 0.5:
            return True
    return False


def key(p):
    return tuple(round(v) for v in p[:3])


segs, seg_by_key, road_pads, pad_by_key, hairpin_corners = [], {}, [], {}, []


def add_pad(at, din, dout, lift):
    k = key(at)
    if k not in pad_by_key:
        pad_by_key[k] = {'at': at[:3], 'in': din, 'out': dout, 'lift': lift, 'ops': abs(flat_at(at[0], at[2]) - at[1]) > 0.5, 'hairpin': False}
        road_pads.append(pad_by_key[k])


def unit(dx, dz):
    m = math.hypot(dx, dz)
    return (dx / m, dz / m)


for name, pts, width, lift in polys:
    mine = []
    for a, b in zip(pts, pts[1:]):
        k = tuple(sorted([key(a), key(b)]))
        if k not in seg_by_key:
            bed = lift - SUPPORT_GAP - (EASE_DIP if abs(b[1] - a[1]) > 0.01 else 0)
            seg_by_key[k] = {'a': a[:3], 'b': b[:3], 'kind': a[3], 'w': width, 'lift': lift, 'bed': bed, 'ops': needs_ground(a, b), 'name': name}
            segs.append(seg_by_key[k])
        mine.append(seg_by_key[k])
        run = math.hypot(b[0] - a[0], b[2] - a[2])
        if run > 0 and abs(b[1] - a[1]) / run > 0.27:
            fail('STEEP', name, a[:3], b[:3], round(math.degrees(math.atan(abs(b[1] - a[1]) / run)), 1))
    corners = []
    for i in range(1, len(pts) - 1):
        u = unit(pts[i][0] - pts[i - 1][0], pts[i][2] - pts[i - 1][2])
        v = unit(pts[i + 1][0] - pts[i][0], pts[i + 1][2] - pts[i][2])
        if u[0] * v[0] + u[1] * v[1] < 0.99:
            if pts[i - 1][1] != pts[i][1] or pts[i + 1][1] != pts[i][1]:
                fail('SLOPED CORNER', name, pts[i][:3])
            if pts[i][0] % 64 != 32 or pts[i][2] % 64 != 32:
                fail('CORNER OFF THE CELL CENTRES', name, pts[i][:3])
            add_pad(pts[i], u, v, lift)
            corners.append((pts[i], math.copysign(1, u[1] * v[0] - u[0] * v[1])))
    for (c, tc), (d, td) in zip(corners, corners[1:]):
        if tc == td and math.hypot(d[0] - c[0], d[2] - c[2]) <= 2 * CELL:
            pad_by_key[key(c)]['hairpin'] = pad_by_key[key(d)]['hairpin'] = True
            if name.startswith('Route'):
                hairpin_corners += [c, d]
JUNCTIONS = [tuple(float(v) for v in m) for m in re.findall(r'Vector3\.new\(%s, %s, %s\)' % (NUM, NUM, NUM), block(src, 'local JUNCTIONS', '\n'))]
for j in JUNCTIONS:
    add_pad(j, None, None, LIFT)
    if not any(on_seg for on_seg in [s for s in segs if abs(s['a'][0] - j[0]) + abs(s['a'][2] - j[2]) < 0.5 or abs(s['b'][0] - j[0]) + abs(s['b'][2] - j[2]) < 0.5]):
        fail('JUNCTION NOT ON A ROAD END', j)


def band_width(s):
    return CELL if s['ops'] and s['w'] == ROAD_WIDTH and s['kind'] != 'Tunnel' else s['w']


def seg_frame(s, x, z):
    ax, az, bx, bz = s['a'][0], s['a'][2], s['b'][0], s['b'][2]
    dx, dz = bx - ax, bz - az
    t = ((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz)
    across = math.hypot(x - ax - dx * t, z - az - dz * t)
    return t, across, s['a'][1] + (s['b'][1] - s['a'][1]) * t


def ground(x, z):
    """The resolved terrain top: flats, then every road's carve, then every road's support."""
    carve, support = math.inf, -math.inf

    def cover(line, bed, across, half_road, ops, band, bridge):
        nonlocal carve, support
        if across > band / 2:
            return
        if across <= half_road:
            carve = min(carve, line + bed)
        elif ops:
            carve = min(carve, line)
        if not bridge:
            support = max(support, line + bed)
    for s in segs:
        if s['kind'] == 'Tunnel':
            continue
        if abs(x - (s['a'][0] + s['b'][0]) / 2) > abs(s['a'][0] - s['b'][0]) / 2 + 40 or abs(z - (s['a'][2] + s['b'][2]) / 2) > abs(s['a'][2] - s['b'][2]) / 2 + 40:
            continue
        t, across, line = seg_frame(s, x, z)
        if 0 <= t <= 1:
            cover(line, s['bed'], across, s['w'] / 2, s['ops'], band_width(s), s['kind'] == 'Bridge')
    for p in road_pads:
        across = max(abs(x - p['at'][0]), abs(z - p['at'][2]))
        if across <= CELL / 2:
            cover(p['at'][1], p['lift'] - SUPPORT_GAP, across, ROAD_WIDTH / 2, p['ops'], CELL if p['ops'] else ROAD_WIDTH, False)
    return max(min(flat_at(x, z), carve), support)


# --- 1. roads against the ground -----------------------------------------------------------
checked = {}
stats = {}
road_points = bridge_points = tunnel_points = 0
for s in segs:
    a, b = s['a'], s['b']
    length = math.hypot(b[0] - a[0], b[2] - a[2])
    dx, dz = (b[0] - a[0]) / length, (b[2] - a[2]) / length
    st = stats.setdefault(s['name'], {'cut': 0.0, 'fill': 0.0})
    n = max(1, math.ceil(length / 4))
    for i in range(n + 1):
        t = i / n
        cx, cz, line = a[0] + (b[0] - a[0]) * t, a[2] + (b[2] - a[2]) * t, a[1] + (b[1] - a[1]) * t
        surface = line + s['lift']
        nat = natural(cx, cz)
        if abs(cx) > EXTENT or abs(cz) > EXTENT:
            fail('ROAD OUTSIDE THE MAP', s['name'], (round(cx), round(cz)))
        if s['kind'] == 'Tunnel':
            if 0.1 < t < 0.9 and nat < surface + TUNNEL_H + 4:
                fail('TUNNEL ROOF', s['name'], (round(cx), round(cz)), round(nat - surface, 1))
            tunnel_points += 1
            continue
        if s['kind'] != 'Bridge':
            if in_river(cx, cz):
                fail('ROAD IN THE RIVER', s['name'], (round(cx), round(cz)))
            # half a stud in from the ends (a cliff face can stand right at a segment's end)
            tin = min(max(t, 0.5 / length), 1 - 0.5 / length)
            ix, iz, iline = a[0] + (b[0] - a[0]) * tin, a[2] + (b[2] - a[2]) * tin, a[1] + (b[1] - a[1]) * tin
            here = flat_at(ix, iz)
            st['cut'] = max(st['cut'], here - iline)
            st['fill'] = max(st['fill'], iline - here)
            if here - iline > CARVE - 2:
                fail('CUT DEEPER THAN CarveHeight (terrain left over the road)', s['name'], (round(ix), round(iz)), round(here - iline, 1))
        else:
            bridge_points += 1
        for k in range(-3, 4):
            off = k / 3 * (s['w'] / 2 - 0.5)
            x, z = cx - dz * off, cz + dx * off
            top = ground(x, z)
            road_points += 1
            if top > surface - LIFT + 0.01:
                fail('TERRAIN OVER ROAD', s['name'], (round(x, 1), round(z, 1)), 'ground', round(top, 2), 'surface', round(surface, 2))
                break
for p in road_pads:
    for i in range(-3, 4):
        for k in range(-3, 4):
            x, z = p['at'][0] + i * 4.5, p['at'][2] + k * 4.5
            road_points += 1
            if ground(x, z) > p['at'][1] + p['lift'] - LIFT + 0.01:
                fail('TERRAIN OVER ROAD PAD', p['at'], (x, z), round(ground(x, z), 2))
checked['road surface points'] = road_points
checked['bridge points'] = bridge_points
checked['tunnel points (rock roof)'] = tunnel_points
checked['road segments'] = len(segs)
checked['road pads'] = len(road_pads)
print('roads: max cut / fill into the natural ground (studs)')
for name, st in stats.items():
    if not name.startswith('Driveway'):
        print('  %-12s cut %5.1f  fill %5.1f' % (name, st['cut'], st['fill']))

# --- 2. garages ----------------------------------------------------------------------------
boxes = [garage_box(g)[0] for g in GARAGES]
garage_points = 0
for i, (g, bx) in enumerate(zip(GARAGES, boxes)):
    if not (-EXTENT < bx[0] and bx[1] < EXTENT and -EXTENT < bx[2] and bx[3] < EXTENT):
        fail('GARAGE OUTSIDE THE MAP', i + 1)
    for j in range(i + 1, len(boxes)):
        o = boxes[j]
        dx, dz = max(o[0] - bx[1], bx[0] - o[1], 0), max(o[2] - bx[3], bx[2] - o[3], 0)
        if math.hypot(dx, dz) < GARAGE_GAP:
            fail('GARAGES CLOSER THAN %d' % GARAGE_GAP, i + 1, j + 1, round(math.hypot(dx, dz), 1))
    x = bx[0] + 0.5
    while x < bx[1]:
        z = bx[2] + 0.5
        while z < bx[3]:
            garage_points += 1
            if abs(ground(x, z) - g['Y']) > 0.01:
                fail('GARAGE PAD NOT FLAT', i + 1, (round(x), round(z)), round(ground(x, z), 2), 'want', g['Y'])
                z = x = math.inf
            z += 4
        x += 4
    for r in (RIVER, POND):
        if inside((r['X0'], r['X1'], r['Z0'], r['Z1']), (bx[0] + bx[1]) / 2, (bx[2] + bx[3]) / 2, max(bx[1] - bx[0], bx[3] - bx[2]) / 2):
            fail('GARAGE IN THE RIVER', i + 1)
drives = [(name, pts) for name, pts, _, _ in polys if name.startswith('Driveway')]
for name, pts in drives:
    if pts[0][1] != pts[1][1]:
        fail('DRIVEWAY NOT LEVEL UNDER ITS ROAD', name)
    a, b = pts[1], pts[2]
    run = math.hypot(b[0] - a[0], b[2] - a[2])
    if abs(b[1] - a[1]) / run > 0.2:
        fail('DRIVEWAY STEEP', name, round(abs(b[1] - a[1]) / run, 2))
checked['garages'] = len(GARAGES)
checked['garage pad points'] = garage_points
checked['driveways'] = len(drives)
print('garages', ', '.join('%d:(%g,%g,%s)' % (i + 1, g['X'], g['Z'], '+X' if g['Side'] < 0 else '-X') for i, g in enumerate(GARAGES)))
# Flats with different tops must not overlap (the first one listed would win in HillMap).
for i, a in enumerate(flats):
    for b in flats[i + 1:]:
        A, B = a['box'], b['box']
        if A[0] < B[1] and B[0] < A[1] and A[2] < B[3] and B[2] < A[3] and a['top'] != b['top']:
            fail('FLATS OVERLAP AT DIFFERENT HEIGHTS', a['name'], b['name'])
checked['flats'] = len(flats)
# Garage, Scrapyard and building pads at the ground's height: never above the natural ground just
# outside (a drop cars launch off). Where it is higher, HillMap steps the bank back (PadBatter):
# the same steps here, and nothing else may stand in the ground they clear.
n_fixed = len(re.findall(r'\{ (X0 = [^}]*)\}', block(src, 'local FLATS', '\n}')))
batter_zones = []
pad_points = 0
for f in flats[n_fixed:]:
    x0, x1, z0, z1 = f['box']
    def ring(e):
        a0, a1, b0, b1 = x0 - e - 2, x1 + e + 2, z0 - e - 2, z1 + e + 2
        pts = [(a, b) for a in frange(a0, a1) for b in (b0, b1)] + [(a, b) for b in frange(b0, b1) for a in (a0, a1)]
        return pts
    for x, z in ring(0):
        pad_points += 1
        if natural(x, z) < f['top'] - 1:
            fail('PAD ABOVE THE GROUND (a drop off its edge)', f['name'], (x, z), round(f['top'] - natural(x, z), 1))
            break
    steps = 0
    while steps < 40 and any(natural(x, z) > f['top'] + steps * BATTER_STEP + 0.5 for x, z in ring(steps * BATTER_STEP / BATTER_GRADE)):
        steps += 1
    if steps:
        e = steps * BATTER_STEP / BATTER_GRADE
        batter_zones.append((f, (x0 - e, x1 + e, z0 - e, z1 + e), steps))
checked['pad edge points'] = pad_points
for f, zone, steps in batter_zones:
    print('  %s cut into higher ground: bank %d steps (%g studs out)' % (f['name'], steps, steps * BATTER_STEP / BATTER_GRADE))
    for g in flats:
        B = g['box']
        if g is not f and zone[0] < B[1] and B[0] < zone[1] and zone[2] < B[3] and B[2] < zone[3] and g['top'] > f['top'] + BATTER_STEP / 2:
            fail('PAD BANK CUTS INTO', g['name'], 'from', f['name'])
for name, pts in [(n, p) for n, p, _, _ in polys if n.startswith('Driveway')]:
    a, b = pts[1], pts[2]
    for i in range(9):
        t = i / 8
        x, y, z = (a[k] + (b[k] - a[k]) * t for k in range(3))
        if abs(y - flat_at(x, z)) > 2:
            fail('DRIVEWAY OFF THE GROUND (no barriers on driveways)', name, (round(x), round(z)), round(y - flat_at(x, z), 1))
            break
# Where a road comes onto a raised ledge or lookout at its height, no ditch between them.
ditch_points = 0
for f in flats:
    x0, x1, z0, z1 = f['box']
    if f['name'] != 'flat' or f['top'] - floor_at((z0 + z1) / 2) <= 16:
        continue
    # (point 2 outside the edge, outward direction); HillMap's ledge railing stands wherever its
    # probe 20 past the edge is lower, so only an edge facing a road at its height is open.
    ring = [((x, z0 - 2), (0, -1)) for x in range(int(x0), int(x1), 2)] + [((x, z1 + 2), (0, 1)) for x in range(int(x0), int(x1), 2)]
    ring += [((x0 - 2, z), (-1, 0)) for z in range(int(z0), int(z1), 2)] + [((x1 + 2, z), (1, 0)) for z in range(int(z0), int(z1), 2)]
    def under_a_road(x, z):
        for s in segs:
            t, across, _ = seg_frame(s, x, z)
            if 0 <= t <= 1 and across <= s['w'] / 2:
                return True
        return any(max(abs(x - p['at'][0]), abs(z - p['at'][2])) <= ROAD_WIDTH / 2 for p in road_pads)
    for (x, z), (ox, oz) in ring:
        if not under_a_road(x + ox * 18, z + oz * 18):
            continue  # a railing stands on this edge
        ditch_points += 1
        if under_a_road(x, z):
            continue  # the road itself runs onto the ledge here
        for s in segs:
            t, across, line = seg_frame(s, x, z)
            if 0 <= t <= 1 and across <= band_width(s) / 2 and abs(line - f['top']) < 1:
                if ground(x, z) < f['top'] - 1:
                    fail('DITCH BETWEEN ROAD AND LEDGE', (x, z), round(ground(x, z), 1), 'ledge', f['top'])
                break
checked['ledge entrance points'] = ditch_points

# --- 3. spots ------------------------------------------------------------------------------
sp = block(src, 'local SPOTS = {', 'local BUILDINGS')
LOW_DOCK, HIGH_DOCK = vec('LOW_DOCK'), vec('HIGH_DOCK')
GL, GH = vec('GRAVEL_LOW'), vec('GRAVEL_HIGH')
KICK = vec('KICKER_AT')
TILES = [((float(x), float(y), float(z)), -1 if s else 1) for x, y, z, s in re.findall(r'At = Vector3\.new\(%s, %s, %s\), Heading = (-?)Vector3\.zAxis' % (NUM, NUM, NUM), src)]
if not TILES:
    fail('no HAIRPIN_TILES parsed')


def tile_box(t):
    (x, _, z), h = t  # heading +-Z; the high leg one cell to its right
    xs = (x - 32, x + 96) if h < 0 else (x - 96, x + 32)
    zs = (z - 96, z + 32) if h < 0 else (z - 32, z + 96)
    return (xs[0], xs[1], zs[0], zs[1])


obstacles = [('garage%d' % (i + 1), b) for i, b in enumerate(boxes)] + [('scrapyard', scrap_box)]
obstacles += [(n, b) for n, b in BUILDINGS]
obstacles += [('hairpin tile', tile_box(t)) for t in TILES]
obstacles += [('river', (RIVER['X0'], RIVER['X1'], RIVER['Z0'], RIVER['Z1'])), ('pond', (POND['X0'], POND['X1'], POND['Z0'], POND['Z1']))]
obstacles += [('spur', (SPUR['TIP_X'], SPUR['X1'], SPUR['Z0'], SPUR['Z1']))]
for name, (x, _, z) in (('low dock', LOW_DOCK), ('high dock', HIGH_DOCK)):
    obstacles.append((name, (x - 40, x + 40, z - 14, z + 14)))
for name, v in (('windmill', vec('WINDMILL')), ('mast', vec('MAST'))):
    obstacles.append((name, (v[0] - 16, v[0] + 16, v[2] - 16, v[2] + 16)))
obstacles.append(('depot gate', (DEPOT[0] - 18, DEPOT[0] + 18, DEPOT[2] - 4, DEPOT[2] + 64)))
obstacles.append(('kicker', (KICK[0] - 12, KICK[0] + 12, KICK[2] - 10, KICK[2] + 10)))
obstacles.append(('gravel', (GL[0], GH[0], GL[2] - GRAVEL_WIDTH / 2 - 2, GL[2] + GRAVEL_WIDTH / 2 + 2)))
for x, z in re.findall(r'\{ %s, %s \}' % (NUM, NUM), block(src, 'local TREES', '\n}') + block(src, 'local QUARRY_ROCKS', '\n')):
    obstacles.append(('tree/rock', (float(x) - 6, float(x) + 6, float(z) - 6, float(z) + 6)))
for x, _, z in re.findall(r'Vector3\.new\(%s, %s, %s\), Vector3' % (NUM, NUM, NUM), block(src, 'local ROUTE_SIGNS', '\n}')):
    obstacles.append(('route sign', (float(x) - 3, float(x) + 3, float(z) - 3, float(z) + 3)))
flat_boxes = [f for f in flats if f['name'] == 'flat']
heights = {}
spot_count = {}
all_spots = []
for kind, r in [('CrateSpot', 1.5), ('HeapSpot', 6), ('WreckSpot', 10), ('DropZone', 22)]:
    part = sp[sp.index(kind + ' = {'):]
    part = part[:part.index('\n\t},')] if kind != 'DropZone' else part[:part.index('\n')]
    spots = [(float(x), float(z)) for x, z in re.findall(r'\{ %s, %s \}' % (NUM, NUM), part)]
    for s in spots:
        x, z = s
        for other_kind, o, other_r in all_spots:
            if math.hypot(o[0] - x, o[1] - z) < r + other_r:
                fail('SPOTS OVERLAP', kind, s, other_kind, o)
        all_spots.append((kind, s, r))
        for seg in segs:
            t, _, _ = seg_frame(seg, x, z)
            t = min(1, max(0, t))
            px, pz = seg['a'][0] + (seg['b'][0] - seg['a'][0]) * t, seg['a'][2] + (seg['b'][2] - seg['a'][2]) * t
            if math.hypot(x - px, z - pz) < band_width(seg) / 2 + r:
                fail('SPOT NEAR ROAD', kind, s, seg['name'], seg['a'], seg['b'])
                break
        for p in road_pads:
            if max(abs(x - p['at'][0]), abs(z - p['at'][2])) < (CELL if p['ops'] else ROAD_WIDTH) / 2 + r:
                fail('SPOT ON ROAD PAD', kind, s, p['at'])
        for name, box in obstacles:
            if inside(box, x, z, r):
                fail('SPOT IN', name, kind, s)
        for f, zone, _ in batter_zones:
            if inside(zone, x, z, r) and not inside(f['box'], x, z) and natural(x, z) > f['top'] + BATTER_STEP / 2:
                fail('SPOT IN A PAD BANK', kind, s, f['name'])
        on_flat = [f for f in flat_boxes if inside(f['box'], x, z, -r)]
        spur_run = (SPUR['TOP'] - min(floor_at(SPUR['Z0']), floor_at(SPUR['Z1']))) / SPUR['SLOPE']
        if not on_flat and not (abs(x) <= FOOT - r and not inside((SPUR['TIP_X'], SPUR['X1'], SPUR['Z0'] - spur_run, SPUR['Z1'] + spur_run), x, z, r)):
            fail('SPOT ON A SLOPE (not on a flat or the valley floor)', kind, s)
        if not (-EXTENT + r < x < EXTENT - r and -EXTENT + r < z < EXTENT - r):
            fail('SPOT OUTSIDE THE MAP', kind, s)
        y = flat_at(x, z)
        above = y - floor_at(z)
        h = 'Valley' if above < 24 else 'Middle' if above < 200 else 'Summit'
        heights.setdefault(kind, {}).setdefault(h, 0)
        heights[kind][h] += 1
    spot_count[kind] = len(spots)
    print(kind, len(spots), heights.get(kind))
# The junk balloon flies a random heading BalloonSpan long, BalloonHeight above a drop zone:
# every heading must clear the ground (rope and basket hang about 8 below its Root).
loot_cfg = block(cfg, 'Config.LootHill = {', '\n}')
B_HEIGHT = float(re.search(r'BalloonHeight = ' + NUM, loot_cfg).group(1))
B_SPAN = float(re.search(r'BalloonSpan = ' + NUM, loot_cfg).group(1))
balloon_points = 0
for _, (x, z), r in [s for s in all_spots if s[0] == 'DropZone']:
    y = flat_at(x, z) + B_HEIGHT - 8
    for deg in range(0, 360, 10):
        hx, hz = math.cos(math.radians(deg)), math.sin(math.radians(deg))
        for d in range(-int(B_SPAN // 2), int(B_SPAN // 2) + 1, 10):
            balloon_points += 1
            if flat_at(x + hx * d, z + hz * d) > y:
                fail('BALLOON PATH HITS THE GROUND', (x, z), 'heading', deg)
                break
        else:
            continue
        break
checked['balloon path points'] = balloon_points
for kind, need in {'CrateSpot': 30, 'HeapSpot': 15, 'WreckSpot': 10, 'DropZone': 6}.items():
    if spot_count[kind] < need:
        fail('TOO FEW', kind, spot_count[kind], 'want', need)
checked.update({k + 's': v for k, v in spot_count.items()})

# --- 4. cable car, hairpin tiles, winches ---------------------------------------------------
cable_points = 0
lx, ly, lz = LOW_DOCK
hx, hy, hz = HIGH_DOCK
span = math.hypot(hx - lx, hz - lz)
for i in range(int(span // 4) + 1):
    t = i * 4 / span
    x, y, z = lx + (hx - lx) * t, ly + (hy - ly) * t, lz + (hz - lz) * t
    if min(t, 1 - t) * span < 48:
        continue
    cable_points += 1
    if y - ground(x, z) < 6:
        fail('CABLE CAR TOO LOW', (round(x), round(z)), round(y - ground(x, z), 1))
checked['cable points'] = cable_points


def on_road(x, y, z):
    for s in segs:
        t, across, line = seg_frame(s, x, z)
        if -1e-6 <= t <= 1 + 1e-6 and across < 0.5 and abs(line - y) < 0.05:
            return True
    return False


for (x, y, z), h in TILES:
    entry = (x, y, z - h * CELL / 2)  # Root * (0, 0, 32): the low leg's entry edge
    exit_ = (x - h * CELL, y + 8, z - h * CELL / 2)  # Root * (64, 8, 32): the high leg's way out
    if not on_road(*entry):
        fail('HAIRPIN TILE ENTRY OFF ITS ROAD', (x, y, z), entry)
    if not on_road(*exit_):
        fail('HAIRPIN TILE EXIT OFF ITS ROAD', (x, y, z), exit_)
checked['hairpin tiles'] = len(TILES)
winches = re.findall(r'\{ (Vector3\.new.*?) \},?\n', block(src, 'local WINCHES', '\n}') + '\n')
for w in winches:
    pts = [tuple(float(v) for v in m) for m in re.findall(r'Vector3\.new\(%s, %s, %s\)' % (NUM, NUM, NUM), w)]
    for p in pts:
        if not on_road(*p):
            fail('WINCH POINT OFF THE ROAD', p)
checked['winches'] = len(winches)

# --- 5. routes, tiles, triangles ----------------------------------------------------------
for name, pts, _, _ in polys[:4]:
    length = sum(math.dist(a[:3], b[:3]) for a, b in zip(pts, pts[1:]))
    drop = pts[0][1] - pts[-1][1]
    print('%s: %d studs, about %d s at 40 studs/s, drops %g' % (name, length, length / 40, drop))
cell_use = {}
for s in segs:
    cells = set()
    ax, az, bx, bz = s['a'][0], s['a'][2], s['b'][0], s['b'][2]
    n = max(1, math.ceil(math.hypot(bx - ax, bz - az) / 2))
    for i in range(n):
        t = (i + 0.5) / n
        cells.add((math.floor((ax + (bx - ax) * t) / CELL), math.floor((az + (bz - az) * t) / CELL)))
    for c in cells:
        cell_use[c] = cell_use.get(c, 0) + 1
for p in road_pads:
    c = (math.floor(p['at'][0] / CELL), math.floor(p['at'][2] / CELL))
    cell_use[c] = cell_use.get(c, 0) + 1
claimed = set()
for (x, _, z), h in TILES:
    b = tile_box(((x, 0, z), h))
    for cx in (b[0] + 32, b[0] + 96):
        for cz in (b[2] + 32, b[2] + 96):
            claimed.add((math.floor(cx / CELL), math.floor(cz / CELL)))
TRIS = {'RoadStraight': 1904, 'RoadSlopeGentle': 1856, 'RoadSlopeSteep': 1824, 'RoadTunnel': 2284, 'RoadCurve90': 2464,
        'RoadHairpin': 2104, 'RoadBridge': 2304}
tiles = {}
rises = {}
for s in segs:
    if s['w'] != ROAD_WIDTH or s['kind'] not in (None, 'Tunnel'):
        continue
    a, b = s['a'], s['b']
    along = 0 if a[0] != b[0] else 2
    lo, hi = sorted((a[along], b[along]))
    for m in range(math.ceil(lo / CELL), math.floor(hi / CELL)):
        c0, c1 = m * CELL, (m + 1) * CELL
        t0, t1 = (c0 - a[along]) / (b[along] - a[along]), (c1 - a[along]) / (b[along] - a[along])
        mid = [a[k] + (b[k] - a[k]) * (t0 + t1) / 2 for k in range(3)]
        cell = (math.floor(mid[0] / CELL), math.floor(mid[2] / CELL))
        rise = round(abs((b[1] - a[1]) * (t1 - t0)), 2)
        rises['rise %g' % rise] = rises.get('rise %g' % rise, 0) + 1
        if cell in claimed or cell_use.get(cell) != 1:
            continue
        p0 = [a[k] + (b[k] - a[k]) * t0 for k in range(3)]
        p1 = [a[k] + (b[k] - a[k]) * t1 for k in range(3)]
        name = None
        if s['kind'] == 'Tunnel':
            name = 'RoadTunnel' if rise == 0 else 'RoadSlopeSteep' if rise == 16 else None
        elif rise == 8:
            name = 'RoadSlopeGentle'
        elif rise == 16:
            name = 'RoadSlopeSteep'
        elif rise == 0 and needs_ground(p0, p1):
            name = 'RoadStraight'
        elif rise != 0:
            fail('WHOLE SLOPED CELL WITH NO TILE (rise 8 or 16 only)', s['name'], p0, p1)
        if name:
            tiles[name] = tiles.get(name, 0) + 1
for p in road_pads:
    c = (math.floor(p['at'][0] / CELL), math.floor(p['at'][2] / CELL))
    if p['in'] and p['out'] and p['ops'] and not p['hairpin'] and abs(p['in'][0] * p['out'][0] + p['in'][1] * p['out'][1]) < 0.01 and cell_use.get(c) == 3 and c not in claimed:
        tiles['RoadCurve90'] = tiles.get('RoadCurve90', 0) + 1
tiles['RoadHairpin'] = len(TILES)
tiles['RoadBridge'] = sum(1 for s in segs if s['kind'] == 'Bridge')
print('whole road cells by rise:', dict(sorted(rises.items())))
print('tiles:', dict(sorted(tiles.items())))
tri = sum(TRIS[k] * v for k, v in tiles.items())
BUILD_TRIS = {'Shop1': 2360, 'Shop2': 2432, 'Shop3': 2608, 'Shop4': 2928, 'House1': 2556, 'House2': 2504, 'House3': 2418}
props = sum(BUILD_TRIS.get(n, 2500) for n, _ in BUILDINGS) + 3796 + 2296 + 5244 + 3980 + 4144 + 4152 + 4 * 550
towers = int(span // 120)
props += towers * 1984
print('triangles: road tiles ~%dk, props ~%dk (buildings, windmill, mast, depot, Scrapyard, cable stations, %d towers, signs), total ~%dk (budget ~175k)' % (tri // 1000, props // 1000, towers, (tri + props) // 1000))
if tri + props > 190000:
    fail('OVER THE TRIANGLE BUDGET', tri + props)

# --- 6. the Python ground maths against the real HillLayout.luau ----------------------------
samples = [(x, z) for x in range(-1000, 1001, 37) for z in range(-1000, 1001, 41)]
if LUAU and os.path.exists(LUAU) or (LUAU and shutil.which(LUAU)):
    tmp = tempfile.mkdtemp()
    try:
        shutil.copy(LAYOUT, os.path.join(tmp, 'HillLayout.luau'))
        with open(os.path.join(tmp, 'probe.luau'), 'w') as f:
            f.write('local L = require("./HillLayout")\n')
            f.write('for _, p in { %s } do print(string.format("%%.4f", L.Natural(p[1], p[2]))) end\n' % ', '.join('{ %d, %d }' % s for s in samples))
            f.write('for _, s in L.GARAGE_SPOTS do local x0, x1, z0, z1, d = L.GarageBox(s) print(string.format("%.2f %.2f %.2f %.2f %.2f", x0, x1, z0, z1, d)) end\n')
        out = subprocess.run([LUAU, 'probe.luau'], cwd=tmp, capture_output=True, text=True, timeout=60)
        lines = out.stdout.split()
        if out.returncode != 0 or len(lines) < len(samples):
            fail('luau cross-check did not run:', out.stderr.strip()[:300])
        else:
            worst = max(abs(float(v) - natural(x, z)) for v, (x, z) in zip(lines, samples))
            if worst > 1e-3:
                fail('Python ground maths differs from HillLayout.luau by', worst)
            got = [tuple(float(v) for v in lines[len(samples) + 5 * i:len(samples) + 5 * i + 5]) for i in range(len(GARAGES))]
            for i, g in enumerate(GARAGES):
                (bx, dz) = garage_box(g)
                if max(abs(a - b) for a, b in zip(got[i], (*bx, dz))) > 0.01:
                    fail('GarageBox differs from HillLayout.luau', i + 1)
            checked['ground samples against HillLayout.luau'] = len(samples)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
else:
    print('(no luau interpreter given: the Python copy of HillLayout.Natural is not cross-checked)')

print('checked:', ', '.join('%s %d' % (k, v) for k, v in checked.items()))
empty = [k for k, v in checked.items() if v == 0]
if empty:
    fail('nothing checked for', empty)
print('problems', bad)
sys.exit(1 if bad else 0)
