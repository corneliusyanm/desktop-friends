"""A dog's body as math: signed distance functions ("how far is this point from the skin"),
its paint, and which bone moves which part. No Blender in here, only numpy.

Space: x forward, y to its left, z up. The dog stands on z = 0 and is about 1.1 units tall.
Head parts live in their own "head space" (origin in the middle of the skull), see `hs`.
"""
import math
import os
import numpy as np
from breeds import BREEDS

F = np.float32

DOG = os.environ.get("DOG", "corgi")
B = BREEDS[DOG]
DROP, SHORT, GIRTH, LEGS, HEAD, JOWLS, MUZZLE, EARS, EYES, NOSE_SIZE = (
    B[k] for k in "DROP SHORT GIRTH LEGS HEAD JOWLS MUZZLE EARS EYES NOSE_SIZE".split())
COAT, LIGHT, WHITE = B["COAT"], B["LIGHT"], B["WHITE"]
PAWS, DEEP = B["PAWS"], B["DEEP"]
LIPS = 0.0075        # width of the line between the closed lips (the jaw bone opens the mouth)
TALL = DROP + 0.060  # how much taller than the Corgi, whose bones the numbers below were made for

PINK, DARK, LIP, MOUTH = "EDA79B", "2A1A16", "4A2C25", "7A2A2C"
IRIS, PUPIL, NOSE_COLOR, TONGUE = B.get("IRIS", "4A2614"), "080404", "241815", "E9808A"

HEAD_AT = np.array([B["HEAD_X"], 0, B["HEAD_Z"] + DROP], F)
EYE_AT = (0.117, 0.069, 0.020)
LID_UP, LID_LOW = 0.0235, 0.0200
MOUTH_BACK, MOUTH_WIDE = 0.092, 0.092
MUZZLE_TIP = 0.150 + 0.115 * MUZZLE


# --- Basic shapes
def A(*a): return np.array(a, dtype=F)
def ln(p): return np.sqrt((p * p).sum(-1))
def sm(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)

def rot(p, axis, deg):
    a = math.radians(deg); c, s = math.cos(a), math.sin(a)
    q = p.copy(); i, j = [(1, 2), (2, 0), (0, 1)][axis]
    q[..., i] = c * p[..., i] + s * p[..., j]
    q[..., j] = -s * p[..., i] + c * p[..., j]
    return q

def ell(p, c, r, ry=0, rx=0, rz=0):
    """Ellipsoid."""
    q = p - A(*c)
    if rz: q = rot(q, 2, rz)
    if ry: q = rot(q, 1, ry)
    if rx: q = rot(q, 0, rx)
    r = A(*r); k = ln(q / r)
    return k * (k - 1) / (ln(q / (r * r)) + 1e-9)

def cap(p, a, b, r1, r2, flat=1.0):
    """Round-ended stick from a to b, with a radius at each end."""
    a, b = A(*a), A(*b); ba = b - a
    t = np.clip(((p - a) @ ba) / (ba @ ba), 0, 1); d = p - a - t[..., None] * ba
    if flat != 1.0: d = d * A(1, flat, 1)
    return ln(d) - (r1 + (r2 - r1) * t)

def su(a, b, k):
    """Melt two shapes together over a distance k."""
    h = np.maximum(k - np.abs(a - b), 0) / k
    return np.minimum(a, b) - h * h * h * k / 6

def ss(a, b, k): return -su(-a, b, k)          # cut b out of a
def mir(p): q = p.copy(); q[..., 1] = np.abs(q[..., 1]); return q
def hs(p): return (p - HEAD_AT) / F(HEAD)      # world to head space
def from_head(*h): return HEAD_AT + A(*h) * HEAD

def noise(p, f, seed):
    r = np.random.RandomState(seed); o = 0
    for _ in range(5):
        k = r.normal(size=3) * f
        o = o + np.sin(p @ A(*k) + r.uniform(0, 6.3))
    return o / 5


# --- Body
FRONT_PAW_X, BACK_PAW_X, PAW_Y = 0.298, -0.417, 0.124 * GIRTH

def front_leg(m):
    Z, G, T = DROP, GIRTH, LEGS
    d = cap(m, (0.235, 0.125 * G, 0.40 + Z), (0.262, 0.122 * G, 0.135 + Z * .35), 0.078 * T, 0.047 * T)
    d = su(d, cap(m, (0.262, 0.122 * G, 0.135 + Z * .35), (0.268, 0.122 * G, 0.06), 0.047 * T, 0.045 * T), 0.03)
    return toes(su(d, ell(m, (0.298, 0.122 * G, 0.040 * PAWS), (0.078 * PAWS, 0.056 * T * PAWS**.5, 0.043 * PAWS)), 0.035), m, FRONT_PAW_X)

