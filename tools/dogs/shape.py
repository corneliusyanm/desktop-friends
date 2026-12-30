"""A dog's body as math: signed distance functions ("how far is this point from the skin"),
its paint, and which bone moves which part. No Blender in here, only numpy.

Space: x forward, y to its left, z up. The dog stands on z = 0 and is about 1.1 units tall.
Head parts live in their own "head space" (origin in the middle of the skull), see `hs`.
"""
import math
import os
import numpy as np
from anatomy import smoothline
from breeds import BREEDS

F = np.float32

DOG = os.environ.get("DOG", "corgi")
B = BREEDS[DOG]
DROP, SHORT, GIRTH, LEGS, HEAD, JOWLS, MUZZLE, EARS, EYES, NOSE_SIZE = (
    B[k] for k in "DROP SHORT GIRTH LEGS HEAD JOWLS MUZZLE EARS EYES NOSE_SIZE".split())
COAT, LIGHT, WHITE = B["COAT"], B["LIGHT"], B["WHITE"]
PAWS, DEEP = B["PAWS"], B["DEEP"]
LIPS = B.get("LIPS", 0.0066)        # width of the line between the closed lips (the jaw bone opens the mouth)
TALL = DROP + 0.060  # how much taller than the Corgi, whose bones the numbers below were made for

PINK, DARK, LIP, MOUTH, DEEP_MOUTH = "E3A999", "2E1C16", "4A2E25", "7A3A40", "321C20"
IRIS, PUPIL, NOSE_COLOR, TONGUE = B.get("IRIS", "3A2013"), "080404", "2A1F1D", "D97F8A"

HEAD_AT = np.array([B["HEAD_X"], 0, B["HEAD_Z"] + DROP], F)
EYE_AT = (0.117, 0.069, 0.020)
LID_UP, LID_LOW = 0.0228, 0.0186
MOUTH_BACK, MOUTH_WIDE = 0.092, 0.088
MUZZLE_TIP = 0.150 + 0.115 * MUZZLE
NOSE_AT, NOSE_R = (MUZZLE_TIP + 0.026, 0, -0.022), tuple(v * NOSE_SIZE for v in (0.0232, 0.0370, 0.0259))
TONGUE_BEND = MUZZLE_TIP + 0.030      # where the tip's own bone takes over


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
    if B["TAIL"] == "nub": d = su(d, ell(m, (-0.440 - BL, 0.100 * G, 0.478 + Z), (0.168, 0.116 * G, 0.166), ry=14), 0.030)   # two round glutes with a soft crease
    d = su(d, thigh(m), 0.07)
    if B["TAIL"] == "nub": d = su(d, ell(m, (-0.522, 0.090, 0.42 + Z), (0.099, 0.092, 0.138), ry=-8), 0.036)   # fluffy pants
    else: d = su(d, ell(m, (-0.440, 0.070, 0.40 + Z), (0.100, 0.075, 0.160), ry=-6), 0.10)
    d = su(d, shoulder(m), 0.06)
    for a, b, r in (((0.40, 0.045, 0.42), (0.455, 0.040, 0.335), .050), ((0.36, 0.115, 0.44), (0.390, 0.135, 0.350), .045),
                    ((0.43, 0.0, 0.50), (0.505, 0.0, 0.435), .050), ((-0.52 - BL, 0.085, 0.36), (-0.590 - BL, 0.100, 0.285), .045),
                    ((-0.55 - BL, 0.055, 0.42), (-0.640 - BL, 0.065, 0.360), .045))[:5 if B["TAIL"] == "nub" else 0]:   # soft tufts
        b = tuple(x + (y - x) * .72 for x, y in zip(a, b))
        d = su(d, cap(m, (a[0], a[1], a[2] + Z), (b[0], b[1], b[2] + Z), r * 1.08, .020), 0.050)
    return d

def thigh(m): return ell(m, (-0.37, 0.105 * GIRTH, 0.405 + DROP), (0.158, 0.108, 0.186), ry=12)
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

def inside(h):
    """How deep a point lies behind the lips (0 on the outside of the head)."""
    _, xr, mid = mouth(h); return np.maximum(-head(h, cut_mouth=False), 0) * (np.abs(mid) < .090) * (xr > -.02) * (np.abs(h[..., 1]) < MOUTH_WIDE + .006)

