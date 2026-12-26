#!/usr/bin/env python3
"""Generator ikon pikselowych Iskra OS (.ipx, 24x27).

python3 gen.py <katalog iskra> <podglad.png>

Ikony sa rysowane wektorowo z nadprobkowaniem 4x4, potem kolory sa
sprowadzane do 16 kolorow systemowych + 48 kolorow palety ikon (indeksy
206-253, dobierane k-means do wszystkich ikon naraz).
"""
import math, os, re, struct, sys, zlib

W, H = 24, 27
SS = 4
SW, SH = W * SS, H * SS
FIRST, COUNT = 206, 48

SYS = [0xF0F0F0, 0xF2B233, 0xE57FD8, 0x99B2F2, 0xDEDE6C, 0x7FCC19, 0xF2B2CC, 0x4C4C4C,
       0x999999, 0x4C99B2, 0xB266E5, 0x3366CC, 0x7F664C, 0x57A64E, 0xCC4C4C, 0x111111]


def rgb(v):
    if isinstance(v, tuple):
        return v
    return ((v >> 16) & 255, (v >> 8) & 255, v & 255)


def mix(a, b, t):
    a, b = rgb(a), rgb(b)
    t = max(0.0, min(1.0, t))
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


def lighten(c, t):
    return mix(c, (255, 255, 255), t)


def darken(c, t):
    return mix(c, (0, 0, 0), t)


def vgrad(c0, c1, y0, y1):
    return lambda x, y: mix(c0, c1, (y - y0) / (y1 - y0))


# ---------------------------------------------------------------- font CC
ISKRA = sys.argv[1]
_src = open(os.path.join(ISKRA, "lib", "font.lua"), encoding="latin-1").read()
_data = "".join(re.findall(r'"([^"]*)"', _src.split("return", 1)[1]))
_ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


def glyph(ch):
    c = ord(ch)
    return [_ALPHA.index(_data[c * 9 + r]) for r in range(9)]


def text_width(s):
    return 6 * len(s) - 1


# ---------------------------------------------------------------- ksztalty (SDF: <= 0 = wewnatrz)
def circle(cx, cy, r):
    return lambda x, y: math.hypot(x - cx, y - cy) - r


def ellipse(cx, cy, rx, ry):
    return lambda x, y: (math.hypot((x - cx) / rx, (y - cy) / ry) - 1) * min(rx, ry)


def rrect(x0, y0, x1, y1, r=0.0):
    cx, cy, hw, hh = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2, (y1 - y0) / 2

    def f(x, y):
        qx, qy = abs(x - cx) - (hw - r), abs(y - cy) - (hh - r)
        return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - r
    return f


def squircle(cx, cy, a, b, n=5.0):
    def f(x, y):
        v = (abs(x - cx) / a) ** n + (abs(y - cy) / b) ** n
        return (v ** (1 / n) - 1) * min(a, b)
    return f


def capsule(ax, ay, bx, by, r):
    def f(x, y):
        dx, dy = bx - ax, by - ay
        L = dx * dx + dy * dy
        t = 0 if L == 0 else max(0, min(1, ((x - ax) * dx + (y - ay) * dy) / L))
        return math.hypot(x - ax - dx * t, y - ay - dy * t) - r
    return f


def polyline(pts, r):
    segs = [capsule(*pts[i], *pts[i + 1], r) for i in range(len(pts) - 1)]
    return lambda x, y: min(s(x, y) for s in segs)


def polygon(pts):
    def f(x, y):
        inside = False
        j = len(pts) - 1
        for i in range(len(pts)):
            xi, yi = pts[i]
            xj, yj = pts[j]
            if (yi > y) != (yj > y) and x < (xj - xi) * (y - yi) / (yj - yi) + xi:
                inside = not inside
            j = i
        return -1 if inside else 1
    return f


def union(*fs):
    return lambda x, y: min(f(x, y) for f in fs)


def inter(*fs):
    return lambda x, y: max(f(x, y) for f in fs)


def minus(a, b):
    return lambda x, y: max(a(x, y), -b(x, y))


def shift(f, dx, dy):
    return lambda x, y: f(x - dx, y - dy)


def ring(cx, cy, r1, r2):
    return minus(circle(cx, cy, r2), circle(cx, cy, r1))