def back_leg(m):
    Z, G, T = DROP, GIRTH, LEGS
    d = cap(m, (-0.365, 0.118 * G, 0.36 + Z), (-0.40, 0.128 * G, 0.235 + Z * .6), 0.085 * T, 0.058 * T)
    d = su(d, cap(m, (-0.40, 0.128 * G, 0.235 + Z * .6), (-0.462, 0.126 * G, 0.155 + Z * .4), 0.056 * T, 0.043 * T), 0.04)
    d = su(d, cap(m, (-0.462, 0.126 * G, 0.155 + Z * .4), (-0.452, 0.126 * G, 0.055), 0.043 * T, 0.042 * T), 0.03)
    return toes(su(d, ell(m, (-0.417, 0.126 * G, 0.040 * PAWS), (0.078 * PAWS, 0.056 * T * PAWS**.5, 0.043 * PAWS)), 0.035), m, BACK_PAW_X)

def toes(d, m, px):
    k = PAWS
    for dy in (-0.018 * k, 0.018 * k):
        y = PAW_Y + dy
        d = ss(d, np.minimum(cap(m, (px + .046 * k, y, 0.080 * k), (px + .079 * k, y, 0.052 * k), 0.004, 0.007),
                             cap(m, (px + .079 * k, y, 0.052 * k), (px + .082 * k, y, 0.018 * k), 0.007, 0.007)), 0.012)
    return d

def trunk(p):
    m = mir(p); Z, G, BL = DROP, GIRTH, SHORT
    w = B["WAIST"]; lift = 0.25 * (1 - w)                                                      # a slim waist sits a little higher
    d = cap(p, (-0.40 - BL, 0, 0.475 + Z), (-0.12, 0, 0.48 + Z + lift * .3), 0.185 * G, 0.180 * G * w)
    d = su(d, cap(p, (-0.12, 0, 0.48 + Z + lift * .3), (0.20, 0, 0.475 + Z), 0.182 * G * w, 0.208 * G), 0.10)
    d = su(d, ell(p, (0.30, 0, 0.465 + Z), (0.165, 0.185 * G, 0.205 * DEEP), ry=-18), 0.10)          # chest
    if B["BELLY"]: d = su(d, ell(p, (-0.07, 0, 0.400 + Z), (0.29, 0.205 * G, 0.205 * DEEP)), 0.09)                  # belly
    d = su(d, ell(p, (-0.40 - BL, 0, 0.465 + Z), (0.185, 0.195 * G, 0.215 * DEEP)), 0.08)            # round bum
    d = su(d, thigh(m), 0.07)
    if B["TAIL"] == "nub": d = su(d, ell(m, (-0.505, 0.066, 0.42 + Z), (0.090, 0.080, 0.130), ry=-8), 0.05)   # fluffy pants
    else: d = su(d, ell(m, (-0.440, 0.070, 0.40 + Z), (0.100, 0.075, 0.160), ry=-6), 0.10)
    d = su(d, shoulder(m), 0.06)
    for a, b, r in (((0.40, 0.045, 0.42), (0.455, 0.040, 0.335), .050), ((0.36, 0.115, 0.44), (0.390, 0.135, 0.350), .045),
                    ((0.43, 0.0, 0.50), (0.505, 0.0, 0.435), .050), ((-0.52 - BL, 0.085, 0.36), (-0.590 - BL, 0.100, 0.285), .045),
                    ((-0.55 - BL, 0.055, 0.42), (-0.640 - BL, 0.065, 0.360), .045))[:5 if B["TAIL"] == "nub" else 0]:   # soft tufts
        b = tuple(x + (y - x) * .72 for x, y in zip(a, b))
        d = su(d, cap(m, (a[0], a[1], a[2] + Z), (b[0], b[1], b[2] + Z), r * 1.08, .020), 0.050)
    return d

def thigh(m): return ell(m, (-0.37, 0.105 * GIRTH, 0.405 + DROP), (0.150, 0.098, 0.175), ry=12)
def shoulder(m): return ell(m, (0.205, 0.118 * GIRTH, 0.42 + DROP), (0.105, 0.078, 0.150))

def neck(p):
    b = tuple(from_head(-0.060, 0, -0.040)); Z = DROP
    d = cap(p, (0.225, 0, 0.545 + Z), b, 0.200 * GIRTH * B["NECK"], 0.146 * HEAD * B["NECK"])
    d = su(d, ell(p, (0.375, 0, 0.600 + Z), (0.125 * B["NECK"], 0.170 * GIRTH, 0.170 * B["NECK"]), ry=-25), 0.09)
    return su(d, ell(mir(p), (0.345, 0.085, 0.660 + Z), (0.095 * B["NECK"], 0.090 * B["NECK"], 0.125 * B["NECK"]), ry=-20), 0.07)