def in_mouth(P):
    """True for points on the lips and inside the mouth (drawn without edge light)."""
    h = hs(P); g, xr, _ = mouth(h)
    return (inside(h) > .003) | ((g < .006) & (xr > 0) & (np.abs(h[:, 1]) < MOUTH_WIDE))

def is_nose(P): return nose(hs(P), 1.05) < .002
def nose_edge(h): return nose(h, 1.05)
def blaze(h):
    """The white line on the forehead, narrower toward the top."""
    return np.maximum(np.abs(h[:, 1]) - np.interp(h[:, 2], [-.03, .02, .06, .090, .108], [.040, .0245, .0190, .0135, .001]), .05 - h[:, 0]) + .0018 * noise(h, 40, 7)
def fine_detail(h):
    """Where the mesh needs more triangles (0...1.5): the line under the nose, the edge of the blaze and the ears."""
    q = ear_space(mir(h)); e, _ = ear(q); under = (1 - sm(.004, .010, np.abs(h[:, 1]))) * (h[:, 0] > MUZZLE_TIP) * (np.abs(h[:, 2] + .062) < .035)
    return np.maximum(np.maximum(1.5 * under, 1.2 * (1 - sm(.007, .013, np.abs(blaze(h)))) * (h[:, 2] > -.01)), .7 * (1 - sm(.002, .010, np.abs(e))) * sm(.04, .07, q[:, 2]))
def gloss(P): return .25 * is_nose(P) * sm(.0, .004, nostril(mir(hs(P)), 1.08))

def hair_length(P):
    """How strongly the shader draws the combed hair, per point: most on the neck, chest and bottom, little on the face and feet."""
    h = hs(P); face = 1 - sm(-.03, .05, head(h) * HEAD - body(P)); e, _ = ear(ear_space(mir(h))); ears = 1 - sm(.004, .030, e)
    long = .75 + .45 * sm(.18, .38, P[:, 0]) + .35 * sm(.36, .52, -P[:, 0])
    return B["HAIR"] * long * (1 - .70 * face * (1 - .6 * ears)) * (.30 + .70 * sm(.10, .26, P[:, 2]))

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
    w = 0.079 * B["EAR_WIDE"] * (1 - t**B["EAR_POINT"])**0.55 * (0.98 + 0.25 * t * (1 - t)) + 0.004; dp = 0.034 * (1 - 0.50 * t) * np.sqrt(np.clip(1 - ((t - .80) / .20)**2 * (t > .80), .02, 1))      # thin, round tip
    if B.get("EAR_DROP"): w = w * (.50 + .50 * sm(-.05, .42, t))                                          # narrow where it joins the head
    x = q[..., 0] + 0.35 * q[..., 1]**2 / 0.08 * 0.5
    e = (np.sqrt((q[..., 1] / w)**2 + (x / dp)**2) - 1) * np.minimum(w, dp) * 0.9
    e = np.maximum(np.maximum(e, q[..., 2] - L), -q[..., 2] - (0.004 if B.get("EAR_DROP") else 0.06))
    s = np.sqrt((q[..., 1] / (w * 0.70 + 1e-3))**2 + ((x - 0.034) / 0.026)**2 + ((q[..., 2] - 0.078) / 0.092)**2) - 1
    return e, np.maximum(s * 0.024, 0.010 - q[..., 2])

def smile_z(p): return -0.092 + 4.2 * np.maximum(np.abs(p[..., 1]) - 0.018, 0)**1.75
def mouth(p):
    """(distance to the open mouth, how far in front of the mouth corners, height above its middle).
    Two soft curves that meet in a small peak under the nose."""
    xr = p[..., 0] - MOUTH_BACK; y = np.abs(p[..., 1])
    op = LIPS * sm(-0.006, 0.020, xr) * np.maximum(1 - (y / MOUTH_WIDE)**4, 0)**.4
    bow = (.0036 * np.exp(-(y / .014)**2) - .0010 * np.exp(-((y - .036) / .018)**2)) * sm(.125, .165, p[..., 0])
    mid = p[..., 2] - smile_z(p) - bow + op * 0.5
    return np.abs(mid) - op * 0.5, xr, mid

