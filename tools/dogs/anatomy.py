"""Dogs built from real proportions. Unit: height at the shoulders = 1. x forward, y left, z up.

The body and head are drawn as outlines: for each x a top line, a bottom line and a half width
(`Loft`). Legs, neck and tail are chains of tapered sticks. Parts are joined with little blending,
so joints and corners stay visible. (The Corgi keeps its own older builder in shape.py.)
"""
import numpy as np
F = np.float32
def A(*a): return np.array(a, dtype=F)
def ln(p): return np.sqrt((p * p).sum(-1))
def sm(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)
def su(a, b, k):
    if k <= 0: return np.minimum(a, b)
    h = np.maximum(k - np.abs(a - b), 0) / k; return np.minimum(a, b) - h * h * h * k / 6
def ss(a, b, k): return -su(-a, b, k)
def mir(p): q = p.copy(); q[..., 1] = np.abs(q[..., 1]); return q

def curve(xs, ys):
    """Smooth line through points that never overshoots (monotone cubic)."""
    xs, ys = np.array(xs, float), np.array(ys, float); h = np.diff(xs); d = np.diff(ys) / h; m = np.zeros_like(ys)
    for i in range(1, len(xs) - 1):
        if d[i - 1] * d[i] > 0: w1, w2 = 2 * h[i] + h[i - 1], h[i] + 2 * h[i - 1]; m[i] = (w1 + w2) / (w1 / d[i - 1] + w2 / d[i])
    m[0], m[-1] = d[0], d[-1]
    def f(x):
        x = np.clip(x, xs[0], xs[-1]); i = np.clip(np.searchsorted(xs, x) - 1, 0, len(h) - 1); t = (x - xs[i]) / h[i]
        return ((2*t**3 - 3*t**2 + 1) * ys[i] + (t**3 - 2*t**2 + t) * h[i] * m[i] + (-2*t**3 + 3*t**2) * ys[i + 1] + (t**3 - t**2) * h[i] * m[i + 1]).astype(F)
    return f

class Loft:
    """rows: (x, top, bottom, half width, squareness). Squareness 2 is an ellipse, 3 has flatter sides."""
    def __init__(self, rows):
        r = np.array(rows, float); x = r[:, 0]; self.a, self.b = x[0], x[-1]
        self.top, self.bot, self.wide, self.sq = (curve(x, r[:, k]) for k in (1, 2, 3, 4))
    def __call__(self, p):
        x = p[..., 0]; t, b, w, n = self.top(x), self.bot(x), self.wide(x), self.sq(x)
        hz = np.maximum((t - b) / 2, .004); w = np.maximum(w, .004)
        u, v = np.abs(p[..., 1]) / w, np.abs(p[..., 2] - (t + b) / 2) / hz
        r = (u**n + v**n)**(1 / n); d = (r - 1) * np.minimum(hz, w) * .9
        return np.maximum(d, np.maximum(self.a - x, x - self.b))

def stick(p, a, b, r1, r2, flat=1.0, axis=1):
    """Tapered stick with round ends. `flat` squeezes it across `axis`."""
    a, b = A(*a), A(*b); ba = b - a; t = np.clip(((p - a) @ ba) / (ba @ ba), 0, 1); d = p - a - t[..., None] * ba
    if flat != 1.0: s = np.ones(3, F); s[axis] = 1 / flat; d = d * s
    return ln(d) - (r1 + (r2 - r1) * t)
def chain(p, pts, rs, k=.02, flat=1.0):
    d = None
    for a, b, r, q in zip(pts, pts[1:], rs, rs[1:]): c = stick(p, a, b, r, q, flat); d = c if d is None else su(d, c, k)
    return d
def egg(p, c, r, pitch=0.0):
    q = p - A(*c)
    if pitch: s, k = np.sin(pitch), np.cos(pitch); q = np.stack([q[..., 0] * k + q[..., 2] * s, q[..., 1], -q[..., 0] * s + q[..., 2] * k], -1)
    r = A(*r); k = ln(q / r); return k * (k - 1) / (ln(q / (r * r)) + 1e-6)
def smoothline(pts, n):
    """More points along a bent line (Catmull-Rom)."""
    P = np.array(pts, float); P = np.vstack([2 * P[0] - P[1], P, 2 * P[-1] - P[-2]]); out = []
    for i in range(1, len(P) - 2):
        for t in np.linspace(0, 1, n, endpoint=False): out.append(.5 * ((2 * P[i]) + (P[i+1] - P[i-1]) * t + (2*P[i-1] - 5*P[i] + 4*P[i+1] - P[i+2]) * t*t + (-P[i-1] + 3*P[i] - 3*P[i+1] + P[i+2]) * t**3))
    return np.array(out + [P[-2]])