NUB_AT = (-0.575 - SHORT - 0.030, 0, 0.575 + DROP + 0.030)
CURL_AT = (-0.405 - SHORT, 0.475 + DROP + 0.185 * GIRTH + 0.090)      # middle of the curl (x, z)
CURL = 0.112
PLUME = np.array([(-0.515, 0.560), (-0.610, 0.585), (-0.715, 0.600), (-0.820, 0.640), (-0.905, 0.715)]) + (-SHORT, DROP)
def plume(p):
    d = None; R_ = (0.050, 0.056, 0.060, 0.050, 0.014)
    for (a, b, r1, r2) in zip(PLUME, PLUME[1:], R_, R_[1:]):
        c = cap(p, (a[0], 0, a[1]), (b[0], 0, b[1]), r1, r2, flat=1.25); d = c if d is None else su(d, c, 0.03)
    x, z = PLUME[2]
    return su(d, ell(p, (x - .005, 0, z - .062), (0.165, 0.030, 0.082), ry=8), 0.05)                       # long hair below it
def tail(p):
    if B["TAIL"] == "plume": return plume(p)
    if B["TAIL"] == "nub": return ell(p, NUB_AT, (0.066, 0.054, 0.054), ry=30)
    a = np.radians(np.linspace(243, -48, 17)); u = np.linspace(0, 1, 17)          # up from the back, then forward and down
    x, z = CURL_AT[0] + CURL * np.cos(a), CURL_AT[1] + CURL * np.sin(a); y = 0.055 * u**1.5
    r = 0.058 + 0.030 * np.sin(np.pi * np.minimum(u * 1.05, 1)) - 0.034 * u**6; d = None
    for k in range(16):
        c = cap(p, (x[k], y[k], z[k]), (x[k + 1], y[k + 1], z[k + 1]), r[k], r[k + 1]); d = c if d is None else su(d, c, 0.02)
    return d
TAIL_ROOT = (NUB_AT[0] + 0.055, 0, NUB_AT[2] - 0.02) if B["TAIL"] == "nub" else (CURL_AT[0] - 0.045, 0, CURL_AT[1] - 0.120) if B["TAIL"] == "curl" else (PLUME[0][0] + .02, 0, PLUME[0][1])

# --- Long fur: soft tufts in the shape. The fine hair itself is drawn by the app's shader (`hair_length`).
def feathers(p, m):
    Z, G, BL = DROP, GIRTH, SHORT; y = PAW_Y
    d = ell(p, (-0.02, 0, 0.345 + Z), (0.36, 0.090, 0.075), ry=4)                                        # belly fringe, one soft skirt
    d = su(d, ell(p, (0.385, 0, 0.450 + Z), (0.120, 0.140, 0.190), ry=-16), 0.07)                         # chest
    for a, b, r in (((0.42, 0.040, 0.38), (0.440, 0.030, 0.285), .055), ((0.37, 0.095, 0.40), (0.385, 0.095, 0.300), .050)):
        d = su(d, cap(m, (a[0], a[1], a[2] + Z), (b[0], b[1], b[2] + Z), r, .026), 0.05)
    legs = su(ell(m, (0.206, y, 0.285 + Z * .7), (0.044, 0.030, 0.095), ry=10), ell(m, (-0.480 - BL * .5, y * .92, 0.335 + Z), (0.090, 0.064, 0.165), ry=-10), 0.02)      # back of the legs
    return np.minimum(d, legs)

def strands(p): return 0.0030 * noise(p * A(0.5, 1, .8), 34, 1)                                            # a soft, uneven outline

def in_mouth(P):
    """True for points on the lips and inside the mouth (drawn without edge light)."""
    h = hs(P); g, xr, _ = mouth(h)
    return (g < .010) & (xr > -.02) & (np.abs(h[:, 1]) < MOUTH_WIDE + .008) & (-head(h, cut_mouth=False) > -.002)

def hair_length(P):
    """0...1 per point: long on the body and tail, short on the face and feet."""
    h = hs(P); face = (1 - sm(-.03, .05, head(h) * HEAD - body(P)))
    q = ear_space(mir(h)); e, _ = ear(q); ears = (1 - sm(.004, .020, e)) * sm(-.02, .03, q[:, 2])
    return np.clip((.30 + .70 * sm(0.06, 0.20, P[:, 2])) * (1 - .72 * face) + .45 * ears * face, 0, 1)

def body(p):
    m = mir(p)
    d = su(trunk(p), neck(p), 0.10)
    if B.get("FUR"): d = su(d, feathers(p, m), 0.045)
    d = su(d, np.minimum(front_leg(m), back_leg(m)), 0.045)
    return su(d, tail(p), 0.045)


