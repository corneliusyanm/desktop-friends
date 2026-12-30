"""Dogs built from real proportions. Unit: height at the shoulders = 1. x forward, y left, z up.

The body and head are drawn as outlines: for each x a top line, a bottom line and a half width
(`Loft`). Legs, neck and tail are chains of tapered sticks. Parts are joined with little blending,
so joints and corners stay visible. (The Corgi keeps its own older builder in shape.py.)
"""
import os
import numpy as np
F = np.float32
def A(*a): return np.array(a, dtype=F)
def ln(p): return np.sqrt((p * p).sum(-1))
def sm(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)
def su(a, b, k):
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
    back=[(-.390, .105, .740), (-.305, .112, .440), (-.470, .108, .225), (-.458, .108, .060)], back_r=[.160, .122, .062, .052],
    thigh=((-.378, .088, .625), (.176, .106, .262), .24),
    paw=(.098, .065, .052), front_paw=.260, back_paw=-.425,
    tail=[(-.500, 0, .900), (-.585, 0, 1.000), (-.565, .020, 1.115), (-.450, .045, 1.175), (-.325, .070, 1.140), (-.295, .085, 1.080), (-.345, .100, 1.045)], tail_r=[.070, .090, .105, .105, .085, .055, .022],
    nose=((.509, 0, .012), (.031, .051, .034)))

GOLDEN = dict(
    body=[(-.590, .800, .760, .020, 2.0), (-.560, .880, .680, .085, 2.0), (-.480, .945, .610, .140, 2.1), (-.350, .975, .535, .168, 2.2), (-.200, .980, .515, .164, 2.2), (-.030, .982, .505, .172, 2.2),
          (.130, .990, .485, .188, 2.2), (.270, 1.000, .465, .198, 2.2), (.390, .985, .470, .200, 2.1), (.505, .930, .510, .170, 2.0), (.562, .870, .575, .118, 2.0), (.585, .800, .660, .055, 2.0)],
    neck=[(.300, .800), (.430, .940), (.550, 1.080), (.640, 1.180)], neck_r=[.240, .220, .182, .150], neck_flat=1.08,
    head_at=(.520, 1.225), head_tilt=-.05,
    head=[(.000, .040, -.050, .040, 2.0), (.035, .112, -.100, .105, 2.1), (.100, .168, -.150, .172, 2.2), (.180, .194, -.178, .204, 2.2), (.250, .184, -.176, .196, 2.2), (.305, .146, -.162, .162, 2.3),
          (.350, .094, -.150, .122, 2.5), (.420, .084, -.136, .106, 2.6), (.485, .078, -.120, .098, 2.5), (.528, .054, -.095, .078, 2.2), (.546, .000, -.040, .014, 2.0)],
    face=dict(pads=((.478, .050, -.030), (.058, .058, .046)), brow=((.262, .078, .112), (.050, .046, .026)), cheek=((.215, .136, -.040), (.090, .070, .075)), groove=.007, chin=.05, taper=.26),
    ear=dict(kind="down", at=(.105, .124, .104), tip=(.170, .221, -.176), base=.106, thick=.021, turn=.42,           # `path`: a separate part, so it can swing without pulling the cheek along
             path=[(.100, .098, .106), (.106, .154, .098), (.122, .202, .050), (.142, .226, -.026), (.158, .231, -.104), (.170, .221, -.176)]),
    front=[(.270, .128, .720), (.225, .126, .510), (.240, .120, .175), (.255, .120, .060)], front_r=[.132, .110, .078, .062],
    back=[(-.395, .115, .740), (-.374, .122, .440), (-.440, .118, .225), (-.428, .118, .060)], back_r=[.172, .146, .097, .067],
    thigh=((-.408, .098, .580), (.184, .120, .305), .05),
    paw=(.098, .075, .052), front_paw=.285, back_paw=-.402,
    tail=[(-.540, 0, .915), (-.655, 0, .850), (-.755, 0, .700), (-.835, 0, .545), (-.935, 0, .455)], tail_r=[.068, .062, .053, .042, .014],
    feather=[(-.640, .045), (-.700, .072), (-.765, .088), (-.830, .078), (-.890, .045)], feather_out=(-.055, -.012),
    nose=((.533, 0, .020), (.038, .068, .044)))
DOGS = dict(shiba=SHIBA, golden=GOLDEN)