SHIBA = dict(
    #      x     top    bottom  half   square
    body=[(-.585, .800, .760, .020, 2.0), (-.560, .875, .690, .075, 2.0), (-.480, .945, .610, .140, 2.1), (-.360, .970, .580, .155, 2.2), (-.220, .975, .575, .150, 2.2), (-.050, .980, .525, .170, 2.2),
          (.120, .990, .485, .185, 2.2), (.260, 1.000, .475, .188, 2.2), (.380, .985, .505, .175, 2.1), (.480, .930, .580, .118, 2.0), (.530, .880, .640, .075, 2.0), (.548, .800, .720, .020, 2.0)],
    neck=[(.300, .800), (.390, .935), (.480, 1.055), (.550, 1.145)], neck_r=[.220, .205, .195, .180], neck_flat=.93,
    head_at=(.435, 1.165), head_tilt=-.12,
    head=[(.000, .050, -.060, .040, 2.0), (.030, .135, -.125, .125, 2.2), (.090, .195, -.180, .200, 2.4), (.170, .210, -.205, .230, 2.5), (.250, .200, -.198, .215, 2.5), (.305, .160, -.175, .170, 2.4),
          (.345, .110, -.145, .125, 2.4), (.405, .090, -.115, .105, 2.5), (.465, .075, -.095, .087, 2.4), (.505, .050, -.075, .065, 2.1), (.523, .000, -.035, .018, 2.0)],
    ear=dict(kind="up", at=(.110, .115, .160), tip=(.145, .155, .335), base=.095, thick=.043),
    front=[(.235, .120, .720), (.195, .118, .510), (.215, .115, .175), (.230, .115, .060)], front_r=[.105, .085, .060, .053],
    back=[(-.390, .105, .770), (-.300, .112, .510), (-.465, .108, .255), (-.455, .108, .060)], back_r=[.155, .118, .058, .050],
    thigh=((-.375, .085, .675), (.165, .100, .215), .30),
    paw=(.098, .065, .052), front_paw=.260, back_paw=-.425,
    tail=[(-.500, 0, .900), (-.585, 0, 1.000), (-.565, .020, 1.115), (-.450, .045, 1.175), (-.325, .070, 1.140), (-.295, .085, 1.080), (-.345, .100, 1.045)], tail_r=[.070, .090, .105, .105, .085, .055, .022],
    nose=((.511, 0, .012), (.030, .042, .030)))

GOLDEN = dict(
    body=[(-.590, .800, .760, .020, 2.0), (-.560, .880, .680, .085, 2.0), (-.480, .945, .610, .140, 2.1), (-.350, .975, .555, .165, 2.2), (-.200, .980, .540, .158, 2.2), (-.030, .982, .505, .172, 2.2),
          (.130, .990, .485, .188, 2.2), (.270, 1.000, .465, .198, 2.2), (.390, .985, .470, .190, 2.1), (.505, .930, .510, .155, 2.0), (.570, .870, .580, .100, 2.0), (.595, .790, .690, .025, 2.0)],
    neck=[(.300, .800), (.430, .940), (.550, 1.080), (.640, 1.180)], neck_r=[.240, .215, .175, .145], neck_flat=.90,
    head_at=(.520, 1.225), head_tilt=-.05,
    head=[(.000, .040, -.050, .040, 2.0), (.035, .110, -.100, .105, 2.1), (.100, .162, -.155, .175, 2.3), (.180, .185, -.195, .205, 2.4), (.255, .175, -.195, .195, 2.4), (.310, .140, -.175, .160, 2.4),
          (.350, .092, -.155, .130, 2.5), (.420, .086, -.135, .118, 2.6), (.485, .080, -.118, .108, 2.5), (.528, .056, -.095, .085, 2.2), (.546, .000, -.040, .014, 2.0)],
    ear=dict(kind="down", at=(.105, .170, .105), tip=(.180, .240, -.255), base=.110, thick=.038),
    front=[(.270, .128, .720), (.225, .126, .510), (.240, .120, .175), (.255, .120, .060)], front_r=[.125, .095, .063, .056],
    back=[(-.390, .115, .770), (-.305, .122, .515), (-.490, .118, .245), (-.480, .118, .060)], back_r=[.160, .115, .063, .055],
    thigh=((-.405, .095, .665), (.190, .115, .225), .22),
    paw=(.098, .075, .052), front_paw=.285, back_paw=-.450,
    tail=[(-.540, 0, .915), (-.680, 0, .905), (-.850, 0, .860), (-1.010, 0, .860), (-1.130, 0, .915)], tail_r=[.068, .062, .053, .042, .014],
    feather=[(-.620, .035), (-.720, .065), (-.850, .080), (-.970, .065), (-1.080, .030)],
    nose=((.533, 0, .020), (.038, .068, .044)))