# ---------------------------------------------------------------- plotno
class Icon:
    def __init__(self, name):
        self.name = name
        self.c = [None] * (SW * SH)
        self.a = [0.0] * (SW * SH)
        self.sh = [False] * (SW * SH)
        self.hard = {}

    def fill(self, sdf, col, op=1.0, clip=None, box=(0, 0, W, H), shadow=False):
        x0, y0, x1, y1 = box
        for sy in range(max(0, int(y0 * SS)), min(SH, int(math.ceil(y1 * SS)))):
            y = (sy + 0.5) / SS
            base = sy * SW
            for sx in range(max(0, int(x0 * SS)), min(SW, int(math.ceil(x1 * SS)))):
                x = (sx + 0.5) / SS
                if sdf(x, y) > 0 or (clip is not None and clip(x, y) > 0):
                    continue
                i = base + sx
                if shadow:
                    self.sh[i] = True
                    continue
                c = col(x, y) if callable(col) else rgb(col)
                old = self.c[i]
                if old is None:
                    self.c[i], self.a[i] = c, op
                elif op >= 1:
                    self.c[i], self.a[i] = c, 1.0
                else:
                    self.c[i] = mix(old, c, op)
                    self.a[i] = op + self.a[i] * (1 - op)
        return self

    def shadow(self, sdf):
        return self.fill(sdf, None, shadow=True)

    def px(self, x, y, col):
        if 0 <= x < W and 0 <= y < H:
            self.hard[(x, y)] = rgb(col) if col is not None else None

    def text(self, x, y, s, col, shadow=None):
        for k, ch in enumerate(s):
            rows = glyph(ch)
            for r, v in enumerate(rows):
                for cc in range(6):
                    if v >> (5 - cc) & 1:
                        if shadow is not None:
                            self.px(x + k * 6 + cc + 1, y + r + 1, shadow)
            for r, v in enumerate(rows):
                for cc in range(6):
                    if v >> (5 - cc) & 1:
                        self.px(x + k * 6 + cc, y + r, col)

    def resolve(self):
        n = SS * SS
        out = []
        for py in range(H):
            row = []
            for pxx in range(W):
                sr = sg = sb = sa = 0.0
                shc = 0
                for dy in range(SS):
                    base = (py * SS + dy) * SW + pxx * SS
                    for dx in range(SS):
                        i = base + dx
                        a = self.a[i]
                        if a > 0:
                            c = self.c[i]
                            sr += c[0] * a
                            sg += c[1] * a
                            sb += c[2] * a
                            sa += a
                        if self.sh[i]:
                            shc += 1
                if sa / n >= 0.5:
                    row.append((sr / sa, sg / sa, sb / sa))
                elif shc / n >= 0.45:
                    row.append("S")
                else:
                    row.append(None)
            out.append(row)
        for (x, y), c in self.hard.items():
            out[y][x] = c
        return out


# ---------------------------------------------------------------- elementy wspolne
TILE = squircle(12, 12, 11, 11, 5)


def tile(ic, top, bottom, rim=None):
    """Kafelek aplikacji 22x22 z cieniem pod spodem, ciemniejsza krawedzia i blikiem."""
    ic.shadow(squircle(12, 13.3, 11, 11, 5))
    rim = rim or darken(bottom, 0.35)
    ic.fill(TILE, rim)
    face = squircle(12, 11.55, 11, 10.55, 5)
    ic.fill(face, vgrad(top, bottom, 1, 22))
    # blik na gornej krawedzi
    ic.fill(face, lighten(top, 0.45), op=0.85, clip=lambda x, y: -shift(face, 0, 1.0)(x, y))
    return face


def page(ic, fold=5.5, x0=4, x1=20, y0=1, y1=24, paper=(0xFF, 0xFF, 0xFF), paper2=(0xE4, 0xE4, 0xE4)):
    """Kartka dokumentu z zagietym rogiem."""
    outline = polygon([(x0, y0), (x1 - fold, y0), (x1, y0 + fold), (x1, y1), (x0, y1)])
    ic.shadow(shift(outline, 0.9, 1.2))
    ic.fill(outline, 0x8A8A8A)
    inner = polygon([(x0 + 1, y0 + 1), (x1 - fold - 0.4, y0 + 1), (x1 - 1, y0 + fold + 0.4), (x1 - 1, y1 - 1), (x0 + 1, y1 - 1)])
    ic.fill(inner, vgrad(paper, paper2, y0, y1))
    corner = polygon([(x1 - fold, y0), (x1 - fold, y0 + fold), (x1, y0 + fold)])
    ic.fill(corner, 0xC8C8C8)
    ic.fill(polygon([(x1 - fold + 1, y0 + 1.5), (x1 - fold + 1, y0 + fold - 1), (x1 - 1.5, y0 + fold - 1)]), 0xF4F4F4)
    return inner