class Dog:
    def __init__(self, d): self.d = d; self.body_, self.head_ = Loft(d["body"]), Loft(d["head"])
    def to_head(self, p):
        x, z = self.d["head_at"]; q = p - A(x, 0, z); s, c = np.sin(self.d["head_tilt"]), np.cos(self.d["head_tilt"])
        return np.stack([q[..., 0] * c + q[..., 2] * s, q[..., 1], -q[..., 0] * s + q[..., 2] * c], -1)
    def ear(self, h):
        e = self.d["ear"]
        if "path" in e: return self.leaf(h)[0]
        a, b = A(*e["at"]), A(*e["tip"]); L = ln(b - a); u = (b - a) / L; up = e["kind"] == "up"
        face = np.array([.86, .50, 0.]) if up else np.array([.12, .99, .10])                    # the way the broad side looks
        face = face - u * (face @ u); face /= np.linalg.norm(face); wide = np.cross(face, u)
        q = h - a; t = (q @ A(*u)) / L; T = np.clip(t, 0, 1); s, o = q @ A(*wide), q @ A(*face)
        if up: w = e["base"] * (1 - T)**.85 * (1 + .10 * np.sin(np.pi * T)) + .012; w = w * (.72 + .28 * sm(-.10, .16, t)); th = e["thick"] * (1 - .55 * T)      # straight-edged triangle
        else: w = e["base"] * np.interp(T, [0, .15, .45, .75, .92, 1], [.30, .70, 1.0, .94, .78, .62]); th = e["thick"] * (1 - .30 * T); o = o + .16 * (T - .4)**2     # hanging leaf, bent around the cheek
        tip = np.sqrt(np.clip(1 - ((T - .80) / .20)**2 * (T > .80), .0004, 1)); w, th = w * tip, th * tip      # rounded end
        d = (np.sqrt((s / w)**2 + (o / th)**2) - 1) * np.minimum(w, th)
        d = np.maximum(d, (t - 1) * L); return ss(d, (t + .10) * L, .03)
    def leaf(self, h):
        """A hanging ear on its own: a leaf that leaves the skull sideways, bends and hangs. Gives the distance and how
        far along the ear each point is (0 at the skull, 1 at the tip)."""
        e = self.d["ear"]; P = np.array(smoothline(e["path"], 6), F); L = np.concatenate([[0], np.cumsum(ln(P[1:] - P[:-1]))]); shape = h.shape[:-1]; q = h.reshape(-1, 3); best, T, at = np.full(len(q), 9, F), np.zeros(len(q), F), np.zeros_like(q); along = np.zeros_like(q)
        for i in range(len(P) - 1):
            u = P[i + 1] - P[i]; l = ln(u); u = u / l; t = np.clip((q - P[i]) @ u, 0, l); c = P[i] + t[:, None] * u; r = ln(q - c); w = r < best; best[w], T[w], at[w], along[w] = r[w], ((L[i] + t) / L[-1])[w], c[w], u
        wide = A(np.cos(e["turn"]), -np.sin(e["turn"]), 0); wide = wide - along * (along @ wide)[:, None]; wide /= ln(wide)[:, None]; face_ = np.cross(along, wide); o = q - at
        w = e["base"] * np.interp(T, [0, .18, .45, .72, .90, 1], [.52, .72, .98, 1.02, .96, .90]); th = e["thick"] * (1 - .25 * T); end = (o * along).sum(1); tip = np.sqrt(np.clip(1 - ((T - .66) / .34)**2 * (T > .66), .0025, 1)); w, th = w * tip, th * np.sqrt(tip)
        s, f = (o * wide).sum(1), (o * face_).sum(1) + .9 * ((o * wide).sum(1))**2; d = (np.sqrt((s / w)**2 + (f / th)**2) - 1) * np.minimum(w, th); return np.maximum(d, np.where((T > .999) | (T < .001), np.abs(end) - .001, -1)).reshape(shape), T.reshape(shape)
    def legs(self, m):
        d = self.d; X, Y, Z = d["paw"]; o = None
        def low(pts, rs):                                             # the top joint sits inside the shoulder or thigh
            (x, y, z), (x2, y2, z2) = pts[0], pts[1]; k = .45
            return [(x + (x2 - x) * k, y + (y2 - y) * k, z + (z2 - z) * k)] + pts[1:], [rs[0] * .80 + rs[1] * .10] + rs[1:]
        for pts, rs, px in ((d["front"], d["front_r"], d["front_paw"]), (d["back"], d["back_r"], d["back_paw"])):
            c = chain(m, *low(pts, rs), .018); y = pts[-1][1]; paw = egg(m, (px, y, Z * .96), (X, Y, Z)); paw = su(paw, egg(m, (px + X * .42, y, Z * .80), (X * .55, Y * .98, Z * .78)), .02)
            c = ss(c, m[..., 1] - .024, .024)                         # a gap between left and right, so no skin web between them
            c = su(c, np.maximum(paw, -m[..., 2]), .022); o = c if o is None else np.minimum(o, c)
        return o
    def tail(self, p):
        d = self.d; P = smoothline(d["tail"], 5); R = np.interp(np.linspace(0, 1, len(P)), np.linspace(0, 1, len(d["tail_r"])), d["tail_r"]); t = chain(p, [tuple(v) for v in P], R, .012)
        if "feather" in d:
            F_ = d["feather"]; xs = np.array([f[0] for f in F_]); zc = np.interp(-xs, -np.array([q[0] for q in d["tail"]]), [q[2] for q in d["tail"]])
            ox, oz = d["feather_out"]; f = chain(p, [(x + ox * -.6 * (r / .08), 0, z + oz - .25 * r) for x, z, (_, r) in zip(xs, zc, F_)], [r for _, r in F_], .05, flat=.45); t = su(t, f, .06)
        return t
    def torso(self, p, m):
        d = self.d; o = su(self.body_(p), egg(p, (.455, 0, .745), (.095, .115, .150)), .060)
        c, r, a = d["thigh"]; o = su(o, egg(m, c, r, a), .060); (x, y, z), R = d["front"][0], d["front_r"][0]
        return su(o, egg(m, (x - .01, y - .025, z - .03), (R * 1.15, R * .82, R * 2.0), -.15), .070)              # shoulder
    def neck(self, p): d = self.d; return chain(p, [(x, 0, z) for x, z in d["neck"]], d["neck_r"], .03, flat=d["neck_flat"])
    def body(self, p):
        """Everything but the head."""
        m = mir(p); o = su(self.torso(p, m), self.neck(p), .095); return su(su(o, self.legs(m), .040), self.tail(p), .025)
    def nose(self, h, grow=1.0):
        """A rounded triangle, wider at the top, with two nostrils."""
        c, r = self.d["nose"]; q = h.copy(); t = np.clip((h[..., 2] - c[2]) / r[2], -1, 1); q[..., 1] = q[..., 1] * (1 - .20 * t); d = egg(q, c, tuple(v * grow for v in r))
        return d if grow != 1.0 else ss(d, egg(mir(h), (c[0] + r[0] * .90, r[1] * .50, c[2] - r[2] * .12), (r[0] * .42, r[1] * .23, r[2] * .24)), .004)
    def head(self, h):
        """The head in its own space, ears and nose included, before eyes and mouth."""
        k = .045 if self.d["ear"]["kind"] == "up" else .010 + (.060 if "face" in self.d else .030) * sm(-.04, .08, h[..., 2]); return su(self.skull(h) if "path" in self.d["ear"] else su(self.skull(h), self.ear(mir(h)), k), self.nose(h), .006)
    def skull(self, h):
        """The outline, plus what makes a face seen from the front: lip pads beside the nose, brows, cheeks, a shallow
        line up the forehead, and a lower jaw that is narrower than the lips above it."""
        f = self.d.get("face")
        if not f: return self.head_(h)
        m = mir(h); q = h.copy(); q[..., 1] = q[..., 1] * (1 + f["chin"] * sm(.33, .40, h[..., 0]) * (1 - sm(-.105, -.075, h[..., 2])) + f["taper"] * (1 - sm(-.170, -.030, h[..., 2])) * sm(.06, .14, h[..., 0]) * (1 - sm(.33, .40, h[..., 0]))); o = self.head_(q)
        o = su(o, egg(m, *f["cheek"]), .050); o = su(o, egg(m, *f["brow"]), .030); o = su(o, egg(m, *f["pads"]), .030)
        return o + f["groove"] * np.exp(-(h[..., 1] / .020)**2) * sm(.15, .22, h[..., 0]) * (1 - sm(.36, .42, h[..., 0])) * sm(.06, .10, h[..., 2])
    def __call__(self, p): return su(self.body(p), self.head(self.to_head(p)), .030)