# --- Head (points in head space)
EAR_AT = B["EAR_AT"]
def ear_space(m):
    q = (m - A(*EAR_AT)) / F(EARS)
    return rot(rot(rot(q, 0, -B["EAR_OUT"]), 1, -8), 2, -B.get("EAR_TURN", 24))

def ear(q):
    """Leaf shape and the hollow inside it. z runs up the ear, y across, x to the front."""
    L = 0.178; t = np.clip(q[..., 2] / L, 0, 1)
    w = 0.079 * B["EAR_WIDE"] * (1 - t**B["EAR_POINT"])**0.55 * (0.98 + 0.25 * t * (1 - t)) + 0.004; dp = 0.034 * (1 - 0.50 * t)
    if B.get("EAR_DROP"): w = w * (.50 + .50 * sm(-.05, .42, t))                                          # narrow where it joins the head
    x = q[..., 0] + 0.35 * q[..., 1]**2 / 0.08 * 0.5
    e = (np.sqrt((q[..., 1] / w)**2 + (x / dp)**2) - 1) * np.minimum(w, dp) * 0.9
    e = np.maximum(np.maximum(e, q[..., 2] - L), -q[..., 2] - (0.004 if B.get("EAR_DROP") else 0.06))
    s = np.sqrt((q[..., 1] / (w * 0.70 + 1e-3))**2 + ((x - 0.034) / 0.026)**2 + ((q[..., 2] - 0.078) / 0.092)**2) - 1
    return e, np.maximum(s * 0.024, 0.010 - q[..., 2])

def smile_z(p): return -0.092 + 4.2 * np.maximum(np.abs(p[..., 1]) - 0.018, 0)**1.75
def mouth(p):
    """(distance to the open mouth, how far in front of the mouth corners, height above its middle)"""
    xr = p[..., 0] - MOUTH_BACK
    op = LIPS * sm(-0.006, 0.020, xr) * np.sqrt(np.maximum(1 - (p[..., 1] / MOUTH_WIDE)**2, 0))
    mid = p[..., 2] - smile_z(p) + op * 0.5
    return np.abs(mid) - op * 0.5, xr, mid

GAZE = np.array([1, .46, .06]) / np.linalg.norm([1, .46, .06])
GAZE_SIDE = np.cross([0, 0, 1], GAZE); GAZE_SIDE /= np.linalg.norm(GAZE_SIDE)
GAZE_UP = np.cross(GAZE, GAZE_SIDE)
def eye_opening(m):
    q = (m - A(*EYE_AT)) / F(EYES)
    a, u = q @ A(*GAZE), q @ A(*GAZE_SIDE); v = q @ A(*GAZE_UP) - B.get("EYE_TILT", 0.10) * u
    k = np.maximum(1 - (u / 0.0290)**2, -1.5)
    return np.maximum(v - LID_UP * k, -LID_LOW * k - v) * 0.75 * F(EYES), a * F(EYES)

def head(p, cut_mouth=True):
    m = mir(p)
    d = ell(p, (-0.015, 0, -0.002), (0.160, 0.172, 0.112))                             # flat wide skull
    d = su(d, ell(m, (0.045, 0.050, 0.030), (0.090, 0.066, 0.062)), 0.05)              # forehead
    d = su(d, ell(m, (-0.005, 0.098, -0.062), (0.112, 0.076, 0.074)), 0.07)            # jowls
    d = su(d, ell(m, (0.098, 0.074, -0.034), (0.048, 0.036, 0.030)), 0.035)            # smiling cheeks
    d = su(d, cap(p, (0.095, 0, -0.042), (MUZZLE_TIP, 0, -0.050), 0.078, 0.053, flat=0.90), 0.065)
    d = su(d, ell(m, (0.135 + 0.105 * MUZZLE, 0.034, -0.066), (0.050, 0.042, 0.034)), 0.03)
    e, s = ear(ear_space(m))
    d = ss(su(d, e * F(EARS), 0.04), s * F(EARS), 0.014)
    d = su(d, ln(m - A(*EYE_AT)) - 0.0362 * EYES, 0.020)                               # eyelids
    o, a = eye_opening(m); d = ss(d, np.maximum(o, -a), 0.004)
    d = su(d, cap(p, (0.030, 0, -0.108), (MUZZLE_TIP - 0.016, 0, -0.096), 0.062, 0.036, flat=0.68), 0.045)   # lower jaw, reaches under the nose
    d = su(d, ell(p, (0.010, 0, -0.105), (0.120, 0.120, 0.058)), 0.080)                 # full throat, no folds
    if not cut_mouth: return d
    g, xr, _ = mouth(p)
    d = ss(d, np.maximum(np.maximum(g, -xr * 0.6), np.abs(p[..., 1]) - MOUTH_WIDE), 0.004)
    return ss(d, ell(p, (0.130, 0, -0.090), (0.055, 0.052, 0.020)), 0.006)             # hollow behind the lips, seen when open