def text_lines(ic, x0, x1, ys, col, lens=None):
    for k, y in enumerate(ys):
        L = lens[k % len(lens)] if lens else 1.0
        ic.fill(rrect(x0, y, x0 + (x1 - x0) * L, y + 1), col)


def badge(ic, label, top, bottom, y=13.5):
    w = text_width(label)
    bx0 = 12 - (w + 4) / 2
    bx1 = bx0 + w + 4
    ic.shadow(rrect(bx0 + 0.6, y + 1.2, bx1 + 0.6, y + 10.2, 2))
    ic.fill(rrect(bx0, y, bx1, y + 10, 2), darken(bottom, 0.3))
    ic.fill(rrect(bx0, y, bx1, y + 9.2, 2), vgrad(top, bottom, y, y + 9))
    ic.text(int(round(bx0 + 2)), int(y) + 1, label, 0xFFFFFF)


# ---------------------------------------------------------------- ikony aplikacji
ICONS = {}


def icon(name):
    def deco(fn):
        ICONS[name] = fn
        return fn
    return deco


@icon("apps/terminal")
def _terminal(ic):
    face = tile(ic, 0x3C3C3C, 0x141414, 0x050505)
    bar = inter(face, lambda x, y: y - 5.2)
    ic.fill(bar, vgrad(0x5A5A5A, 0x3E3E3E, 1, 5))
    ic.fill(inter(face, lambda x, y: abs(y - 5.6) - 0.4), 0x0A0A0A)
    for k, c in enumerate((0xFF5F57, 0xFEBC2E, 0x28C840)):
        ic.fill(circle(5.0 + k * 3.2, 3.2, 1.15), c)
    ic.text(4, 8, ">_", 0x7FCC19)
    ic.fill(rrect(4, 18, 13, 19), 0x3E6B2A)
    ic.fill(rrect(4, 20.5, 9, 21.5), 0x2E4F22)


@icon("apps/files")
def _files(ic):
    tile(ic, 0x6CC4F7, 0x1F63C8, 0x123E86)
    back = union(rrect(4, 6, 11, 10, 1.2), rrect(4, 8, 20, 19, 1.4))
    ic.fill(shift(back, 0.5, 1.0), 0x174A9A, op=0.55)
    ic.fill(back, vgrad(0xE79A1E, 0xC9790F, 6, 19))
    ic.fill(rrect(4, 9, 20, 10, 0.3), 0xFFF2C4)
    front = polygon([(3.2, 11), (20.8, 11), (20.2, 19.4), (3.8, 19.4)])
    ic.fill(front, vgrad(0xFFE07A, 0xF5B32E, 11, 19.5))
    ic.fill(inter(front, lambda x, y: y - 11.9), 0xFFF0B0)


@icon("apps/code")
def _code(ic):
    tile(ic, 0x3F86F0, 0x173E9A, 0x0E2766)
    w = 0.95
    ic.fill(shift(polyline([(9, 7.5), (4.8, 12), (9, 16.5)], w), 0.5, 0.8), 0x0E2766, op=0.6)
    ic.fill(shift(polyline([(15, 7.5), (19.2, 12), (15, 16.5)], w), 0.5, 0.8), 0x0E2766, op=0.6)
    ic.fill(polyline([(9, 7.5), (4.8, 12), (9, 16.5)], w), 0xFFFFFF)
    ic.fill(polyline([(15, 7.5), (19.2, 12), (15, 16.5)], w), 0xFFFFFF)
    ic.fill(capsule(13.6, 6.5, 10.4, 17.5, 0.85), 0x6CE0F0)


@icon("apps/editor")
def _editor(ic):
    face = tile(ic, 0xFFFFFF, 0xDADADA, 0x9A9A9A)
    ic.fill(inter(face, lambda x, y: y - 4.5), vgrad(0xF5D76E, 0xE5B83A, 1, 4.5))
    for k, y in enumerate((7, 10, 13, 16, 19)):
        ic.fill(rrect(4, y, 4 + (14, 15, 9, 13, 7)[k], y + 1), 0xA8A8A8)
    # olowek
    ic.fill(shift(capsule(19.5, 5.5, 10.5, 16.5, 1.9), 0.6, 0.9), 0x7A7A7A, op=0.5)
    body = capsule(19.5, 5.5, 11.5, 15.3, 1.9)
    ic.fill(body, lambda x, y: (0xF7, 0xC9, 0x3A) if (x - y) < 13.2 else (0xD9, 0x9A, 0x16))
    ic.fill(capsule(19.8, 5.1, 18.6, 6.6, 1.95), 0xF29090)
    ic.fill(capsule(18.2, 6.9, 17.6, 7.6, 2.0), 0xB8B8B8)
    tip = polygon([(10.4, 13.2), (13.4, 16.2), (9.2, 18.0)])
    ic.fill(tip, 0xEBCB9A)
    ic.fill(polygon([(9.9, 16.0), (11.0, 17.1), (9.2, 18.0)]), 0x2A2A2A)