GAZE = np.array([1, .46, .06]) / np.linalg.norm([1, .46, .06])
GAZE_SIDE = np.cross([0, 0, 1], GAZE); GAZE_SIDE /= np.linalg.norm(GAZE_SIDE)
GAZE_UP = np.cross(GAZE, GAZE_SIDE)
def lid_size(up, side):
    """Radius of a lid along its height (`up` in degrees, the edge is at -50). Its middle stands a little
    outside the rim, so a shut eye shows no ring; the edge stays low, so an open lid hides under the brow."""
    return (.0362 if side > 0 else .0368) + .0018 * sm(-44, -32, up) * (1 - sm(20, 50, up))
EYE_TILT = B.get("EYE_TILT", .10)
EYE_SHAPE = (0.0306, .70)              # half width of the opening, and how full its curve is
def eye_opening(m):
    q = (m - A(*EYE_AT)) / F(EYES)
    a, u = q @ A(*GAZE), q @ A(*GAZE_SIDE); v = q @ A(*GAZE_UP) - B.get("EYE_TILT", 0.10) * u
    k = 1 - (u / 0.0306)**2; k = np.where(k > 0, np.abs(k)**.70, np.maximum(k, -1.5))                    # soft almond
    return np.maximum(v - LID_UP * k, -LID_LOW * k - v) * 0.75 * F(EYES), a * F(EYES)

def nostril(m, grow=1.0): c, r = NOSE_AT, NOSE_R; return ell(m, (c[0] + r[0] * .90, r[1] * .50, c[2] - r[2] * .12), [v * grow for v in (r[0] * .42, r[1] * .23, r[2] * .24)])
def nose(h, grow=1.0):
    """A rounded triangle, wider at the top, with two nostrils."""
    c, r = NOSE_AT, NOSE_R; q = h.copy(); q[..., 1] = q[..., 1] * (1 - .20 * np.clip((h[..., 2] - c[2]) / r[2], -1, 1)); d = ell(q, c, [v * grow for v in r])
    return d if grow != 1.0 else ss(d, nostril(mir(h)), .004)

def head(p, cut_mouth=True, cut_eyes=True):
    m = mir(p)
    d = ell(p, (-0.015, 0, 0.010), (0.158, 0.170, 0.100))                              # flat skull, the widest part of the face
    d = su(d, ell(m, (0.045, 0.050, 0.030), (0.090, 0.066, 0.062)), 0.05)              # forehead
    d = su(d, ell(m, (-0.005, 0.082, -0.052), (0.110, 0.068, 0.066)), 0.07)            # cheeks, narrower than the skull: a soft wedge
    d = su(d, ell(m, (0.098, 0.070, -0.034), (0.048, 0.034, 0.030)), 0.035)            # smiling cheeks
    d = su(d, cap(p, (0.095, 0, -0.042), (MUZZLE_TIP, 0, -0.050), 0.078, 0.053, flat=0.90), 0.065)
    d = su(d, ell(m, (0.135 + 0.105 * MUZZLE, 0.034, -0.066), (0.050, 0.042, 0.034)), 0.03)
    e, s = ear(ear_space(m))
    d = ss(su(d, e * F(EARS), 0.04), s * F(EARS), 0.014)
    d = su(d, ln(m - A(*EYE_AT)) - 0.0362 * EYES, 0.020)                               # eyelids
    if cut_eyes: o, a = eye_opening(m); d = ss(d, np.maximum(o, -a), 0.002)
    d = su(d, cap(p, (0.030, 0, -0.108), (MUZZLE_TIP - 0.016, 0, -0.096), 0.062, 0.036, flat=0.68), 0.045)   # lower jaw, reaches under the nose
    d = su(d, ell(p, (0.010, 0, -0.103), (0.116, 0.096, 0.052)), 0.080)                 # full throat, no folds
    d = su(d, nose(p), .006)
    if not cut_mouth: return d
    g, xr, _ = mouth(p)
    d = ss(d, np.maximum(np.maximum(g, -xr * 0.6), np.abs(p[..., 1]) - MOUTH_WIDE), 0.004)
    return ss(d, ell(p, (0.130, 0, -0.090), (0.055, 0.052, 0.020)), 0.006)             # hollow behind the lips, seen when open

def skin(p):
    d = su(body(p), head(hs(p)) * F(HEAD), 0.045)
    if B.get("FUR"): return d + strands(p)
    far = sm(.0, .10, head(hs(p)) * HEAD); return d + 0.0014 * far * noise(p * A(0.45, 1, 1), 44, 1)       # a hint of uneven fur, not on the face