# ======================================================================================
# Everything mesh.py and motion.py need to turn one of these dogs into a model.
# World units there: shoulder height = U. "Face units" are the head space the eyes, mouth
# and lids were made for; `loft` turns them back into the units of the tables above.
# ======================================================================================
def lin(h):
    c = np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]); return np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055)**2.4)

LOOKS = dict(
    shiba=dict(COAT="232224", LIGHT="2C2B2C", WHITE="EFE6D6", TAN="BD8850", BROW="C99556", INNER="C99B78", IRIS="291B13", LASH="6B4E36", LIP_COLOR="302621", DARK="0D0908", PAINT="shiba", HAIR=.28, STYLE="shiba", LIE=dict(front=.240, front_out=.006, back=.160, back_out=.045, thigh=(.25, .12, .04), shin=.15),
               EYE=(.290, .098, .066), EYES=1.10, EYE_TILT=.11, LID_UP=.0204, LID_LOW=.0157, GLINTS=(((-.0080, .0085), .0050),), CORNER=.350, LIPS=.0074, LIP=[(.32, -.043), (.355, -.053), (.39, -.062), (.43, -.058), (.49, -.044), (.54, -.036)],
               CURL_ELBOWS=1, CURL_PAWS=(.17, .025), STEP=16 / 30, STRIDE=.270, RUN_STRIDE=.400, SIT_PITCH=42., SIT_FRONT=.000, SIT_BELLY=(.085, .75), SIT_BEND=(9, 3, -14, -28), THIGH=(.10, .15, .08), EYE_GLOSS=.55, TRIS=52000, GRID=.0030, SQUINT=42, SPLOOT=0, SOFT=30, SIT_OUT=.036, HEEL=66, SIT_PAW=.125, SLEEP_NECK=(-27, 19, .120)),
    golden=dict(COAT="D2964F", LIGHT="EBC188", WHITE="F5DFB9", DEEP="B87B3F", HEAD_COAT="E2AF70", MUZZLE="EDCC9A", PALE="F5E6CD", SHADE="9A6238", SMUDGE="6E4427", INNER="C08A58", IRIS="321C10", IRIS_LIGHT="613A1D", LINER="24150F", PUPIL_SIZE=.44, LASH="503526", LIP_COLOR="3A241D", NOSE_COLOR="3B2622", TONGUE="D77E8B", JAW_OPEN=17.0, JAW_SLIM=.16, DARK="3A2418", LID="EDC387", PAINT="golden", HAIR=.22, STYLE="golden", LIE=dict(front=.240, front_out=.006, back=.160, back_out=.045, thigh=(.30, .12, .07), shin=.10), EAR_DROP=True,
               EYE=(.294, .0905, .058), EYES=.89, EYE_TILT=-.07, EYE_FULL=.66, LID_UP=.0190, LID_LOW=.0134, RIM_WIDTH=.80, TONGUE_LIFT=.003, TONGUE_FLAT=.155, PANT_SQUINT=.60, TONGUE_GRID=.0014, LID_SHADE=(.70, .02, .50), CORNER=.319, LIPS=.0066, LIP=[(.30, -.012), (.330, -.036), (.370, -.066), (.44, -.074), (.50, -.064), (.56, -.052)],
               STEP=.6333, STRIDE=.280, RUN_STRIDE=.410, HAPPY_TAIL=-34, SIT_TAIL=-80, LIE_TAIL=-16, SIT_PITCH=44., SIT_BEND=(6, 4, -16, -28), THIGH=(.10, .15, .08), EYE_GLOSS=.45, GLINTS=(((-.0062, .0078), .0034), ((.0060, -.0066), .0013)), TRIS=60000, GRID=.0030, SQUINT=42, SPLOOT=0, SOFT=30, SIT_OUT=.036, HEEL=66, SIT_PAW=.125, SLEEP_NECK=(-40, 30, .165)))