@icon("apps/settings")
def _settings(ic):
    tile(ic, 0xE6E6E6, 0x9C9C9C, 0x666666)
    cx, cy = 12, 11.8
    teeth = []
    for k in range(8):
        a = k * math.pi / 4 + math.pi / 8

        def tooth(x, y, a=a):
            dx, dy = x - cx, y - cy
            u = dx * math.cos(a) + dy * math.sin(a)
            v = -dx * math.sin(a) + dy * math.cos(a)
            return max(abs(v) - 1.55, u - 8.6, -u)
        teeth.append(tooth)
    gear = minus(union(circle(cx, cy, 6.6), *teeth), circle(cx, cy, 2.4))
    ic.fill(shift(gear, 0.5, 1.0), 0x555555, op=0.6)
    ic.fill(gear, vgrad(0x8C8C8C, 0x3E3E3E, 3, 21))
    ic.fill(ring(cx, cy, 3.9, 5.0), vgrad(0xC8C8C8, 0x6A6A6A, 6, 18))
    ic.fill(ring(cx, cy, 2.4, 3.0), 0x2A2A2A)


@icon("apps/taskmgr")
def _taskmgr(ic):
    face = tile(ic, 0x2C2C2C, 0x101010, 0x000000)
    for y in (6.5, 10.5, 14.5):
        ic.fill(inter(face, lambda x, yy, y=y: abs(yy - y) - 0.5), 0x262626)
    heights = (5, 8, 4, 10, 7, 12)
    for k, h in enumerate(heights):
        x0 = 3.5 + k * 2.9
        col = (0x46A04A, 0x57C54E, 0x46A04A, 0xF2B233, 0x57C54E, 0xE0443E)[k]
        ic.fill(rrect(x0, 20.5 - h, x0 + 2.0, 20.5), vgrad(lighten(col, 0.25), col, 20.5 - h, 20.5))
    ic.fill(polyline([(3, 9), (7, 6), (10, 8.5), (14, 3.8), (17, 7), (21, 4.5)], 0.6), 0x7FCC19)


@icon("apps/zrzuty")
def _zrzuty(ic):
    tile(ic, 0xF4F4F4, 0xC6C6C6, 0x8A8A8A)
    body = union(rrect(2.8, 7.5, 21.2, 19.5, 2.2), rrect(8, 5, 16, 9, 1.2))
    ic.fill(shift(body, 0.5, 1.0), 0x6A6A6A, op=0.6)
    ic.fill(body, vgrad(0x5A5A5A, 0x262626, 5, 19.5))
    ic.fill(rrect(3.6, 9.3, 20.4, 10.0), 0x6E6E6E)
    ic.fill(circle(12, 13.6, 5.0), 0x111111)
    ic.fill(circle(12, 13.6, 4.2), vgrad(0xB4B4B4, 0x5A5A5A, 9.5, 18))
    ic.fill(circle(12, 13.6, 3.1), vgrad(0x4A7FE0, 0x0F2A66, 10.5, 17))
    ic.fill(circle(12, 13.6, 1.5), 0x0A1430)
    ic.fill(circle(10.7, 12.3, 0.9), 0xE6F0FF)
    ic.fill(circle(18.6, 8.2, 1.15), 0xFF4A4A)


@icon("apps/about")
def _about(ic):
    tile(ic, 0x2B4FA8, 0x0C1A45, 0x060D24)
    cx, cy = 12, 11.6

    def star(cx, cy, R, r, rot=0.0):
        pts = []
        for k in range(8):
            a = k * math.pi / 4 + rot
            rad = R if k % 2 == 0 else r
            pts.append((cx + rad * math.sin(a), cy - rad * math.cos(a)))
        return polygon(pts)
    ic.fill(circle(cx, cy, 6.0), 0xF2B233, op=0.18)
    ic.fill(circle(cx, cy, 4.0), 0xF2B233, op=0.25)
    ic.fill(star(cx, cy, 9.0, 1.6), lambda x, y: mix(0xFFFFFF, 0xF5A623, math.hypot(x - cx, y - cy) / 8))
    ic.fill(star(cx, cy, 4.4, 1.2, math.pi / 4), lambda x, y: mix(0xFFFFFF, 0xF5C04A, math.hypot(x - cx, y - cy) / 4))
    ic.fill(star(18.5, 5.0, 2.6, 0.6), 0xFFF2C0)
    ic.fill(star(5.5, 18.2, 1.9, 0.5), 0xBFD2FA)