def tongue(p):
    """One smooth strip that lies on the lower jaw, bends over the lip and ends in a half circle."""
    q = hs(p); b = MUZZLE_TIP + 0.012; end = -0.140; w = q * A(1, .24, 1)
    drop = np.clip((end + .036 - q[..., 2]) / .036, 0, .97) * (q[..., 0] > b - .01); w[..., 1] /= np.sqrt(1 - drop**2)
    P_ = smoothline([(.092, 0, -.088), (b - .045, 0, -.086), (b - .012, 0, -.083), (b + .008, 0, -.083), (b + .021, 0, -.092), (b + .026, 0, -.112), (b + .025, 0, end + .0085)], 4); t = None
    for u, v in zip(P_, P_[1:]): c = cap(w, u, v, .0088, .0088); t = c if t is None else su(t, c, .0015)
    return (t + .0030 * np.exp(-(q[..., 1] / .007)**2) * sm(-.134, -.106, q[..., 2])) * F(HEAD)
TONGUE_BOX = (from_head(MUZZLE_TIP, 0, -.12), (-.13, -.07, -.09), (.09, .07, .10))


# --- Paint (linear RGB per point)
def lin(h):
    c = np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])
    return np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055)**2.4)

def face_lines(c, h, hm, dark):
    mix = lambda c, to, w: c * (1 - w[:, None]) + to * w[:, None]
    o, a = eye_opening(hm); at_eye = (a > 0) * (ln(hm - A(*EYE_AT)) < .05); c = mix(c, lin(B["DEEP_COAT"]), .35 * (1 - sm(.0005, .0045, o)) * at_eye); c = mix(c, dark, sm(-.0004, .0008, -head(h, cut_mouth=False, cut_eyes=False)) * at_eye * (1 - sm(.0000, .0012, o)))
    g, xr, mid = mouth(h); y = np.abs(h[:, 1]); near = (xr > -.02) * (y < MOUTH_WIDE + .006); deep = inside(h)
    c = mix(c, lin(LIP), (1 - sm(.0006, .0036, g)) * sm(-.010, .012, xr) * (1 - sm(MOUTH_WIDE - .002, MOUTH_WIDE + .006, y)))
    c = mix(c, lin(LIP), .75 * (1 - sm(.0008, .0036, y)) * (h[:, 0] > MUZZLE_TIP) * (h[:, 2] < NOSE_AT[2]) * sm(.012, .026, mid) * (deep < .003))      # a short line under the nose, fading toward the lips
    c = mix(c, lin(LIP), sm(.0010, .0032, deep)); c = mix(c, lin(MOUTH), sm(.0045, .010, deep)); c = mix(c, lin(DEEP_MOUTH), sm(.010, .034, deep))
    c = mix(c, lin(NOSE_COLOR), 1 - sm(-.001, .0035, nose(h, 1.05)))
    return mix(c, lin("0B0808"), 1 - sm(.0, .004, nostril(hm, 1.08)))

def streaks(P, seed, lean=(-.42, -.90), across=80, along=9):
    """Soft tone changes that run the way the hair lies, about -1...1."""
    a, b = lean; q = np.stack([(P[:, 0] * a + P[:, 2] * b) * along, (P[:, 0] * -b + P[:, 2] * a) * across, np.abs(P[:, 1]) * across * .8], -1).astype(F); r = np.random.RandomState(seed); o = 0
    for k in range(9): o = o + np.sin(q @ A(*(r.normal(size=3) * (.6 + .12 * k))) + r.uniform(0, 6.3))
    return np.clip(o / 4.2, -1, 1)