def skin(p):
    d = su(body(p), head(hs(p)) * F(HEAD), 0.045)
    if B.get("FUR"): return d + strands(p)
    return d + 0.0022 * noise(p * A(0.45, 1, 1), 60, 1)                                # a hint of fur

def tongue(p):
    q = hs(p); zl = lambda x: -0.101
    a, b = 0.100, MUZZLE_TIP + 0.012; y = q[..., 1]; f = q.copy(); f[..., 1] = y * .42
    t = cap(f, (a, 0, zl(a) + .016), (b - .025, 0, zl(b) + .016), .012, .0145)
    t = su(t, cap(f, (b - .025, 0, zl(b) + .016), (b + .014, 0, zl(b) + .004), .0145, .0150), .014)
    t = su(t, ell(q, (b + .019, 0, zl(b) - .022), (.0135, .038, .044), ry=-6), .014)
    return (t + 0.0030 * np.exp(-(y / .006)**2) * sm(zl(b) - .058, zl(b) - .035, q[..., 2])) * F(HEAD)


# --- Paint (linear RGB per point)
def lin(h):
    c = np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    return np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055)**2.4)

def face_lines(c, h, hm, dark):
    mix = lambda c, to, w: c * (1 - w[:, None]) + to * w[:, None]
    o, a = eye_opening(hm); below = sm(.004, -.006, (hm - A(*EYE_AT)) @ A(*GAZE_UP))
    c = mix(c, dark, (1 - sm(.0008, .0050, o)) * (a > 0) * (ln(hm - A(*EYE_AT)) < .05) * (.75 - .55 * below))
    g, xr, _ = mouth(h); ends = sm(-.004, .030, xr) * (1 - sm(MOUTH_WIDE - .012, MOUTH_WIDE + .002, np.abs(h[:, 1])))
    c = mix(c, lin(LIP), (1 - sm(.0005, .0035, g)) * ends)
    deep = -head(h, cut_mouth=False); near = (xr > -.02) * (np.abs(h[:, 1]) < MOUTH_WIDE + .006); c = mix(c, lin(LIP), sm(.0002, .0014, deep) * (g < .012) * near)
    c = mix(c, lin(LIP), (1 - sm(.0030, .0065, g)) * sm(.055, .075, np.abs(h[:, 1])) * near * sm(-.014, -.004, xr))          # corners
    c = mix(c, lin(MOUTH), sm(.003, .010, deep) * (g < .012) * near)      # inside the mouth
    return c

def paint(P): return PAINTS[B["PAINT"]](P)

def paint_corgi(P):
    coat, light, white, dark = lin(COAT), lin(LIGHT), lin(WHITE), lin(DARK)
    m = mir(P); h = hs(P); hm = mir(h); Z, BL = DROP, SHORT
    nz = noise(P, 22, 3) * 0.010
    mask = lambda d, s=.022: 1 - sm(-s, s, d + nz)
    mix = lambda c, to, w: c * (1 - w[:, None]) + to * w[:, None]
    in_head = 1 - sm(-.03, .03, head(h) * HEAD - body(P))
    # body: darker back, lighter flanks, white collar, socks, belly and pants
    up = sm(0.40 + Z, 0.66 + Z, P[:, 2]); b = mix(np.tile(light, (len(P), 1)), coat, up)
    b = b * (1 - 0.18 * sm(0.60 + Z, 0.70 + Z, P[:, 2])[:, None])
    collar = ss(0.315 - (P[:, 0] + 0.42 * (P[:, 2] - Z - 0.50)), -((P[:, 2] - Z - 0.615) - 1.25 * (P[:, 0] - 0.30)), 0.10)
    b = mix(b, white, np.maximum.reduce([
        mask(ell(P, (0.43, 0, 0.50 + Z), (0.19, 0.175, 0.34), ry=-20)), mask(P[:, 2] - (0.215 + Z * .7)),
        mask(ell(P, (-0.05, 0, 0.27 + Z), (0.62, 0.125, 0.09))), mask(ell(m, (-0.60 - BL, 0.045, 0.40 + Z), (0.10, 0.095, 0.15))),
        mask(collar)]))
    # head: white muzzle, blaze and cheeks, brow spots, pink ears
    c = mix(np.tile(coat, (len(P), 1)), light, sm(-.02, -.13, h[:, 2]))
    c = mix(c, white, np.maximum.reduce([
        mask(ell(h, (0.160, 0, -0.145), (0.150, 0.110, 0.075)), .016), mask(ell(h, (0.245, 0, -0.080), (0.165, 0.108, 0.078)), .016),
        mask(ell(h, (0.150, 0, 0.070), (0.085, 0.024, 0.120)), .012), mask(ell(hm, (0.085, 0.090, -0.112), (0.135, 0.095, 0.068)), .02)]))
    c = mix(c, white, 0.42 * mask(ell(hm, (0.122, 0.060, 0.070), (0.05, 0.021, 0.013), rx=4), .008))
    q = ear_space(hm); e, s = ear(q)
    c = mix(c, lin(PINK) * .55 + white * .45, (1 - sm(-.004, .012, s)) * sm(.000, .022, q[:, 2]) * (q[:, 0] > -0.004) * (1 - sm(.003, .014, e)))
    c = face_lines(c, h, hm, dark)
    return mix(b, c, in_head)