@icon("apps/gfxdemo")
def _gfx(ic):
    stops = [(0.0, (0x10, 0x10, 0x50)), (0.25, (0x3A, 0x2A, 0xA8)), (0.5, (0xC2, 0x50, 0x9E)),
             (0.75, (0xF2, 0xA5, 0x31)), (1.0, (0xFF, 0xF2, 0xB0))]

    def ramp(t):
        for i in range(len(stops) - 1):
            if t <= stops[i + 1][0]:
                a, b = stops[i], stops[i + 1]
                return mix(a[1], b[1], (t - a[0]) / (b[0] - a[0]))
        return stops[-1][1]

    def mandel(x, y):
        cr = -0.75 + (x - 12) * 2.9 / 22
        ci = (y - 11.6) * 2.9 / 22
        zr = zi = 0.0
        for n in range(60):
            zr, zi = zr * zr - zi * zi + cr, 2 * zr * zi + ci
            if zr * zr + zi * zi > 16:
                nu = n + 1 - math.log(math.log(math.sqrt(zr * zr + zi * zi))) / math.log(2)
                return ramp(min(1.0, (nu / 22) ** 0.7))
        return (8, 8, 20)
    ic.shadow(squircle(12, 13.3, 11, 11, 5))
    ic.fill(TILE, 0x080818)
    face = squircle(12, 11.55, 11, 10.55, 5)
    ic.fill(face, mandel)
    ic.fill(face, 0xFFFFFF, op=0.5, clip=lambda x, y: -shift(face, 0, 1.0)(x, y))


@icon("apps/lua")
def _lua(ic):
    tile(ic, 0x2E5FC8, 0x0F2766, 0x08173F)
    ic.fill(circle(12, 13.0, 7.6), vgrad(0x4A80E0, 0x1E4494, 5, 21))
    ic.fill(circle(18.2, 5.6, 2.3), 0xFFFFFF)
    ic.fill(circle(15.6, 7.6, 1.9), vgrad(0x4A80E0, 0x3A70D0, 5, 10))
    ic.text(3, 9, "Lua", 0xFFFFFF, shadow=(0x0F, 0x27, 0x66))


@icon("apps/muzyka")
def _music(ic):
    tile(ic, 0xFF6B8A, 0xB21E4A, 0x6E0F2C)
    note = union(
        ellipse(7.6, 17.3, 2.9, 2.2), ellipse(16.4, 15.3, 2.9, 2.2),
        rrect(9.4, 6.5, 10.6, 17.3), rrect(18.2, 4.5, 19.4, 15.3),
        polygon([(9.4, 6.0), (19.4, 3.6), (19.4, 6.6), (9.4, 9.0)]))
    ic.fill(shift(note, 0.6, 1.0), 0x6E0F2C, op=0.55)
    ic.fill(note, vgrad(0xFFFFFF, 0xFFD6E0, 3, 20))


@icon("apps/paint")
def _paint(ic):
    tile(ic, 0xBFE3FF, 0x5C9DE8, 0x2A5FA8)
    pal = minus(minus(ellipse(11.2, 12.6, 9.2, 7.0), circle(7.0, 16.0, 1.6)), ellipse(16.5, 18.5, 3.5, 2.0))
    ic.fill(shift(pal, 0.5, 1.0), 0x2A4F88, op=0.55)
    ic.fill(pal, vgrad(0xF2D2A0, 0xC8975C, 5, 20))
    for (x, y, c) in ((6.5, 10.5, 0xE0443E), (10.5, 8.2, 0xFFD23A), (15.0, 8.6, 0x3FB54A), (17.6, 12.2, 0x3366CC)):
        ic.fill(circle(x, y, 1.75), c)
        ic.fill(circle(x - 0.6, y - 0.6, 0.6), lighten(c, 0.6))
    ic.fill(capsule(21.0, 2.8, 13.0, 15.0, 0.9), 0x7A4E2A)
    ic.fill(capsule(13.6, 14.0, 12.0, 16.6, 1.15), 0xB8B8B8)
    ic.fill(capsule(12.0, 16.6, 10.8, 18.6, 1.1), 0x8E2A9A)