DOG = os.environ.get("DOG", "shiba"); B = LOOKS.get(DOG, LOOKS["shiba"]); dog = Dog(DOGS.get(DOG, SHIBA)); D_ = dog.d
U, HEAD, MID = .70, .95, A(.17, 0, 0); FK = HEAD / U
TALL = .12; EYES, EYE_TILT, LID_UP, LID_LOW = B["EYES"], B["EYE_TILT"], B["LID_UP"], B["LID_LOW"]
LID = B.get("LID", B["COAT"]); COAT, WHITE, DARK, IRIS, PUPIL, TONGUE = B["COAT"], B["WHITE"], B["DARK"], B["IRIS"], "0A0605", B.get("TONGUE", "E27F88")
LIP_COLOR, MOUTH_COLOR, DEEP_COLOR, NOSE_COLOR = B["LIP_COLOR"], "7A3A40", "321C20", B.get("NOSE_COLOR", "1B1717"); LIPS, CORNER = B["LIPS"], B["CORNER"]
def loft(h): return h * F(FK) + MID                                    # face units to table units
def face(*u): return tuple(float(v) for v in (np.array(u) - MID) / FK)
def hs(P): return (dog.to_head(P / F(U)) - MID) / F(FK)
def from_head(*h):
    v = np.array(loft(A(*h)), float); a = -D_["head_tilt"]; c, s = np.cos(a), np.sin(a); x, z = D_["head_at"]
    return np.array([x + v[0] * c + v[2] * s, v[1], z - v[0] * s + v[2] * c]) * U
HEAD_AT = from_head(0, 0, 0)
def level(v):
    """Directions from the tilted head's space to the world's."""
    a = -D_["head_tilt"]; c, s = np.cos(a), np.sin(a); return np.stack([v[..., 0] * c + v[..., 2] * s, v[..., 1], -v[..., 0] * s + v[..., 2] * c], -1)
_lip = curve(*zip(*B["LIP"])); EYE_AT = face(*B["EYE"]); D_EYE = B["EYE"]
GAZE = np.array([1, .52, .04]); GAZE /= np.linalg.norm(GAZE); GAZE_SIDE = np.cross([0, 0, 1], GAZE); GAZE_SIDE /= np.linalg.norm(GAZE_SIDE); GAZE_UP = np.cross(GAZE, GAZE_SIDE)

EYE_SHAPE = (.0290, B.get("EYE_FULL", .78))               # half width of the opening, and how full its curve is
def eye_opening(m):
    q = (m - A(*EYE_AT)) / F(EYES); a, u = q @ A(*GAZE), q @ A(*GAZE_SIDE); v = q @ A(*GAZE_UP) - EYE_TILT * u; k = 1 - (u / .0290)**2; k = np.where(k > 0, np.abs(k)**EYE_SHAPE[1], np.maximum(k, -1.5))
    return np.maximum(v - LID_UP * k, -LID_LOW * k - v) * .75 * F(EYES), a * F(EYES)
def mouth(h):
    """The line between the lips: it runs around the muzzle and turns up a little at the corners."""
    v = loft(h); xr = (v[..., 0] - CORNER) / FK; op = LIPS * (.62 + .38 * sm(.02, .10, xr)) * sm(-.004, .025, xr)
    mid = (v[..., 2] - _lip(v[..., 0]) - (.014 * np.exp(-(v[..., 1] / .022)**2) - .005 * np.exp(-((np.abs(v[..., 1]) - .052) / .022)**2)) * sm(.44, .50, v[..., 0])) / FK
    return np.abs(mid) - op * .5, xr, mid
def head(h, cut_mouth=True, cut_eyes=True):
    m = mir(h); d = dog.head(loft(h)) / F(FK); d = su(d, ln(m - A(*EYE_AT)) - .0362 * EYES, .018); o, a = eye_opening(m); d = ss(d, np.maximum(o, -a), .004) if cut_eyes else d
    if not cut_mouth: return d
    g, xr, _ = mouth(h); d = ss(d, np.maximum(g, -xr * .6), .004); c = face(.395, 0, float(_lip(np.array(.395))) - .004)
    return ss(d, egg(h, c, (.062, .046, .015)), .006)                    # hollow behind the lips
def body(P): return dog.body(P / F(U)) * F(U)
def trunk(P): p = P / F(U); return su(dog.torso(p, mir(p)), dog.neck(p), .095) * F(U)
def skin(P): return su(body(P), head(hs(P)) * F(HEAD), .030 * U)
MUZZLE_TIP = face(D_["nose"][0][0], 0, 0)[0]
def tongue(P):
    v = loft(hs(P)); e = D_["nose"][0][0] - .012; z = lambda x: float(_lip(np.array(x))) + .001; end = z(e) - .062; w = v * A(1, B.get("TONGUE_FLAT", .17), 1); drop = np.clip((end + .046 - v[..., 2]) / .046, 0, .97) * (v[..., 0] > e - .02); w[..., 1] /= np.sqrt(1 - drop**2)      # the tip ends in a half circle
    P_ = smoothline([(.36, 0, z(.38) - .010), (e - .07, 0, z(e - .07)), (e - .010, 0, z(e) + .003), (e + .012, 0, z(e) + .006), (e + .028, 0, z(e) - .004), (e + .035, 0, z(e) - .026), (e + .036, 0, end + .0085)], 4)
    t = chain(w, [tuple(q) for q in P_], [.0085] * len(P_), .0015)
    return (t + .0014 * np.exp(-(v[..., 1] / .008)**2) * (1 - sm(z(e) - .046, z(e) - .030, v[..., 2]))) * F(U)
TONGUE_BOX = (from_head(*face(.42, 0, -.09)), (-.13, -.05, -.10), (.13, .05, .07))
BOUNDS = ([-1.22 * U, -.30, -.03], [1.20 * U, .30, 1.62 * U])

def is_nose(P): return dog.nose(loft(hs(P)), 1.06) < .002
def nose_edge(h): return dog.nose(loft(h), 1.06)
def nostril(v): (x, _, z), (a, b, c) = D_["nose"]; return egg(mir(v), (x + a * .85, b * .50, z - c * .12), (a * .45, b * .26, c * .27))
EAR_PARTS = "path" in D_["ear"]
def ear_part(side):
    """Distance to one ear, in the world."""
    def f(P): h = loft(hs(P)); m = h * A(1, side, 1); return dog.leaf(m)[0] / F(FK) * F(HEAD)
    return f