def paint_black_tan(P):
    """A real black and tan Shiba (from the owner's photos): black almost everywhere. Light color
    only on the sides of the muzzle, the edge of the cheeks, the throat, two patches on the chest,
    and the lower legs, which are tan."""
    black, soft, cream, tan, dark = lin(COAT), lin(LIGHT), lin(WHITE), lin(B["TAN"]), lin(DARK)
    m = mir(P); h = hs(P); hm = mir(h); Z, BL, G = DROP, SHORT, GIRTH; nz = noise(P, 24, 3) * 0.008
    mix = lambda c, to, w: c * (1 - w[:, None]) + to * w[:, None]
    into = lambda d, s: 1 - sm(-s, s, d + nz)
    in_head = 1 - sm(-.03, .03, head(h) * HEAD - body(P)); base = np.tile(black, (len(P), 1))
    # body
    b = mix(np.tile(soft, (len(P), 1)), black, sm(0.36 + Z, 0.60 + Z, P[:, 2]))
    front = P[:, 0] > 0; inner = (0.110 * G - m[:, 1])                                    # inside of the legs is lighter higher up
    leg = P[:, 2] - np.where(front, 0.175 + .35 * TALL + 1.3 * np.maximum(inner, 0), 0.115 + .4 * TALL + 1.6 * np.maximum(inner, 0) + .5 * np.maximum(P[:, 0] + .40, 0))
    leg = np.where((P[:, 2] < 0.30 + Z) & (np.minimum(front_leg(m), back_leg(m)) < trunk(P) + .012), leg, 9); b = mix(b, tan, into(leg, .030)); b = mix(b, cream, .55 * into(P[:, 2] - 0.055, .035))
    patch = ell(m, (0.425, 0.078, 0.435 + Z), (0.080, 0.050, 0.030), rx=-24); b = mix(b, tan, into(patch - .010, .018)); b = mix(b, cream, .8 * into(patch, .014))
    under = ell(m, (-0.560 - BL, 0.030, 0.40 + Z), (0.07, 0.050, 0.110)); b = mix(b, tan, .9 * into(under, .022))
    curl = np.hypot(P[:, 0] - CURL_AT[0], P[:, 2] - CURL_AT[1]); inside = np.where(tail(P) < 0.02, np.maximum(curl - 0.078, 0.060 - trunk(P)), 9)
    b = mix(b, tan, .9 * into(inside - .014, .020)); b = mix(b, cream, .8 * into(inside, .016))
    bib = ell(P, (0.440, 0, 0.640 + Z), (0.120, 0.082, 0.085), ry=-35); b = mix(b, tan, into(bib - .010, .020)); b = mix(b, cream, .85 * into(bib, .018))
    # head
    # One light band runs from the muzzle under the black mask to the edge of the cheeks, where it climbs a little.
    y = hm[:, 1]; top = -0.062 + 0.050 * sm(0.112, 0.160, y) + 0.026 * sm(0.115, 0.165, h[:, 0]) * sm(0.016, 0.040, y)
    band = ss(h[:, 2] - top, (h[:, 0] + 0.004 - .55 * (h[:, 2] + 0.10)) * .8, 0.07)          # rounded toward the ear
    muzzle = np.maximum(ell(hm, (0.170, 0.050, -0.050), (0.075, 0.044, 0.046)), 0.021 - y - 3 * np.maximum(-h[:, 2] - .012, 0))
    light = np.minimum(band, muzzle); c = mix(base, tan, into(light, .012))
    c = mix(c, cream, .92 * into(np.minimum(h[:, 2] - top + .036, ell(h, (0.195, 0, -0.082), (0.075, 0.070, 0.026))), .020) * into(light, .012))
    c = mix(c, lin("DBA868"), .95 * (1 - sm(-.005, .005, ell(hm, (0.120, 0.050, 0.062), (0.05, 0.0165, 0.0125), rx=14))))
    q = ear_space(hm); e, s = ear(q)
    c = mix(c, lin("CFA07C"), (1 - sm(-.004, .012, s)) * sm(.000, .022, q[:, 2]) * (q[:, 0] > -0.004) * (1 - sm(.003, .014, e)))
    return mix(b, face_lines(c, h, hm, dark), in_head)