@icon("apps/wiadomosci")
def _msg(ic):
    tile(ic, 0x72E06E, 0x23963A, 0x125A22)
    bubble = union(ellipse(12, 10.8, 8.6, 6.6), polygon([(5.5, 13.5), (9.0, 15.8), (4.0, 19.6)]))
    ic.fill(shift(bubble, 0.5, 1.0), 0x125A22, op=0.55)
    ic.fill(bubble, vgrad(0xFFFFFF, 0xE6F4E6, 4, 18))
    for k in range(3):
        ic.fill(circle(8.4 + k * 3.6, 10.9, 1.15), 0x5A9A62)


@icon("apps/worm")
def _worm(ic):
    face = tile(ic, 0x234A2A, 0x0E2112, 0x061008)
    for k in range(1, 6):
        ic.fill(inter(face, lambda x, y, k=k: abs(x - k * 4) - 0.25), 0x1E3D24, op=0.7)
    path = [(4.5, 18.5), (8.5, 18.5), (11.5, 15.5), (11.5, 11.5), (14.5, 8.5), (18.5, 8.5)]
    seg = []
    for i in range(len(path) - 1):
        (ax, ay), (bx, by) = path[i], path[i + 1]
        for t in (0.0, 0.5):
            seg.append((ax + (bx - ax) * t, ay + (by - ay) * t))
    seg.append(path[-1])
    for (x, y) in seg:
        ic.fill(circle(x, y + 0.5, 2.1), 0x2E6B1E)
    for (x, y) in seg:
        ic.fill(circle(x, y, 1.9), vgrad(0xB6F05A, 0x6CB81A, y - 2, y + 2))
    hx, hy = path[-1]
    ic.fill(circle(hx + 0.6, hy - 0.7, 0.75), 0xFFFFFF)
    ic.px(int(hx + 0.6), int(hy - 0.7), 0x111111)
    ic.fill(circle(18.5, 16.5, 2.6), vgrad(0xFF6A5A, 0xB82020, 14, 19))
    ic.fill(capsule(18.6, 13.9, 19.8, 12.6, 0.55), 0x3FB54A)
    ic.fill(circle(17.6, 15.6, 0.6), 0xFFC0B8)


@icon("apps/scena3d")
def _scene3d(ic):
    face = tile(ic, 0x2A3050, 0x0B0D1C, 0x04050C)
    # siatka podlogi w perspektywie
    horizon = 14.0
    for k in range(-4, 5):
        ic.fill(inter(face, capsule(12 + k * 1.2, horizon, 12 + k * 4.0, 23, 0.22)), 0x2C6E85, op=0.9)
    for y in (15.2, 16.9, 19.2, 22.2):
        ic.fill(inter(face, lambda x, yy, y=y: abs(yy - y) - 0.22), 0x2C6E85, op=0.9)
    # szescian
    top = polygon([(12, 4.0), (18.4, 7.2), (12, 10.4), (5.6, 7.2)])
    left = polygon([(5.6, 7.2), (12, 10.4), (12, 18.6), (5.6, 15.4)])
    right = polygon([(12, 10.4), (18.4, 7.2), (18.4, 15.4), (12, 18.6)])
    ic.fill(shift(union(left, right), 0.8, 1.2), 0x000000, op=0.5)
    ic.fill(top, vgrad(0xC8DAFF, 0x8CAEF5, 4, 10.4))
    ic.fill(left, vgrad(0x4A80E0, 0x2858B8, 7, 18.6))
    ic.fill(right, vgrad(0x2A55B0, 0x15306E, 7, 18.6))
    ic.fill(polyline([(5.6, 7.2), (12, 10.4), (18.4, 7.2)], 0.3), 0xE6EEFF, op=0.8)
    ic.fill(capsule(12, 10.4, 12, 18.6, 0.28), 0x9AB8F5, op=0.7)
    # blyszczaca kula
    ic.fill(circle(18.3, 17.6, 3.3), lambda x, y: mix(0xFFC266, 0xA84E0A, math.hypot(x - 17.2, y - 16.4) / 4.2))
    ic.fill(circle(17.3, 16.6, 0.85), 0xFFF6E0)


# ---------------------------------------------------------------- ikony typow plikow
@icon("icons/app")
def _app(ic):
    tile(ic, 0xB4B4B4, 0x6A6A6A, 0x3E3E3E)
    ic.fill(rrect(5, 5, 19, 18, 1.5), 0x4C4C4C)
    ic.fill(rrect(5.6, 5.6, 18.4, 8.2, 1.0), 0x7A7A7A)
    ic.text(9, 9, "?", 0xFFFFFF)