DOGS = dict(shiba=SHIBA, golden=GOLDEN)

class Dog:
    def __init__(self, d): self.d = d; self.body_, self.head_ = Loft(d["body"]), Loft(d["head"])
    def to_head(self, p):
        x, z = self.d["head_at"]; q = p - A(x, 0, z); s, c = np.sin(self.d["head_tilt"]), np.cos(self.d["head_tilt"])
        return np.stack([q[..., 0] * c + q[..., 2] * s, q[..., 1], -q[..., 0] * s + q[..., 2] * c], -1)
    def ear(self, h):
        e = self.d["ear"]; a, b = A(*e["at"]), A(*e["tip"]); L = ln(b - a); u = (b - a) / L; up = e["kind"] == "up"
        face = np.array([.86, .50, 0.]) if up else np.array([.12, .99, .10])                    # the way the broad side looks
        face = face - u * (face @ u); face /= np.linalg.norm(face); wide = np.cross(face, u)
        q = h - a; t = (q @ A(*u)) / L; T = np.clip(t, 0, 1); s, o = q @ A(*wide), q @ A(*face)
        if up: w = e["base"] * (1 - T)**.85 * (1 + .10 * np.sin(np.pi * T)) + .012; w = w * (.72 + .28 * sm(-.10, .16, t)); th = e["thick"] * (1 - .55 * T)      # straight-edged triangle
        else: w = e["base"] * np.interp(T, [0, .15, .45, .75, .92, 1], [.40, .72, 1.0, .88, .54, .16]); th = e["thick"] * (1 - .30 * T); o = o + .16 * (T - .4)**2     # hanging leaf, bent around the cheek
        d = (np.sqrt((s / w)**2 + (o / th)**2) - 1) * np.minimum(w, th)
        d = np.maximum(d, (t - 1) * L); return ss(d, (t + .10) * L, .03)
    def legs(self, m):
        d = self.d; X, Y, Z = d["paw"]; o = None
        def low(pts, rs):                                             # the top joint sits inside the shoulder or thigh
            (x, y, z), (x2, y2, z2) = pts[0], pts[1]; k = .45
            return [(x + (x2 - x) * k, y + (y2 - y) * k, z + (z2 - z) * k)] + pts[1:], [rs[0] * .80 + rs[1] * .10] + rs[1:]
        for pts, rs, px in ((d["front"], d["front_r"], d["front_paw"]), (d["back"], d["back_r"], d["back_paw"])):
            c = chain(m, *low(pts, rs), .018); y = pts[-1][1]; paw = egg(m, (px, y, Z * .96), (X, Y, Z)); paw = su(paw, egg(m, (px + X * .42, y, Z * .80), (X * .55, Y * .98, Z * .78)), .02)
            c = su(c, np.maximum(paw, -m[..., 2]), .022); o = c if o is None else np.minimum(o, c)
        return o
    def tail(self, p):
        d = self.d; P = smoothline(d["tail"], 5); R = np.interp(np.linspace(0, 1, len(P)), np.linspace(0, 1, len(d["tail_r"])), d["tail_r"]); t = chain(p, [tuple(v) for v in P], R, .012)
        if "feather" in d:
            F_ = d["feather"]; xs = np.array([f[0] for f in F_]); zc = np.interp(-xs, -np.array([q[0] for q in d["tail"]]), [q[2] for q in d["tail"]])
            f = chain(p, [(x, 0, z - .045 - .35 * r) for x, z, (_, r) in zip(xs, zc, F_)], [r for _, r in F_], .05, flat=.45); t = su(t, f, .06)
        return t
    def __call__(self, p):
        d = self.d; m = mir(p); o = self.body_(p)
        n = chain(p, [(x, 0, z) for x, z in d["neck"]], d["neck_r"], .03, flat=d["neck_flat"]); o = su(o, egg(p, (.455, 0, .745), (.095, .115, .150)), .060); o = su(o, n, .095)
        c, r, a = d["thigh"]; o = su(o, egg(m, c, r, a), .060)
        x, y, z = d["front"][0]; R = d["front_r"][0]; o = su(o, egg(m, (x - .01, y - .025, z - .03), (R * 1.15, R * .82, R * 2.0), -.15), .070)      # shoulder
        o = su(o, self.legs(m), .040); o = su(o, self.tail(p), .025)
        h = self.to_head(p); hm = mir(h); e = su(self.head_(h), self.ear(hm), .045); o = su(o, e, .030)
        c, r = d["nose"]; return su(o, egg(h, c, r), .006)