def ear_along(P): return dog.leaf(mir(loft(hs(P))))[1]
def paint_ear(P):
    """Like the head where it starts, then deeper gold with soft streaks, a bit lighter at the tip."""
    v = loft(hs(P)); vm = mir(v); T = ear_along(P); mix = lambda c, to, w: c * (1 - w[:, None]) + lin(to) * w[:, None]; flat = lambda c: np.tile(lin(c), (len(P), 1)); st = streaks(v, vm[:, 1], 11, (.20, -.98), 40, 6)
    c = mix(golden_face(v, vm, mix, flat), B["COAT"], .9 * sm(.10, .40, T)); c = mix(c, B["DEEP"], sm(.12, .55, T) * np.clip(.42 + .34 * st, 0, 1)); return mix(c, B["LIGHT"], .30 * sm(.70, 1.0, T) * np.clip(.6 - .5 * st, 0, 1))
def ear_box(side):
    q = np.array([from_head(*face(x, y * side, z)) for x in (-.03, .33) for y in (.06, .33) for z in (-.24, .20)]); return q.min(0), q.max(0)
def gloss(P): return .32 * is_nose(P)
def inside(h):
    """How deep a point lies behind the lips (0 on the outside of the head)."""
    _, xr, mid = mouth(h); return np.maximum(-head(h, cut_mouth=False), 0) * (np.abs(mid) < .080) * (xr > -.02)
def in_mouth(P): h = hs(P); g, xr, _ = mouth(h); return (inside(h) > .003) | ((g < .008) & (xr > 0)) | ((nostril(loft(h)) < .002) & ("face" in D_))      # nostrils do not shine either
def fine_detail(h):
    """Where the mesh keeps more points: the front of a face with painted shadows."""
    v = loft(h); return np.maximum(.55 * sm(.18, .26, v[:, 0]) * (dog.head(v) < .02), 1.3 * (np.abs(nostril(v)) < .006)) if "face" in D_ else np.zeros(len(h))
def on_face(P):
    """Fur whose hair fans out from the nose (material 3). The ears are separate and keep hanging hair."""
    h = hs(P); return (head(h) * HEAD < body(P))  if "face" in D_ else np.zeros(len(P), bool)
FACE_CENTER = from_head(*face(.490, 0, .005)) if "face" in D_ else None
def hair_length(P):
    v = loft(hs(P)); f = 1 - sm(-.03, .05, head(hs(P)) * HEAD - body(P)); e = 1 - sm(.00, .03, dog.ear(mir(v)))
    x = P[:, 0] / U; long = .80 + .65 * sm(.22, .42, x) + .40 * sm(.26, .40, -x)      # longer on neck, chest and thighs than on the ribs
    if "face" in D_: return np.where(on_face(P), .10 + .16 * (1 - sm(.33, .46, v[:, 0])), B["HAIR"] * long * (.40 + .60 * sm(.30, .55, P[:, 2] / U)))
    return B["HAIR"] * long * (1 - .72 * f * (1 - .7 * e)) * (.40 + .60 * sm(.30, .55, P[:, 2] / U))

# --- Paint (table units)
def noise(p, f, seed):
    r = np.random.RandomState(seed); o = 0
    for _ in range(5): o = o + np.sin(p @ A(*(r.normal(size=3) * f)) + r.uniform(0, 6.3))
    return o / 5
def paint(P, eyes=True):
    p = P / F(U); m = mir(p); h = hs(P); v = loft(h); vm = mir(v); n = noise(p, 17, 3) * .012; in_head = 1 - sm(-.02, .03, head(h) * HEAD - body(P))
    mix = lambda c, to, w: c * (1 - w[:, None]) + lin(to) * w[:, None]; into = lambda d, s: 1 - sm(-s, s, d + n); flat = lambda c: np.tile(lin(c), (len(P), 1))
    b, c = (paint_shiba if B["PAINT"] == "shiba" else paint_golden)(p, m, v, vm, mix, into, flat); return mix_in(b, face_lines(c, h) if eyes else c, in_head)
def mix_in(a, b, w): return a * (1 - w[:, None]) + b * w[:, None]

def paint_shiba(p, m, v, vm, mix, into, flat):
    x, y, z = p[:, 0], m[:, 1], p[:, 2]; b = mix(flat("COAT") if False else flat(B["COAT"]), B["LIGHT"], .5 * (1 - sm(.55, .85, z)))
    legs = dog.legs(m) < dog.torso(p, m) + .02
    ragged = noise(p, 34, 5) * .022; f = z - ragged - (.245 + 2.0 * np.maximum(.120 - y, 0) + .35 * np.maximum(.23 - x, 0)); r = z - ragged - (.185 + 1.8 * np.maximum(.108 - y, 0) + .55 * np.maximum(x + .46, 0))
    b = mix(b, B["TAN"], into(np.where(legs, np.where(x > 0, f, r), 9), .035)); b = mix(b, B["WHITE"], .45 * into(np.where(legs, z - .07, 9), .04))
    chest = egg(m - A(0, 0, .25) * (y[:, None] - .09), (.500, .092, .696), (.080, .068, .021), .0) + noise(p, 30, 9) * .014; b = mix(b, B["TAN"], into(chest - .012, .020)); b = mix(b, B["WHITE"], .9 * into(chest, .016))
    bib = egg(p, (.590, 0, .960), (.110, .085, .120)); b = mix(b, B["TAN"], into(bib - .014, .022)); b = mix(b, B["WHITE"], .95 * into(bib, .02))
    cx, cz = -.46, 1.075; inner = np.hypot((x - cx) * .85, z - cz) - .085; tail = np.maximum(np.maximum(inner, .085 - dog.torso(p, m)), dog.tail(p) - .03); b = mix(b, B["TAN"], .9 * into(tail - .015, .02)); b = mix(b, B["WHITE"], .85 * into(tail, .018))
    b = mix(b, B["TAN"], .8 * into(egg(m, (-.585, .035, .68), (.05, .05, .12)), .025))
    u, s, w = v[:, 0], vm[:, 1], v[:, 2]; c = flat(B["COAT"])
    side = np.maximum(np.maximum(.058 - s, w - .050 + .25 * np.maximum(u - .40, 0)), .325 - u)                                      # sides of the muzzle, the bridge stays black
    top = -.022 + .062 * sm(.150, .215, s) + .050 * sm(.290, .350, u); cheek = np.maximum(w - top, .055 - u)                                                    # under the mask, rising at the cheeks
    light = np.minimum(np.where(w < -.018, side - .03, side), cheek); c = mix(c, B["TAN"], into(light, .014))
    c = mix(c, B["WHITE"], .95 * into(np.minimum(np.maximum(w - top + .034, .075 - u), np.maximum(w - .004, .35 - u)), .018) * into(light, .014))
    c = mix(c, B["BROW"], into(egg(vm + A(0, 0, 0) + (vm[:, 1:2] - .080) * A(0, 0, .35), (.272, .080, .146), (.034, .024, .0185)) + noise(v, 60, 4) * .004, .006)); return b, ears(c, v, vm, mix)