@icon("icons/other")
def _other(ic):
    page(ic)


@icon("icons/text")
def _text(ic):
    page(ic)
    text_lines(ic, 7, 17, (7, 10, 12, 14, 16, 18, 20), 0x9A9A9A, (0.6, 1.0, 0.8, 1.0, 0.9, 0.7, 0.4))


@icon("icons/lua")
def _flua(ic):
    page(ic)
    text_lines(ic, 7, 17, (7, 9, 11), 0xB4B4B4, (0.5, 0.9, 0.7))
    badge(ic, "lua", 0x4A80E0, 0x1E4494)


@icon("icons/cpp")
def _fcpp(ic):
    page(ic)
    text_lines(ic, 7, 17, (7, 9, 11), 0xB4B4B4, (0.5, 0.9, 0.7))
    badge(ic, "c++", 0xE86060, 0xA82A2A)


@icon("icons/c")
def _fc(ic):
    page(ic)
    text_lines(ic, 7, 17, (7, 9, 11), 0xB4B4B4, (0.5, 0.9, 0.7))
    badge(ic, " c ", 0x4FB0C8, 0x22708A)


@icon("icons/program")
def _fprog(ic):
    page(ic)
    ic.fill(rrect(5.8, 7.0, 18.2, 19.6, 1.2), 0x1A1A1A)
    ic.fill(rrect(5.8, 7.0, 18.2, 9.0, 1.0), 0x5A5A5A)
    ic.text(6, 10, ">_", 0x7FCC19)


@icon("icons/image")
def _fimg(ic):
    page(ic)
    frame = rrect(5.8, 6.5, 18.2, 20.0, 0.6)
    ic.fill(frame, vgrad(0x5DB2F5, 0xBFE3FF, 6.5, 15))
    ic.fill(inter(frame, circle(15.2, 10.0, 1.9)), 0xFFE45C)
    hills = inter(frame, lambda x, y: (16.5 - 2.2 * math.sin((x - 5.5) * 0.55)) - y)
    ic.fill(hills, vgrad(0x7ACC6E, 0x2F7D33, 13, 20))
    hills2 = inter(frame, lambda x, y: (18.2 - 1.2 * math.cos((x - 4) * 0.8)) - y)
    ic.fill(hills2, vgrad(0x46A04A, 0x1F5A24, 16, 20))


@icon("icons/dir")
def _fdir(ic):
    back = union(rrect(2, 4.0, 10.5, 8.5, 1.4), rrect(2, 6.0, 22, 21.5, 1.6))
    ic.shadow(shift(back, 0.6, 1.3))
    ic.fill(back, vgrad(0xE8A020, 0xC47510, 4, 21.5))
    ic.fill(rrect(3, 7.0, 21, 8.2, 0.4), 0xFFF6D8)
    ic.fill(rrect(3.4, 8.2, 20.6, 9.0, 0.3), 0xE6E6E6)
    front = polygon([(1.2, 9.6), (22.8, 9.6), (22.0, 21.8), (2.0, 21.8)])
    ic.fill(front, vgrad(0xFFE27E, 0xF2A830, 9.6, 21.8))
    ic.fill(inter(front, lambda x, y: y - 10.6), 0xFFF3BE)
    ic.fill(inter(front, lambda x, y: 21.0 - y), 0xD8901C)


# ---------------------------------------------------------------- kwantyzacja
def dist(a, b):
    rm = (a[0] + b[0]) / 2
    dr, dg, db = a[0] - b[0], a[1] - b[1], a[2] - b[2]
    return (2 + rm / 256) * dr * dr + 4 * dg * dg + (2 + (255 - rm) / 256) * db * db


def kmeans(colors, fixed, k, iters=14):
    # poczatkowe srodki: najczesciej uzywane kolory dalekie od juz wybranych
    items = sorted(colors.items(), key=lambda kv: -kv[1])
    cent = []
    for c, _ in items:
        if all(dist(c, f) > 900 for f in fixed + cent):
            cent.append(c)
        if len(cent) == k:
            break
    while len(cent) < k:
        cent.append(items[len(cent)][0])
    for _ in range(iters):
        acc = [[0.0, 0.0, 0.0, 0.0] for _ in cent]
        for c, n in items:
            best, bd, bi = None, float("inf"), -1
            for i, f in enumerate(fixed):
                d = dist(c, f)
                if d < bd:
                    bd, bi = d, -1
            for i, q in enumerate(cent):
                d = dist(c, q)
                if d < bd:
                    bd, bi = d, i
            if bi >= 0:
                a = acc[bi]
                a[0] += c[0] * n
                a[1] += c[1] * n
                a[2] += c[2] * n
                a[3] += n
        for i, a in enumerate(acc):
            if a[3] > 0:
                cent[i] = (a[0] / a[3], a[1] / a[3], a[2] / a[3])
    return [tuple(int(round(v)) for v in c) for c in cent]