def paint_golden(P):
    """Warm gold, deeper on the back and ears, pale on the chest, belly, tail and leg feathers."""
    coat, light, deep, cream, dark = lin(COAT), lin(LIGHT), lin(B["DEEP_COAT"]), lin(WHITE), lin(DARK)
    m = mir(P); h = hs(P); hm = mir(h); Z, G = DROP, GIRTH; nz = noise(P, 14, 3)
    mix = lambda c, to, w: c * (1 - w[:, None]) + to * w[:, None]
    in_head = 1 - sm(-.03, .03, head(h) * HEAD - body(P));
    up = sm(0.34 + Z, 0.66 + Z, P[:, 2] + .03 * nz); b = mix(np.tile(light, (len(P), 1)), coat, up); b = mix(b, deep, .35 * sm(0.60 + Z, 0.74 + Z, P[:, 2]))
    front = 1 - sm(-.03, .05, ell(P, (0.43, 0, 0.46 + Z), (0.15, 0.150, 0.26), ry=-16) + .02 * nz); b = mix(b, cream, .75 * front)
    f = 1 - sm(-.010, .030, feathers(P, m) - trunk(P)); b = mix(b, cream, .55 * f * (P[:, 2] < 0.42 + Z))
    t = 1 - sm(-.02, .03, tail(P)); line = np.interp(-P[:, 0], -PLUME[:, 0], PLUME[:, 1]); b = mix(b, cream, .70 * t * (1 - sm(-.05, .02, P[:, 2] - line)) * (P[:, 0] < PLUME[0][0]))
    b = mix(b, light, .6 * (1 - sm(0.03, 0.12, P[:, 2])))
    c = np.tile(coat, (len(P), 1)); c = mix(c, light, .75 * (1 - sm(-.020, .030, ell(h, (0.200, 0, -0.050), (0.120, 0.090, 0.070)))))
    c = mix(c, light, .60 * (1 - sm(-.02, .04, ell(hm, (0.060, 0.080, -0.120), (0.140, 0.090, 0.060))))); c = mix(c, light, .45 * (1 - sm(-.01, .02, ell(hm, (0.120, 0.050, 0.060), (0.05, 0.030, 0.018)))))
    q = ear_space(hm); e, _ = ear(q); ear_ = (1 - sm(.004, .020, e)) * sm(-.02, .03, q[:, 2]); c = mix(c, deep, .75 * ear_)
    return mix(b, face_lines(c, h, hm, dark), in_head)

PAINTS = dict(corgi=paint_corgi, black_tan=paint_black_tan, golden=paint_golden)

# --- Bones: name -> (parent, position). All back leg bones hang from the hips, so one can be
# squashed without squashing the next (the app passes sizes on from parent to child).
def _leg(side):
    y = PAW_Y * side; s = "L" if side > 0 else "R"
    return {f"FrontUpper.{s}": ("Chest", (0.235, y, 0.345 + TALL)), f"FrontLower.{s}": (f"FrontUpper.{s}", (0.215, y, 0.195 + .35 * TALL)),
            f"FrontPaw.{s}": (f"FrontLower.{s}", (0.268, y, 0.050)),
            f"BackUpper.{s}": ("Hips", (-0.345, y, 0.335 + TALL)), f"BackLower.{s}": ("Hips", (-0.335, y, 0.215 + .6 * TALL)),
            f"BackHock.{s}": ("Hips", (-0.462, y, 0.131 + .4 * TALL)), f"BackPaw.{s}": ("Hips", (-0.445, y, 0.050))}

def _h(x, y, z): return tuple(float(v) for v in from_head(x, y, z))
_side = lambda v, s: (v[0], v[1] * s, v[2])
BONES = {
    "Root": (None, (0, 0, 0)), "Body": ("Root", (-0.05, 0, 0.40 + TALL)), "Hips": ("Body", (-0.30, 0, 0.40 + TALL)),
    "Chest": ("Body", (0.10, 0, 0.40 + TALL)), "Belly": ("Body", (-0.07, 0, 0.30 + TALL)), "Neck": ("Chest", (0.23, 0, 0.52 + TALL)),
    "Head": ("Neck", _h(-0.075, 0, -0.055)), "Jaw": ("Head", _h(0.045, 0, -0.095)),
    "Tongue1": ("Jaw", _h(0.105, 0, -0.095)), "Tongue2": ("Tongue1", _h(MUZZLE_TIP + 0.028, 0, -0.092)),
    **{f"Ear.{n}": ("Head", _h(*_side(EAR_AT, s))) for n, s in (("L", 1), ("R", -1))},
    **{f"LidTop.{n}": ("Head", _h(*_side(EYE_AT, s))) for n, s in (("L", 1), ("R", -1))},
    **{f"LidLow.{n}": ("Head", _h(*_side(EYE_AT, s))) for n, s in (("L", 1), ("R", -1))},
    "Tail": ("Hips", TAIL_ROOT), **({"Tail2": ("Tail", (PLUME[2][0], 0, PLUME[2][1]))} if B["TAIL"] == "plume" else {}), **_leg(1), **_leg(-1),
}
NAMES = list(BONES); PARENTS = [NAMES.index(BONES[n][0]) if BONES[n][0] else -1 for n in NAMES]
REST = np.array([BONES[n][1] for n in NAMES], dtype=np.float64)