def streaks(p, y, seed, lean=(-.42, -.90), across=62, along=7):
    """Soft tone changes that run the way the hair lies, about -1...1."""
    a, b = lean; q = np.stack([(p[:, 0] * a + p[:, 2] * b) * along, (p[:, 0] * -b + p[:, 2] * a) * across, y * across * .8], -1).astype(F); r = np.random.RandomState(seed); o = 0
    for k in range(9): o = o + np.sin(q @ A(*(r.normal(size=3) * (.6 + .12 * k))) + r.uniform(0, 6.3))
    return np.clip(o / 4.2, -1, 1)
def paint_golden(p, m, v, vm, mix, into, flat):
    x, y, z = p[:, 0], m[:, 1], p[:, 2]; st = streaks(p, y, 4); b = mix(flat(B["LIGHT"]), B["COAT"], sm(.52, .80, z + .030 * st)); b = mix(b, B["DEEP"], .36 * sm(.84, 1.02, z + .04 * st)); b = mix(b, B["DEEP"], .07 * np.maximum(st, 0) * sm(.45, .7, z)); b = mix(b, B["WHITE"], .07 * np.maximum(-st, 0))
    b = mix(b, B["LIGHT"], .55 * (1 - sm(-.05, .09, egg(m, (.27, .15, .70), (.11, .10, .17), -.2) + .035 * st)))                    # paler shoulders
    b = mix(b, B["COAT"], .78 * (1 - sm(-.06, .17, egg(m, (-.40, .13, .57), (.18, .12, .20), .1) + .035 * st)))                   # gold thighs, so a folded leg does not look stuck on
    b = mix(b, B["WHITE"], .62 * (1 - sm(-.05, .10, egg(p, (.56, 0, .80), (.12, .15, .28)) + .030 * streaks(p, y, 6, (.15, -.99))))); b = mix(b, B["WHITE"], .55 * (1 - sm(-.03, .07, egg(m, (-.54, .08, .56), (.07, .08, .20)))))
    b = mix(b, B["WHITE"], .50 * (1 - sm(.36, .62, z))); t = dog.tail(p) < .02; b = mix(b, B["LIGHT"], .55 * t * (1 - sm(.62, .84, z + .03 * st)) * (x < -.6)); b = mix(b, B["WHITE"], .35 * t * (1 - sm(.42, .66, z)) * (x < -.6))
    c = golden_face(v, vm, mix, flat); return b, mix(c, B["COAT"], .5 * (1 - sm(-.01, .05, dog.ear(vm))))      # a little darker under the ears
def golden_face(v, vm, mix, flat):
    """Gold head, paler muzzle, and the soft shadows and light spots that give the front view its expression."""
    u, s, w = v[:, 0], vm[:, 1], v[:, 2]; o = A(.50, 0, .01); q = v - o; r = ln(q) + 1e-6; fan = noise(q / r[:, None], 26, 12) + .6 * noise(q / r[:, None], 48, 13)      # tone changes that fan out from the nose, like the hair
    spot = lambda c, r_, soft, pitch=0.: 1 - sm(-soft, soft, egg(vm, c, r_, pitch) + .010 * fan); front = np.stack([np.zeros_like(u), s, w], -1).astype(F); on = sm(.20, .26, u)
    seen = lambda pts, soft: (1 - sm(0, soft, chain(front, [(0, *q) for q in pts], [.002] * len(pts), .004) + .005 * fan)) * on                   # a soft line placed as seen from the front
    c = flat(B["HEAD_COAT"]); c = mix(c, B["COAT"], .55 * sm(.10, .19, w + .02 * fan)); c = mix(c, B["DEEP"], .22 * np.maximum(fan, 0) * (1 - sm(.36, .46, u))); c = mix(c, B["LIGHT"], .22 * np.maximum(-fan, 0))
    c = mix(c, B["DEEP"], .42 * seen([(0, .180), (0, .125)], .042))                                                            # line up the forehead
    c = mix(c, B["LIGHT"], .75 * spot((.215, .130, -.045), (.070, .060, .055), .035))                                          # cheeks
    c = mix(c, B["MUZZLE"], .80 * sm(.315, .455, u + .012 * fan) * (1 - .35 * sm(.05, .10, w)))                                # muzzle, its bridge a little darker
    c = mix(c, B["PALE"], .80 * sm(.365, .485, u + .012 * fan) * (1 - sm(-.010, .075, w + .01 * fan)) * (1 - .75 * sm(.050, .108, s + .008 * fan)))                           # palest on the lips beside the nose
    c = mix(c, B["SHADE"], .44 * seen([(.052, .050), (.086, .006), (.112, -.030), (.122, -.058)], .034) * (1 - sm(.40, .45, u)))  # fold between muzzle and cheek
    c = mix(c, B["COAT"], .45 * (1 - sm(-.155, -.100, w + .012 * fan)) * (1 - sm(.36, .43, u)))                               # throat, darker than the chin
    ey, ez = D_EYE[1] + .021, D_EYE[2] + .002                                                                                # middle of the eye as seen from the front
    c = mix(c, B["PALE"], .32 * seen([(ey - .034, ez + .046), (ey - .004, ez + .056), (ey + .020, ez + .050)], .030))           # brows
    c = mix(c, B["LIGHT"], .50 * seen([(ey - .010, ez - .046), (ey + .030, ez - .036)], .030))                                  # lighter below the eyes
    off = np.sqrt(((s - ey) / 1.40)**2 + (w - ez)**2) - .024; c = mix(c, B["SMUDGE"], .50 * np.exp(-(np.maximum(off, 0) / .011)**2) * on)      # darker fur around the eyes
    return mix(c, B["SMUDGE"], .32 * seen([(ey - .036, ez - .006), (ey - .042, ez - .026)], .024))                               # and below the inner corner