def main():
    preview = sys.argv[2]
    resolved = {}
    for name, fn in ICONS.items():
        ic = Icon(name)
        fn(ic)
        resolved[name] = ic.resolve()
    hist = {}
    for rows in resolved.values():
        for row in rows:
            for c in row:
                if isinstance(c, tuple):
                    q = (int(c[0]) // 2 * 2, int(c[1]) // 2 * 2, int(c[2]) // 2 * 2)
                    hist[q] = hist.get(q, 0) + 1
    fixed = [rgb(v) for v in SYS]
    pal = kmeans(hist, fixed, COUNT)
    full = {i: fixed[i] for i in range(16)}
    for i, c in enumerate(pal):
        full[FIRST + i] = c
    os.makedirs(os.path.join(ISKRA, "icons"), exist_ok=True)
    with open(os.path.join(ISKRA, "icons", "paleta.txt"), "w") as f:
        f.write("-- Paleta ikon pikselowych Iskra OS (tryb graficzny): indeks i kolor.\n")
        f.write("-- Kolory 00-0f sa systemowe; tu sa dodatkowe (ce-fd).\n")
        for i, c in enumerate(pal):
            f.write("%02x %02x%02x%02x\n" % (FIRST + i, *c))

    def nearest(c):
        best, bd = 15, float("inf")
        for i, q in full.items():
            d = dist(c, q)
            if d < bd:
                best, bd = i, d
        return best

    out_px = {}
    for name, rows in resolved.items():
        lines = []
        px = []
        for row in rows:
            toks, prow = [], []
            for c in row:
                if c is None:
                    toks.append("..")
                    prow.append(None)
                elif c == "S":
                    toks.append("::")
                    prow.append("S")
                else:
                    i = nearest(c)
                    toks.append("%02x" % i)
                    prow.append(full[i])
            lines.append("".join(toks))
            px.append(prow)
        out_px[name] = px
        path = os.path.join(ISKRA, name + (".ipx" if name.startswith("icons/") else "/icon.ipx"))
        if not os.path.isdir(os.path.dirname(path)):
            print("pomijam (brak folderu):", path)
            continue
        with open(path, "w") as f:
            f.write("-- Iskra OS: ikona pikselowa (tryb graficzny), 24x27 pikseli\n")
            f.write("-- \"..\" przezroczysty, \"::\" cien, 00-0f kolory systemowe, ce-fd paleta ikon\n")
            f.write("ipx %d %d\n" % (W, H))
            f.write("\n".join(lines) + "\n")
    # podglad: kazda ikona na czterech tlach
    BGS = [(0xF0, 0xF0, 0xF0), (0x4C, 0x99, 0xB2), (0x33, 0x66, 0xCC), (0x11, 0x11, 0x11)]
    SHADE = {}
    names = list(out_px)
    S = 4
    cols = len(names)
    pw, ph = cols * (W + 4) * S, len(BGS) * (H + 4) * S
    img = [[(40, 40, 40)] * pw for _ in range(ph)]
    for bi, bg in enumerate(BGS):
        shadow_c = tuple(int(v * 0.6) for v in bg)
        for ni, name in enumerate(names):
            px = out_px[name]
            ox, oy = ni * (W + 4) * S + 2 * S, bi * (H + 4) * S + 2 * S
            for y in range(-2, H + 2):
                for x in range(-2, W + 2):
                    c = bg
                    if 0 <= y < H and 0 <= x < W:
                        v = px[y][x]
                        if v == "S":
                            c = shadow_c
                        elif v is not None:
                            c = v
                    for dy in range(S):
                        for dx in range(S):
                            yy, xx = oy + y * S + dy, ox + x * S + dx
                            if 0 <= yy < ph and 0 <= xx < pw:
                                img[yy][xx] = c
    raw = b"".join(b"\x00" + bytes(v for p in row for v in p) for row in img)

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    with open(preview, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", pw, ph, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))
    print("ikony:", len(names), "kolorow uzytych w palecie:", len(pal))
    print(" ".join(n.split("/")[-1] for n in names))


main()