def body_weights(P):
    """Bone weights for the skin, before smoothing (points x bones), jaw and ears left out."""
    W = np.zeros((len(P), len(NAMES))); m = mir(P); at = lambda n: NAMES.index(n)
    x, z, low = P[:, 0], P[:, 2] - TALL, P[:, 2]
    s = x + 0.25 * (z - 0.4)
    hips = 1 - sm(-0.32, -0.04, s); chest = sm(-0.02, 0.24, s)
    neck_ = sm(0.02, 0.20, (x - 0.23) * 0.5 + (z - 0.52) * 0.87) * chest
    W[:, at("Hips")] = hips; W[:, at("Chest")] = chest * (1 - neck_); W[:, at("Neck")] = neck_
    W[:, at("Body")] = np.maximum(1 - hips - chest, 0)
    belly = 0.65 * (1 - sm(0.20, 0.36, z)) * (1 - sm(0.20, 0.36, np.abs(x + 0.07)))
    W *= (1 - belly)[:, None]; W[:, at("Belly")] = belly
    t = 1 - sm(-0.02, 0.05, tail(P) - trunk(P)); W *= (1 - t)[:, None]; W[:, at("Tail")] = t
    if B["TAIL"] == "plume": tip = sm(PLUME[1][0] - .03, PLUME[3][0], -P[:, 0] * -1) ; W[:, at("Tail2")] = t * tip; W[:, at("Tail")] = t * (1 - tip)
    tr = trunk(P)
    for name, leg, bulk in (("Front", front_leg, shoulder), ("Back", back_leg, thigh)):
        d = leg(m); w = sm(-0.030, 0.035, tr - d)                                      # the leg itself
        soft = 0.45 * (1 - sm(-0.02, 0.06, bulk(m))) * (1 - w)                         # shoulder or thigh
        for side, sgn in (("L", 1), ("R", -1)):
            on = (P[:, 1] * sgn > 0).astype(float); a, b = w * on, soft * on
            W *= (1 - a - b)[:, None]
            paw = 1 - sm(0.045, 0.090, low)
            if name == "Front":
                up = sm(0.15, 0.23, low - .35 * TALL)
                parts = {"Upper": up, "Lower": (1 - up) * (1 - paw), "Paw": (1 - up) * paw}
            else:
                up = sm(0.17, 0.24, low - .6 * TALL); mid = sm(0.105, 0.155, low - .4 * TALL)
                parts = {"Upper": up, "Lower": (1 - up) * mid, "Hock": (1 - up) * (1 - mid) * (1 - paw), "Paw": (1 - up) * (1 - mid) * paw}
            for part, v in parts.items(): W[:, at(f"{name}{part}.{side}")] += a * v
            W[:, at(f"{name}Upper.{side}")] += b
    h = sm(-0.06, 0.07, body(P) - head(hs(P)) * HEAD)
    W *= (1 - h)[:, None]; W[:, at("Head")] = h
    return W / W.sum(1, keepdims=True)

def face_weights(P, W):
    """Moves part of the head's weight to the ears and the jaw."""
    at = lambda n: NAMES.index(n); h = hs(P); hm = mir(h); H = W[:, at("Head")].copy()
    q = ear_space(hm); e, _ = ear(q)
    w = sm(0.000, 0.060, q[:, 2]) * (1 - (sm(0.004, 0.014, e) if B.get("EAR_DROP") else sm(0.010, 0.030, e)))
    for n, s in (("L", 1), ("R", -1)): W[:, at(f"Ear.{n}")] = H * w * (h[:, 1] * s > 0)
    _, xr, mid = mouth(h)
    side = 1 - sm(0.070, 0.105, np.abs(h[:, 1])); front = sm(0.030, 0.105, h[:, 0])
    j = (mid < 0) * side * front * (h[:, 2] < -0.04)
    W[:, at("Jaw")] = H * j
    W[:, at("Head")] = H - W[:, at("Ear.L")] - W[:, at("Ear.R")] - W[:, at("Jaw")]
    return W