def ears(c, v, vm, mix):
    e = D_["ear"]; d = dog.ear(vm); on = 1 - sm(.002, .018, d); a, t = np.array(e["at"]), np.array(e["tip"]); L = np.linalg.norm(t - a); k = ((vm - A(*a)) @ A(*((t - a) / L))) / L
    if e["kind"] == "down": st = streaks(v, vm[:, 1], 11, (.20, -.98), 40, 6); return mix(mix(c, B["COAT"], .9 * on * sm(-.05, .25, k)), B["DEEP"], on * sm(.0, .5, k) * np.clip(.52 + .36 * st, 0, 1))
    f = np.array([.86, .50, 0.]); u = (t - a) / L; f -= u * (f @ u); f /= np.linalg.norm(f); w = np.cross(f, u); q = vm - A(*a); s = np.abs(q @ A(*w)); front = (q @ A(*f)) > .004
    return mix(c, B["INNER"], (1 - sm(-.006, .008, s - (e["base"] * (1 - np.clip(k, 0, 1))**.85 * .66 - .010))) * front * sm(.06, .16, k) * on)
def face_lines(c, h):
    m = mir(h); mix = lambda c, to, w: c * (1 - w[:, None]) + lin(to) * w[:, None]; o, a = eye_opening(m); c = mix(c, DARK, (sm(-.0004, .0008, -head(h, cut_mouth=False, cut_eyes=False)) if "IRIS_LIGHT" in B else 1 - sm(-.0015, .0012, o)) * (a > 0) * (ln(m - A(*EYE_AT)) < (.080 if "IRIS_LIGHT" in B else .05)) * (1 - sm(.0000, .0012, o) if "IRIS_LIGHT" in B else 1))
    g, xr, mid = mouth(h); c = mix(c, LIP_COLOR, (1 - sm(.0008, .0052 if "face" in D_ else .0040, g)) * sm(*((-.002, .026) if "face" in D_ else (-.004, .050)), xr))
    nx, nr = D_["nose"]; v = loft(h); c = mix(c, LIP_COLOR, .8 * (1 - sm(.0010, .0045, np.abs(v[:, 1]))) * (v[:, 0] > nx[0] - .03) * (v[:, 2] < nx[2]) * (mid > 0) * (inside(h) < .003)); deep = inside(h)
    c = mix(c, LIP_COLOR, sm(.0018, .0040, deep)); c = mix(c, MOUTH_COLOR, sm(.0045, .010, deep)); c = mix(c, DEEP_COLOR, sm(.010, .032, deep))
    c = mix(c, NOSE_COLOR, 1 - sm(-.001, .004, dog.nose(v, 1.06)))
    if "face" in D_: c = mix(c, "1A1010", .8 * (1 - sm(.0008, .0045, np.abs(v[:, 1]))) * (1 - sm(-.012, .010, v[:, 2] - nx[2])) * (dog.nose(v, 1.06) < .002))      # the groove in the nose
    return mix(c, "150D0C" if "face" in D_ else "0B0808", 1 - sm(-.007 if "face" in D_ else .0, .004, egg(mir(v), (nx[0] + nr[0] * .85, nr[1] * .50, nx[2] - nr[2] * .12), (nr[0] * .45, nr[1] * .26, nr[2] * .27))))

# --- Bones
def _leg(side):
    s = "L" if side > 0 else "R"; f, b = D_["front"], D_["back"]; at = lambda j, z=None: (j[0] * U, j[1] * side * U, (j[2] if z is None else z) * U)
    return {f"FrontUpper.{s}": ("Chest", at(f[0], .745)), f"FrontLower.{s}": (f"FrontUpper.{s}", at(f[1])), f"FrontPaw.{s}": (f"FrontLower.{s}", at(f[3], .070)),
            f"BackUpper.{s}": ("Hips", at(b[0], .765)), f"BackLower.{s}": ("Hips", at(b[1])), f"BackHock.{s}": ("Hips", at(b[2])), f"BackPaw.{s}": ("Hips", at(b[3], .070))}