def paint(P, eyes=True):
    """Red back fading to cream flanks, white collar, chest, socks, bottom, muzzle and blaze."""
    coat, light, deep, white, dark = lin(COAT), lin(LIGHT), lin(B["DEEP_COAT"]), lin(WHITE), lin(DARK)
    m = mir(P); h = hs(P); hm = mir(h); Z, BL = DROP, SHORT; x, z = P[:, 0], P[:, 2]
    on_top = sm(.50, .62, z); st = streaks(P, 4) * (1 - on_top) + .6 * streaks(P, 5, (-1, -.10), 70, 6) * on_top; fine = streaks(P, 6, (-.25, -.97)); rough = noise(P, 22, 3) * .010 + .013 * fine                # uneven edges that follow the hair
    mask = lambda d, s=.020: 1 - sm(-s, s, d + rough)
    mix = lambda c, to, w: c * (1 - w[:, None]) + to * w[:, None]
    in_head = 1 - sm(-.03, .03, head(h) * HEAD - body(P))
    crease = .20 * np.exp(-(P[:, 1] / .014)**2) * sm(.50, .56, -x) * sm(.25, .33, z) * (1 - sm(.44, .52, z))      # a soft shadow between the glutes
    # body
    b = mix(np.tile(light, (len(P), 1)), coat, sm(.36 + Z, .66 + Z, z + .022 * st)); b = mix(b, deep, .42 * sm(.58 + Z, .74 + Z, z + .025 * st))
    b = mix(b, deep, .07 * np.maximum(st, 0)); b = mix(b, white, .06 * np.maximum(-st, 0))
    collar = ss(0.315 - (x + 0.42 * (z - Z - 0.50)), -((z - Z - 0.615) - 1.25 * (x - 0.30)), 0.10)
    parts = [ell(P, (0.43, 0, 0.50 + Z), (0.19, 0.175, 0.34), ry=-20), z - (0.215 + Z * .7) - .10 * np.maximum(.10 - m[:, 1], 0), ell(P, (-0.05, 0, 0.27 + Z), (0.62, 0.125, 0.09)), collar,
             ell(m, (-0.605 - BL, 0.052, 0.39 + Z), (0.105, 0.104, 0.168))]
    d = np.minimum.reduce(parts); b = mix(b, light, .55 * mask(d - .022, .030)); b = mix(b, white, mask(d)); b = mix(b, light, .13 * np.maximum(fine, 0) * mask(d)); b = b * (1 - crease)[:, None]
    # head
    hr = streaks(h, 8, (-.80, -.60), 60, 8); rough = noise(P, 26, 5) * .004 + .003 * hr
    c = mix(np.tile(coat, (len(P), 1)), light, .85 * sm(.00, -.12, h[:, 2])); c = mix(c, deep, .22 * sm(.03, .11, h[:, 2]) + .10 * np.maximum(hr, 0)); c = mix(c, light, .08 * np.maximum(-hr, 0))
    d = np.minimum.reduce([ell(h, (0.160, 0, -0.145), (0.150, 0.110, 0.075)), ell(h, (0.245, 0, -0.080), (0.165, 0.108, 0.078)), ell(hm, (0.085, 0.090, -0.112), (0.135, 0.095, 0.068))])
    c = mix(c, light, .60 * mask(d - .016, .022)); c = mix(c, white, np.maximum(mask(d, .015), 1 - sm(-.009, .009, blaze(h))))
    c = mix(c, light, .22 * (1 - sm(.030, .060, ln(hm - A(*EYE_AT)))))                                                  # a little lighter around the eyes
    c = mix(c, light, 0.50 * mask(ell(hm, (0.122, 0.060, 0.066), (0.05, 0.020, 0.012), rx=8), .010))                     # faint brows
    q = ear_space(hm); e, s = ear(q); on = 1 - sm(.003, .014, e); c = mix(c, deep, .30 * on * sm(.03, .15, q[:, 2]))
    hollow = (1 - sm(-.006, .012, s)) * sm(.000, .030, q[:, 2]) * (q[:, 0] > -0.004) * on; c = mix(c, lin(PINK) * .50 + white * .50, hollow); c = mix(c, white, .45 * hollow * np.clip(1 - q[:, 2] / .07 + .4 * hr, 0, 1))
    return mix(b, face_lines(c, h, hm, dark) if eyes else c, in_head)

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
    **({f"Rim.{n}": ("Head", _h(*_side(EYE_AT, s))) for n, s in (("L", 1), ("R", -1))} if "IRIS_LIGHT" in B else {}),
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
    side = 1 - sm(0.058, 0.090, np.abs(h[:, 1])); front = sm(0.085, 0.135, h[:, 0])
    j = (mid < 0) * side * front * (h[:, 2] < -0.04)
    W[:, at("Jaw")] = H * j
    W[:, at("Head")] = H - W[:, at("Ear.L")] - W[:, at("Ear.R")] - W[:, at("Jaw")]
    return W