_w = lambda *v: tuple(float(x) * U for x in v); _h = lambda *u: tuple(float(x) for x in from_head(*face(*u))); _s = lambda v, k: (v[0], v[1] * k, v[2]); _e = D_["nose"][0][0]
BONES = {"Root": (None, (0, 0, 0)), "Body": ("Root", _w(-.03, 0, .74)), "Hips": ("Body", _w(-.34, 0, .76)), "Chest": ("Body", _w(.15, 0, .76)), "Belly": ("Body", _w(-.08, 0, .60)),
    "Neck": ("Chest", _w(.34, 0, .87)), "Head": ("Neck", _h(.060, 0, -.030)), "Jaw": ("Head", _h(.235, 0, -.050)), "Tongue1": ("Jaw", _h(.360, 0, -.075)), "Tongue2": ("Tongue1", _h(_e - .004, 0, -.070)),
    **{f"Ear.{n}": ("Head", _h(*_s(D_["ear"]["at"], k))) for n, k in (("L", 1), ("R", -1))}, **{f"LidTop.{n}": ("Head", _h(*_s(B["EYE"], k))) for n, k in (("L", 1), ("R", -1))},
    **{f"LidLow.{n}": ("Head", _h(*_s(B["EYE"], k))) for n, k in (("L", 1), ("R", -1))}, **({f"{b}.{n}": ("Head", _h(*_s(B["EYE"], k))) for b in ("Rim", "Plug", "Lash", "Joy") for n, k in (("L", 1), ("R", -1))} if "IRIS_LIGHT" in B else {}), **({f"Ear2.{n}": (f"Ear.{n}", _h(*_s(D_["ear"]["path"][3], k))) for n, k in (("L", 1), ("R", -1))} if EAR_PARTS else {}), "Tail": ("Hips", _w(*D_["tail"][0])), "Tail2": ("Tail", _w(*D_["tail"][2])), **_leg(1), **_leg(-1)}
NAMES = list(BONES); PARENTS = [NAMES.index(BONES[n][0]) if BONES[n][0] else -1 for n in NAMES]; REST = np.array([BONES[n][1] for n in NAMES], dtype=np.float64)

def body_weights(P):
    W = np.zeros((len(P), len(NAMES))); p = P / F(U); m = mir(p); at = NAMES.index; x, z = p[:, 0], p[:, 2]; tr = dog.torso(p, m); full = su(tr, dog.neck(p), .095)
    hips = 1 - sm(-.34, -.04, x); chest = sm(-.06, .22, x); nk = sm(-.02, .20, (x - .33) * .55 + (z - .90) * .83) * chest
    W[:, at("Hips")] = hips; W[:, at("Chest")] = chest * (1 - nk); W[:, at("Neck")] = nk; W[:, at("Body")] = np.maximum(1 - hips - chest, 0)
    belly = .5 * (1 - sm(.52, .66, z)) * (1 - sm(.16, .30, np.abs(x + .08))); W *= (1 - belly)[:, None]; W[:, at("Belly")] = belly
    T = D_["tail"]; t = 1 - sm(-.02, .05, dog.tail(p) - full); far = sm(.0, .16, np.hypot(x - T[0][0], z - T[0][2]) - np.hypot(T[2][0] - T[0][0], T[2][2] - T[0][2]) * .55); W *= (1 - t)[:, None]; W[:, at("Tail")] = t * (1 - far); W[:, at("Tail2")] = t * far
    leg = dog.legs(m); w = sm(-.035, .040, full - leg) * (1 - .85 * (1 - sm(.015, .070, m[:, 1])) * (1 - sm(.010, .050, tr)))      # the middle of the chest and belly stays with the trunk
    c, r, a = D_["thigh"]; f0, R = D_["front"][0], D_["front_r"][0]
    bulk = {"Front": egg(m, (f0[0], f0[1], f0[2] - .05), (R * 1.3, R, R * 2.0)), "Back": egg(m, c, r, a)}; half = {"Front": x > -.05, "Back": x <= -.05}
    for name in ("Front", "Back"):
        J = D_[name.lower()]; soft = (.50 if name == "Front" else .60) * (1 - sm(-.02, .06, bulk[name])) * (1 - w) * sm(.030, .100, m[:, 1]) * (sm(.49, .60, z) if name == "Front" else 1)
        for sd, k in (("L", 1), ("R", -1)):
            on = ((p[:, 1] * k > 0) & half[name]).astype(float); a_, b_ = w * on, soft * on; W *= (1 - a_ - b_)[:, None]; paw = 1 - sm(.065, .125, z); up = sm(J[1][2] - .05, J[1][2] + .07, z + (.35 * (x - J[1][0]) if name == "Back" else 0))
            up = np.maximum(up, 1 - sm(.005, .045, tr))                       # skin of the trunk never follows the lower legs
            if name == "Front": parts = {"Upper": up, "Lower": (1 - up) * (1 - paw), "Paw": (1 - up) * paw}
            else: mid = sm(J[2][2] - .035, J[2][2] + .040, z); parts = {"Upper": up, "Lower": (1 - up) * mid, "Hock": (1 - up) * (1 - mid) * (1 - paw), "Paw": (1 - up) * (1 - mid) * paw}
            for q, v in parts.items(): W[:, at(f"{name}{q}.{sd}")] += a_ * v
            W[:, at(f"{name}Upper.{sd}")] += b_
    h = sm(-.05, .06, body(P) - head(hs(P)) * HEAD); W *= (1 - h)[:, None]; W[:, at("Head")] = h; return W / W.sum(1, keepdims=True)
def face_weights(P, W):
    at = NAMES.index; h = hs(P); v = loft(h); vm = mir(v); H = W[:, at("Head")].copy(); e = D_["ear"]; a, t = np.array(e["at"]), np.array(e["tip"]); L = np.linalg.norm(t - a); k = ((vm - A(*a)) @ A(*((t - a) / L))) / L
    w = (sm(.10, .44, k) if "face" in D_ else sm(.02, .34, k)) * (1 - sm(.004, .020, dog.ear(vm)))
    for n, g in (("L", 1), ("R", -1)): W[:, at(f"Ear.{n}")] = H * w * (h[:, 1] * g > 0) * (not EAR_PARTS)
    _, _, mid = mouth(h); W[:, at("Jaw")] = H * (mid < 0) * sm(CORNER - .010, CORNER + .090, v[:, 0]) * (v[:, 2] < -.02); W[:, at("Head")] = H - W[:, at("Ear.L")] - W[:, at("Ear.R")] - W[:, at("Jaw")]; return W
