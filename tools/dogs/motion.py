"""Moves a dog: poses every bone for every frame, then writes the app's model files.

    blender -b --factory-startup -noaudio --python tools/dogs/motion.py -- <cache.npz> <Resources/Models/<breed>>

Takes a second, so movement can be tuned without rebuilding the mesh. Blender is used only
because it ships numpy. Bones have no turn of their own at rest, so all angles below are
around the dog's own axes: pitch + = nose up, yaw + = to its left, roll + = leans to its right.
"""
import json, math, os, struct, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import importlib
S = importlib.import_module("anatomy" if os.environ.get("DOG") in ("shiba", "golden") else "shape")      # the Corgi has its own builder

cache, out_dir = sys.argv[sys.argv.index("--") + 1:][:2]
D = np.load(cache)
FPS = 30
N = {n: i for i, n in enumerate(S.NAMES)}
REST = S.REST
SIDES = (("L", 1), ("R", -1))
TAU = 2 * math.pi

# --- Small math
def R(axis, deg):
    a = np.asarray(axis, float); a = a / np.linalg.norm(a); t = math.radians(deg); c, s = math.cos(t), math.sin(t)
    K = np.array([[0, -a[2], a[1]], [a[2], 0, -a[0]], [-a[1], a[0], 0]])
    return np.eye(3) + s * K + (1 - c) * K @ K
def turn(pitch=0, yaw=0, roll=0): return R((0, 0, 1), yaw) @ R((0, 1, 0), -pitch) @ R((1, 0, 0), roll)
def align(a, b):
    a, b = a / np.linalg.norm(a), b / np.linalg.norm(b); v = np.cross(a, b); c = a @ b
    if np.linalg.norm(v) < 1e-9: return np.eye(3)
    return R(v, math.degrees(math.atan2(np.linalg.norm(v), c)))
def ease(t): t = min(max(t, 0), 1); return t * t * (3 - 2 * t)
def bump(t, at, width):
    """0 to 1 to 0 around time `at`."""
    x = abs(t - at) / (width / 2); return ease(1 - x) if x < 1 else 0.0
def hold(t, a, b, fade):
    """Rises after a, falls before b."""
    return ease((t - a) / fade) * ease((b - t) / fade)
def wave(t, period, phase=0.0): return math.sin(TAU * (t / period + phase))

class Pose:
    """Local turn, extra offset and size per bone, plus where each paw should be."""
    def __init__(self):
        n = len(N); self.rot = [np.eye(3) for _ in range(n)]; self.off = np.zeros((n, 3)); self.size = np.ones((n, 3))
        self.hang = 0.0        # 1: paws are carried by the body instead of standing on the floor
        self.tongue_out = 0.0
        self.elbows_up = 0.0   # 1: front legs fold up into the chest instead of down
        self.flat = 0.0        # 1: the back feet lie flat on the floor up to the heel, as when sitting
        self.paw = {f"{f}Paw.{s}": (REST[N[f"{f}Paw.{s}"]].copy(), 0.0) for f in ("Front", "Back") for s, _ in SIDES}
    def turn(self, bone, **k): self.rot[N[bone]] = self.rot[N[bone]] @ turn(**k)
    def move(self, bone, x=0, y=0, z=0): self.off[N[bone]] += (x, y, z)
    def scale(self, bone, x=1, y=1, z=1): self.size[N[bone]] *= (x, y, z)
    def put_paw(self, name, x=0, y=0, z=0, pitch=0): self.paw[name] = (REST[N[name]] + (x, y, z), pitch)
    def face(self, smile=0.0, open_=0.0, tongue=0.0, blink=0.0, squint=0.0, tilt=0.0, ears=0.0, pant=0.0, joy=0.0):
        """open_, tongue, blink, squint, joy: 0...1. A blink closes in a curve that hangs down, joy in
        one that arches up. `pant` wiggles jaw and tongue (-1...1)."""
        self.turn("Jaw", pitch=3.5 * max(1 - 4 * open_, 0) - JAW_OPEN * open_ - 3.0 * pant * open_)
        if S.B.get("JAW_SLIM"): self.scale("Jaw", y=1 - S.B["JAW_SLIM"] * min(open_, 1))      # the lower jaw is narrower than the lips above it
        t = ease(tongue); self.tongue_out = t
        self.move("Tongue1", x=-0.125 * (1 - t), z=0.004 * (1 - t) + S.B.get("TONGUE_LIFT", 0) * t); self.scale("Tongue1", x=0.55 + 0.45 * t, y=0.6 + 0.4 * t, z=0.25 + 0.75 * t)
        self.turn("Tongue2", pitch=55 * (1 - t) + 7 * pant); self.scale("Tongue2", x=0.5 + 0.5 * t, z=0.3 + 0.7 * t + 0.06 * pant)
        for s, k in SIDES:
            axis = getattr(S, "level", np.array)(S.GAZE_SIDE * (1, k, 1) * k)
            # Where each lid's edge sits, in degrees above the middle of the eye.
            arch = 17                                         # happy eyes arch up
            top_edge = 50 - 62 * blink - (45 - arch) * joy; low_edge = max(-50 + S.B.get("SQUINT", 100) * squint * (1 - joy), -50 + 45 * blink, -50 + (69 + arch) * joy)
            low_edge = min(low_edge, top_edge + 9); top, low = top_edge + 50, 50 - low_edge
            self.rot[N[f"LidTop.{s}"]] = R(axis, -top); self.rot[N[f"LidLow.{s}"]] = R(axis, low)
            if hasattr(S, "level"): v = 1 + .14 * min(max(blink, joy), 1) - (.30 * ease((max(blink, joy) - .74) / .2) if f"Plug.{s}" in N else 0); self.scale(f"LidTop.{s}", v, v, v); self.scale(f"LidLow.{s}", v, v, v)      # closed lids cover the rim of the eye
            if f"Rim.{s}" in N: v = 1 - .16 * ease(1.6 * max(blink, joy)); self.scale(f"Rim.{s}", v, v, v)      # the dark rim sinks away under shut lids
            if f"Plug.{s}" in N: v = .33 + .67 * ease((max(blink, joy) - .72) / .2); self.scale(f"Plug.{s}", v, v, v)      # fur fills the socket once it is shut
            if f"Lash.{s}" in N: v = .33 + .67 * ease((blink * (1 - joy) - .72) / .2); self.scale(f"Lash.{s}", v, v, v)      # happy eyes arch up: the Joy line
            if f"Joy.{s}" in N: v = .33 + .67 * ease((joy - .72) / .2); self.scale(f"Joy.{s}", v, v, v)
            self.turn(f"Ear.{s}", pitch=-ears * 12, roll=-k * ears * 5)
        self.turn("Head", roll=tilt)

    def solve(self):
        """Global turns and positions, with legs bent so the paws reach their spots."""
        n = len(N); G = [None] * n; T = np.zeros((n, 3)); L = [None] * n; O = np.zeros((n, 3))
        size = np.ones((n, 3)); reach = np.ones(n)
        def place(i, g=None, at=None):
            p = S.PARENTS[i]
            if p < 0: G[i] = self.rot[i]; T[i] = REST[i] + self.off[i]; L[i] = G[i]; O[i] = T[i]; return
            if at is None: O[i] = (REST[i] - REST[p]) * reach[i] + self.off[i]; T[i] = T[p] + G[p] @ (O[i] * size[p])
            else: T[i] = at; O[i] = (G[p].T @ (at - T[p])) / size[p]
            G[i] = G[p] @ self.rot[i] if g is None else g; L[i] = G[p].T @ G[i]
        for i, name in enumerate(S.NAMES):
            size[i] = self.size[i]
            if name.startswith(("Front", "Back")): continue
            place(i)
        for f in ("Front", "Back"):
            for s, _ in SIDES:
                paw = f"{f}Paw.{s}"; target, pitch = self.paw[paw]; Rp = turn(pitch=pitch)
                if self.hang:
                    b = N["Chest" if f == "Front" else "Hips"]; carried = T[b] + G[b] @ (target - REST[b])
                    target = target * (1 - self.hang) + carried * self.hang; Rp = align(np.array([1.0, 0, 0]), (1 - self.hang) * Rp[:, 0] + self.hang * (G[b] @ Rp)[:, 0])
                up, lo = N[f"{f}Upper.{s}"], N[f"{f}Lower.{s}"]; end = N[paw] if f == "Front" else N[f"BackHock.{s}"]
                Rh = Rp @ turn(pitch=S.B.get("HEEL", 0) * self.flat); goal = target if f == "Front" else target + Rh @ (REST[end] - REST[N[paw]])
                place(up); base = G[S.PARENTS[up]]
                a, b = base @ (REST[lo] - REST[up]), base @ (REST[end] - REST[lo]); la, lb = np.linalg.norm(a), np.linalg.norm(b)
                d = goal - T[up]; far = np.linalg.norm(d); u = d / far
                grow = min(max(far / ((la + lb) * 0.985), 1), 1.3); a, b, la, lb = a * grow, b * grow, la * grow, lb * grow   # legs may stretch a little
                reach[lo] = reach[end] = grow; dist = np.clip(far, abs(la - lb) + 1e-4, (la + lb) * 0.9995)
                e = self.elbows_up; swing = (1 if s == "L" else -1) * 4 * e * (1 - e)                 # around the outside, so it never flips
                bend = base @ (np.array([-1.0, swing, 1.6 * e]) if f == "Front" else np.array([1.0, 0, 0])); bend = bend - u * (bend @ u); bend /= np.linalg.norm(bend)
                c = (la * la + dist * dist - lb * lb) / (2 * la * dist); knee = u * la * c + bend * la * math.sqrt(max(1 - c * c, 0))
                tip = T[up] + u * dist; place(up, align(a, knee) @ base); place(lo, align(b, u * dist - knee) @ base, at=T[up] + knee)
                if f == "Back": place(end, Rh, at=tip)
                place(N[paw], Rp, at=tip + (Rh @ (REST[N[paw]] - REST[end]) if f == "Back" else 0))
        return G, T, L, O

def skin_points(pose, pick):
    G, T, _, _ = pose.solve(); P = D["P"][pick]; q = np.zeros_like(P, dtype=float)
    for k in range(4):
        j = D["J"][pick, k]; w = D["W"][pick, k]
        q += w[:, None] * (np.einsum("nij,nj->ni", np.array(G)[j], (P - REST[j]) * pose.size[j]) + T[j])
    return q

JAW_OPEN = S.B.get("JAW_OPEN", 17.0)

REST_OPEN = 0.0         # the normal smile with the tongue in: lips closed (open and empty looks toothless)

# --- Building blocks
def breathe(p, t, period, amount=1.0):
    """In faster than out, like real breathing."""
    u = (t / period) % 1.0; b = ease(u / .4) if u < .4 else 1 - ease((u - .4) / .6); b = 2 * b - 1
    p.scale("Chest", y=1 + .014 * b * amount, z=1 + .010 * b * amount); p.scale("Belly", y=1 + .020 * b * amount, z=1 + .012 * b * amount)
    p.move("Neck", z=.003 * b * amount); p.turn("Head", pitch=.5 * b * amount)

def steps(t, keys, length, fade=.22):
    """Quick moves with pauses: `keys` are (time, value); it stays at each value until the next. Loops."""
    v = keys[-1][1]
    for (at, to), before in zip(keys, [keys[-1][1]] + [k[1] for k in keys]):
        if t >= at: v = before + (to - before) * ease((t - at) / fade)
    return v

def happy_pant(p, t, pant, open_=REST_OPEN, **face):
    """The normal face: smiling with the tongue in, or panting with the tongue out (`pant` 0...1)."""
    beat = wave(t, 1 / 3.0) * pant; p.move("Head", z=.003 * beat); p.scale("Belly", y=1 + .010 * beat); p.move("Chest", z=.0015 * beat)
    k = dict(squint=.20 + .22 * pant); k.update(face)
    p.face(open_=open_ + (1 - open_) * pant, tongue=ease((pant - .25) / .75), pant=beat, **k)

PANT = 1 / 3.0
def pant_loop(t):
    """Mouth open, tongue out, one beat. The app lays only the mouth of this over the other clips, when and
    for how long it likes (PantRhythm), so panting never repeats in step with a movement."""
    p = Pose(); p.face(open_=1, tongue=1, squint=S.B.get("PANT_SQUINT", .42), pant=.85 * wave(t, PANT)); return p

def blinks(t, *at): return max(bump(t, a, .24) for a in at)

# --- Movements. Each returns a Pose for time t.
IDLE = 12.0
def idle(t):
    """Stands, breathes, shifts its weight from side to side, glances around. Pants half of the time."""
    p = Pose(); pant = 0; side = steps(t, [(0.4, 1), (4.6, -.7), (9.4, .15)], IDLE, 1.1)
    breathe(p, t, 3.0)
    p.move("Body", y=.013 * side, x=.004 * side, z=-.004); p.turn("Body", roll=-1.6 * side); p.turn("Hips", roll=2.4 * side, yaw=1.6 * side); p.turn("Chest", yaw=-1.2 * side)
    look = steps(t, [(0.9, 7), (2.6, -4), (5.0, 5), (7.9, -9), (8.6, 0), (11.2, 0)], IDLE)
    p.turn("Neck", yaw=.4 * look); p.turn("Head", yaw=.6 * look, pitch=steps(t, [(0.9, 1.5), (2.6, 4), (5.0, 2.5), (7.9, 0), (11.2, .5)], IDLE, .3))
    tilt = 13 * hold(t, 8.6, 11.0, .32)
    happy_pant(p, t, pant, tilt=tilt, blink=blinks(t, .95, 2.65, 5.05, 7.95, 11.25), ears=.6 * hold(t, 7.9, 11.0, .18) - .25 * pant)
    p.turn("Ear.L", pitch=-10 * bump(t, 4.0, .16) - 7 * bump(t, 4.2, .16)); return p

LOOK = 6.0
def look_around(t):
    """Mouth closed, ears up, looks one way, then the other."""
    p = Pose(); breathe(p, t, 3.0); a = steps(t, [(0.3, 30), (2.2, 38), (3.0, -32), (5.2, 0)], LOOK, .28)
    p.turn("Neck", yaw=.45 * a, pitch=3); p.turn("Head", yaw=.55 * a, pitch=steps(t, [(0.3, 5), (2.2, 1), (3.0, 6), (5.2, 0)], LOOK, .3)); p.turn("Chest", yaw=.08 * a)
    p.move("Body", y=.0003 * a); p.face(open_=0, squint=.05, blink=blinks(t, .38, 3.08, 5.3), ears=.9 * hold(t, .2, 5.4, .2)); return p

def paw_path(p, name, k, duty, stride, lift, fold=34, inward=0.0):
    """One paw through one step. On the floor it moves back at walking speed; in the air it speeds up,
    folds at the wrist, and slows to the floor's speed again before it lands, so nothing snaps."""
    if k < duty:
        x = stride * (.5 - k / duty); push = ease((k / duty - .70) / .30); p.put_paw(name, x=x, z=.012 * push, pitch=-20 * push); return
    s = (k - duty) / (1 - duty); v = -stride * (1 - duty) / duty                       # floor speed per swing
    h00, h10, h01, h11 = 2*s**3 - 3*s**2 + 1, s**3 - 2*s**2 + s, -2*s**3 + 3*s**2, s**3 - s**2
    x = h00 * (-stride / 2) + h10 * v + h01 * (stride / 2) + h11 * v
    up = math.sin(math.pi * s**.80)**1.15; y = -inward * math.sin(math.pi * s) * (1 if name.endswith("L") else -1)
    p.put_paw(name, x=x, y=y, z=.012 * (1 - ease(s / .25)) + lift * up, pitch=-20 * (1 - ease(s / .32)) - fold * bump(s, .36, .72) + 13 * bump(s, .80, .42))

STEP, STRIDE, DUTY = S.B["STEP"], S.B["STRIDE"], 0.63
def walk(t):
    """Four steps per loop, each a little different. Order: back left, front left, back right, front right."""
    p = Pose(); u = t / STEP; slow = math.sin(TAU * u / 4); ph = {"BackPaw.L": 0, "FrontPaw.L": .23, "BackPaw.R": .5, "FrontPaw.R": .73}
    for name, f in ph.items(): paw_path(p, name, (u - f) % 1.0, DUTY, STRIDE, .046 if name[0] == "B" else .054, inward=.012)
    s = lambda f=0: math.sin(TAU * (u - f)); c2 = lambda f=0: math.cos(2 * TAU * (u - f))
    # The body moves over the paws that carry it: down when a paw lands, up as it passes, side to side in between.
    p.move("Body", y=.013 * s(.10), z=-.012 - .007 * c2(.06), x=.004 * c2(.20)); p.turn("Body", roll=-2.6 * s(.10), yaw=1.6 * s(.42), pitch=1.0 * c2(.33))
    p.turn("Hips", roll=4.2 * s(.02), yaw=-4.5 * s(.32), pitch=1.2 * c2(.10)); p.move("Hips", z=.004 * c2(.55))
    p.turn("Chest", roll=-2.8 * s(.20), yaw=3.4 * s(.50)); p.move("Chest", z=-.005 * c2(.30))
    for n, k in SIDES:                                       # shoulder blades slide up when that leg carries weight
        f = ph[f"FrontPaw.{n}"]; g = ph[f"BackPaw.{n}"]; p.move(f"FrontUpper.{n}", z=.013 * math.sin(TAU * (u - f + .02)), x=-.010 * math.cos(TAU * (u - f)))
        p.move(f"BackUpper.{n}", z=.008 * math.sin(TAU * (u - g + .02)))
    p.turn("Neck", pitch=2.2 * c2(.36), yaw=-2.0 * s(.50)); p.turn("Head", pitch=2 - 2.8 * c2(.42) + .8 * slow, yaw=-1.4 * s(.50) + 3 * slow, roll=2.2 * s(.16))
    p.turn("Tail", yaw=11 * s(.22), pitch=5 * c2(.2)); p.face(open_=REST_OPEN, squint=.16, blink=blinks(t, 1.5)); return p

NEW = hasattr(S, "level")                                   # built by anatomy.py: longer legs, so some poses go further
RUN, RUN_DUTY, RUN_STRIDE = 13 / 30, .36, S.B["RUN_STRIDE"]
def run(t):
    """A bouncy gallop: both back legs push, it stretches out, both front legs catch it."""
    p = Pose(); u = t / RUN
    for name, f in (("BackPaw.L", 0), ("BackPaw.R", .16 if NEW else .09), ("FrontPaw.L", .46 if NEW else .47), ("FrontPaw.R", .63 if NEW else .57)): paw_path(p, name, (u - f) % 1.0, RUN_DUTY, RUN_STRIDE, .085, fold=48)
    c = lambda f=0: math.cos(TAU * (u - f)); s = lambda f=0: math.sin(TAU * (u - f))
    p.move("Body", z=.022 - .026 * math.cos(2 * TAU * (u - .20)) + .008 * c(.3), x=.012 * s(.1)); p.turn("Body", pitch=8.0 * c(.30), roll=1.5 * s(.1))
    p.turn("Hips", pitch=(-15 if NEW else -9) * c(.86)); p.turn("Chest", pitch=(9 if NEW else 5) * c(.92)); p.scale("Body", x=1 + .035 * c(.36)); p.move("Neck", x=.012 * c(.36))
    p.turn("Neck", pitch=-5 * c(.34)); p.turn("Head", pitch=4 - 4.5 * c(.38)); p.turn("Tail", pitch=14 * s(.2))
    p.face(open_=.95, tongue=1, squint=.36, ears=-1.3, pant=.8 * s(.3)); return p

def drop_to(k, pitch, drop, dx, hips=0, chest=0, neck=0, head=0, dip=0.0):
    """Lowers the back end by `drop` while the body pitches, k from 0 to 1."""
    p = Pose(); th = pitch * k - 5 * dip; c = REST[N["Hips"]] - REST[N["Body"]]
    p.turn("Body", pitch=th); p.off[N["Body"]] = REST[N["Hips"]] + (dx * k, 0, -drop * k - .012 * dip) - REST[N["Body"]] - turn(pitch=th) @ c
    p.turn("Hips", pitch=hips * k); p.turn("Chest", pitch=chest * k); p.turn("Neck", pitch=neck * k); p.turn("Head", pitch=head * k); return p

SIT_BEND = S.B.get("SIT_BEND", (20, 9, -9, -17)); THIGH = S.B.get("THIGH", (.30, .45, .20))      # how a sitting dog bends: hips, chest, neck, head; and how round the thighs get
DROP = dict(sit=.12, lie=.12, sleep=.12, bow=.0)
def sit_pose(k, dip=0.0):
    p = drop_to(k, S.B["SIT_PITCH"], DROP["sit"], .075, hips=SIT_BEND[0], chest=SIT_BEND[1], neck=SIT_BEND[2] + 4 * dip, head=SIT_BEND[3] + 2 * dip, dip=dip); up = math.sin(math.pi * min(max(k, 0), 1))
    p.flat = k
    if S.B.get("HEEL"):                                      # round thighs over the folded legs, lower legs tucked inside
        for s, _ in SIDES: p.scale(f"BackUpper.{s}", x=1 + THIGH[0] * k, y=1 + THIGH[1] * k, z=1 + THIGH[2] * k); p.scale(f"BackLower.{s}", x=1 - .35 * k, y=1 - .35 * k)
    for s, y in SIDES: p.put_paw(f"BackPaw.{s}", x=(.155 + S.B.get("SIT_PAW", 0)) * k, y=y * S.B.get("SIT_OUT", .035 + .22 * S.TALL) * k, z=.018 * up); p.put_paw(f"FrontPaw.{s}", x=S.B.get("SIT_FRONT", .012) * k, y=-y * .012 * k)
    p.turn("Tail", pitch=S.B.get("SIT_TAIL", -20) * k); tuck, thin = S.B.get("SIT_BELLY", (-.012, 1.02)); p.scale("Belly", y=1 + .05 * k, z=1 + (thin - 1) * k); p.move("Belly", z=tuck * k, x=-.01 * k); return p

def lie_pose(k, sploot=0.0):
    """Belly on the floor, front paws ahead. `sploot`: back legs stretched out behind, corgi style."""
    p = drop_to(k, -4.0 if "LIE" in S.B else 1.5, DROP["lie"] if sploot < .5 else DROP["sleep"], .0, hips=3, chest=2, neck=2, head=-2); up = math.sin(math.pi * min(max(k, 0), 1))
    p.flat = k * (1 - sploot); p.elbows_up = .35 * k if S.TALL > 0 else 0                # long legs: elbows out, not through the floor
    for s, y in SIDES:
        p.put_paw(f"FrontPaw.{s}", x=(.150 + (1.6 if NEW else 1.1) * S.TALL) * k, y=-y * .010 * k, z=.015 * up); p.put_paw(f"BackPaw.{s}", x=(.13 + .9 * S.TALL - (.30 + 1.6 * S.TALL) * sploot) * k, y=y * (.045 + .25 * S.TALL + .02 * sploot) * k, z=.015 * up + .010 * sploot, pitch=-150 * sploot * k)
    if "LIE" in S.B and sploot < 1:
        # Like a real dog: elbows on the floor under the shoulders with the forearms flat ahead; the back legs fold like a
        # Z, a full thigh over a tucked lower leg, the foot flat on the floor.
        q = S.B["LIE"]; k_ = k * (1 - sploot); p.elbows_up = 0
        for s, y in SIDES:
            p.put_paw(f"FrontPaw.{s}", x=q["front"] * k, y=y * q["front_out"] * k, z=.030 * up - .006 * k); p.put_paw(f"BackPaw.{s}", x=q["back"] * k_, y=y * q["back_out"] * k_, z=.015 * up - .006 * k_)
            for f in ("Front", "Back"): p.scale(f"{f}Paw.{s}", y=1 + .04 * k, z=1 - .13 * k)                       # relaxed paws are flatter
            a, b, c = q["thigh"]; p.scale(f"BackUpper.{s}", x=1 + a * k_, y=1 + b * k_, z=1 + c * k_); p.scale(f"BackLower.{s}", x=1 - q["shin"] * k_, y=1 - q["shin"] * k_)
    p.scale("Belly", y=1 + .07 * k, z=1 - .06 * k); p.scale("Body", y=1 + .03 * k); p.turn("Tail", pitch=S.B.get("LIE_TAIL", -8) * k); return p

def sleep_pose(k):
    """From lying to asleep: the chin sinks to the floor and the back legs slide out."""
    p = lie_pose(1.0, sploot=ease(k) * S.B.get("SPLOOT", 1)); n, h, z = S.B.get("SLEEP_NECK", (-31, 27, .175)); p.turn("Neck", pitch=n * k); p.turn("Head", pitch=h * k, roll=7 * k, yaw=6 * k); p.move("Head", z=-z * k, x=.03 * k); return p

SIT_IN = 0.8
def sit_down(t):
    """Small dip, bum drops, squashes a little, settles. The head arrives last."""
    u = t / SIT_IN; k = ease((u - .10) / .58); over = bump(u, .76, .36); p = sit_pose(k + .05 * over, bump(u, .14, .30))
    p.scale("Hips", y=1 + .06 * over, z=1 - .06 * over); p.scale("Belly", y=1 + .06 * over, z=1 - .04 * over); p.turn("Head", pitch=-6 * bump(u, .72, .4))
    p.face(open_=REST_OPEN, squint=.20, blink=.9 * bump(u, .62, .36)); return p
def sit_up(t):
    """Leans forward, then pushes the bum up."""
    u = t / .6; p = sit_pose(1 - ease((u - .12) / .75), .5 * bump(u, .85, .5)); p.move("Body", x=.018 * bump(u, .35, .7)); p.turn("Head", pitch=-5 * bump(u, .3, .6)); p.face(open_=REST_OPEN, squint=.20); return p

SITTING = 10.0
def sit(t):
    p = sit_pose(1.0); pant = 0; breathe(p, t, 2.5, 1.3); tilt = 15 * hold(t, 1.0, 3.3, .32)
    look = steps(t, [(0.5, -6), (3.4, 4), (6.2, -5), (9.2, 0)], SITTING); p.turn("Neck", yaw=.4 * look); p.turn("Head", yaw=.6 * look, pitch=5 * pant)
    lean = steps(t, [(0.8, 1), (5.4, -1), (9.0, 0)], SITTING, .9); p.move("Chest", y=.006 * lean); p.turn("Chest", roll=-1.2 * lean)
    happy_pant(p, t, pant, tilt=tilt, blink=blinks(t, .55, 3.45, 6.25, 9.25), ears=.7 * hold(t, .9, 3.3, .18) - .25 * pant); return p

def lie_down(t):
    """Bum first, then the elbows slide out."""
    u = t / .9; a = ease((u - .02) / .62); b = ease((u - .22) / .66); p = lie_pose(b); p.turn("Body", pitch=9 * (a - b)); p.move("Body", z=-.05 * (a - b)); over = bump(u, .86, .28)
    p.scale("Belly", y=1 + .04 * over, z=1 - .03 * over); p.turn("Head", pitch=-7 * bump(u, .8, .4)); p.face(open_=REST_OPEN, squint=.2, blink=.8 * bump(u, .75, .3)); return p
def sit_to_lie(t):
    u = t / .9; k = ease(u / .92); a, b = sit_pose(1 - k), lie_pose(k); p = Pose()
    for q, w in ((a, 1 - k), (b, k)):
        p.off += q.off * w
    p.rot = [slerp(x, y, k) for x, y in zip(sit_pose(1.0).rot, lie_pose(1.0).rot)]; A, B = sit_pose(1.0), lie_pose(1.0); p.off = A.off * (1 - k) + B.off * k; p.size = A.size * (1 - k) + B.size * k; p.flat = 1.0; p.elbows_up = B.elbows_up * k
    for n in p.paw: p.paw[n] = (A.paw[n][0] * (1 - k) + B.paw[n][0] * k + (0, 0, .018 * bump(u, .45 if n.endswith("L") else .62, .5) if n[0] == "F" else 0), 0.0)
    p.turn("Head", pitch=-7 * bump(u, .85, .3)); p.face(open_=REST_OPEN, squint=.2); return p
def lie_up(t):
    u = t / .8; k = 1 - ease((u - .08) / .8); p = lie_pose(k); p.turn("Body", pitch=8 * bump(u, .4, .7)); p.turn("Head", pitch=5 * bump(u, .25, .5)); p.face(open_=REST_OPEN, squint=.2); return p
def slerp(a, b, k):
    d = a.T @ b; ang = math.acos(min(max((np.trace(d) - 1) / 2, -1), 1))
    if ang < 1e-6: return a
    return a @ R((d[2, 1] - d[1, 2], d[0, 2] - d[2, 0], d[1, 0] - d[0, 1]), math.degrees(ang) * k)

LYING = 10.0
def lie(t):
    p = lie_pose(1.0); pant = 0; breathe(p, t, 3.333, 1.5)
    look = steps(t, [(0.8, 10), (3.0, -8), (6.4, 6), (9.4, 0)], LYING, .3); p.turn("Neck", yaw=.4 * look); p.turn("Head", yaw=.6 * look, pitch=4 * pant)
    happy_pant(p, t, pant, squint=.30 + .15 * pant, blink=max(blinks(t, .85, 6.45, 9.45), .9 * bump(t, 3.0, .7)), ears=-.2); return p

def fall_asleep(t):
    """Nods, catches itself, then the chin goes down."""
    u = t / 2.0; k = .35 * bump(u, .22, .36) + ease((u - .42) / .5) * (1 - .0); p = sleep_pose(min(k, 1)); p.face(open_=REST_OPEN * (1 - ease(u / .4)), blink=min(1, .75 * bump(u, .22, .4) + ease((u - .38) / .3)), squint=.2 * (1 - u), ears=-.7 * ease(u)); return p
def sleep(t):
    p = sleep_pose(1.0); breathe(p, t, 4.0, 2.6); u = (t / 4.0) % 1.0; p.move("Head", z=.003 * math.sin(TAU * u)); p.face(open_=0, blink=1, ears=-.7 + .1 * math.sin(TAU * u))
    p.turn("Ear.R", pitch=-9 * bump(t, 5.2, .18)); paw = "FrontPaw.L"; x, a = p.paw[paw]; p.paw[paw] = (x + (.010 * (bump(t, 6.1, .16) + bump(t, 6.35, .16)), 0, .004 * bump(t, 6.1, .2)), a); return p
def wake_up(t):
    u = t / 1.0; p = sleep_pose(1 - ease(u / .9)); p.face(open_=REST_OPEN * u, blink=1 - ease((u - .25) / .3) + .8 * bump(u, .75, .25), squint=.2 * u, ears=-.7 * (1 - u)); return p

BARK = 1.6
def bark(t):
    """Two barks: the chest pumps, the front bounces off the floor, the mouth snaps. (The app adds a head toss.)"""
    p = Pose(); b = bump(t, .14, .26) + bump(t, .49, .26); w = bump(t, .02, .16) + bump(t, .37, .16); breathe(p, t, 1.6, .6)
    p.move("Body", z=.012 * b - .010 * w, x=-.012 * b + .006 * w); p.turn("Body", pitch=4.0 * b - 2 * w); p.scale("Belly", y=1 - .04 * b, z=1 - .03 * b)
    for s, k in SIDES: p.put_paw(f"FrontPaw.{s}", z=.020 * b, x=.004 * b)
    p.turn("Head", pitch=3 + 3 * b); p.face(open_=.15 + 1.15 * min(b, 1), ears=1.0 - 1.5 * b, squint=.35 * b, tongue=0); return p

ALERT = 4.0
def alert(t):
    """Stops and stares: tall, ears up, mouth shut, leaning in a little."""
    p = Pose(); breathe(p, t, 2.0, .7); p.move("Body", x=.012, z=.006); p.turn("Neck", pitch=6); p.turn("Head", pitch=-2 + 1.0 * wave(t, 4.0), roll=0)
    p.face(open_=0, squint=0, blink=blinks(t, 2.9), ears=1.2); p.turn("Tail", pitch=14); return p

HAPPY = 0.8
def happy(t):
    """Whole-body wiggle, tippy taps, eyes closed with joy."""
    p = Pose(); s = lambda f=0: math.sin(TAU * (t / .4 - f))
    p.turn("Hips", yaw=13 * s(), roll=3 * s(.1)); p.move("Hips", y=.016 * s()); p.turn("Body", yaw=-3 * s(.05)); p.move("Body", z=-.010 + .006 * abs(s(.25))); p.turn("Chest", yaw=-6 * s(.08))
    p.turn("Neck", yaw=3 * s(.15)); p.turn("Head", pitch=7, roll=5 * math.sin(TAU * t / HAPPY), yaw=2 * s(.2)); p.turn("Tail", yaw=26 * s(.12)); p.turn("Tail", pitch=S.B.get("HAPPY_TAIL", 0))
    for n, f in (("L", 0), ("R", .5)): p.put_paw(f"FrontPaw.{n}", z=.030 * max(0, math.sin(TAU * (t / .4 - f)))**1.2, pitch=-14 * max(0, math.sin(TAU * (t / .4 - f))))
    p.face(open_=1, tongue=1, joy=1.0, ears=-1.0, pant=.8 * s(.3)); return p

HELD = 2.4
def held(t, smiling=False):
    """Hangs in the air, a bit surprised, paddling slowly."""
    p = Pose(); p.hang = 1.0; p.turn("Body", pitch=24); p.turn("Hips", pitch=12); p.turn("Neck", pitch=-8); p.turn("Head", pitch=-10, roll=4 * wave(t, HELD)); p.move("Belly", z=-.012)
    for f, x, sw in (("Front", -.02, .030), ("Back", -.03, .036)):
        for n, k in (("L", 0), ("R", .5)): a = TAU * (t / 1.2 - k - (.25 if f == "Back" else 0)); p.put_paw(f"{f}Paw.{n}", x=x + sw * math.sin(a), z=-.035 + .012 * math.cos(a), pitch=-28 + 10 * math.sin(a))
    if smiling: p.face(open_=.9, tongue=1, squint=.3, pant=.8 * wave(t, .4), blink=blinks(t, 1.7))
    else: p.face(open_=0, squint=0, blink=blinks(t, 1.7), ears=-.5)
    p.turn("Tail", pitch=-14); return p
def falling(t):
    p = Pose(); p.hang = 1.0; p.turn("Body", pitch=3)
    for f, x in (("Front", .07), ("Back", -.07)):
        for n, k in SIDES: a = TAU * t / 1.6 + k; p.put_paw(f"{f}Paw.{n}", x=.5 * x + .010 * math.sin(a), y=k * .02, z=-.02, pitch=-6)
    p.face(open_=0, squint=0, ears=1.0); p.turn("Tail", pitch=25); return p

LAND = 0.8
def land(t):
    """Paws down, the legs take the weight, then it simply stands up again."""
    p = Pose(); k = ease(t / .13) * (1 - ease((t - .17) / .45)); p.move("Body", z=-.062 * k); p.turn("Body", pitch=-1.5 * k); p.scale("Belly", y=1 + .05 * k, z=1 - .05 * k)
    p.turn("Neck", pitch=-4 * k); p.turn("Head", pitch=-3 * k)
    for n, y in SIDES: p.put_paw(f"FrontPaw.{n}", x=.010 * k, y=y * .008 * k); p.put_paw(f"BackPaw.{n}", x=-.006 * k, y=y * .008 * k)
    p.face(open_=REST_OPEN, squint=.20, blink=.8 * bump(t, .16, .3)); return p

def nose_down(p, k):
    """Front end down until the nose is near the floor."""
    if NEW: p.turn("Body", pitch=-8 * k); p.move("Body", z=-.045 * k, x=.012 * k); p.turn("Chest", pitch=-7 * k); p.turn("Neck", pitch=-50 * k); p.turn("Head", pitch=2 * k); p.move("Head", x=.02 * k, z=-.085 * k); return
    p.turn("Body", pitch=(-5 - 45 * S.TALL) * k); p.move("Body", z=(-.018 - .45 * S.TALL) * k, x=.015 * k); p.turn("Chest", pitch=-9 * k); p.turn("Neck", pitch=-34 * k); p.turn("Head", pitch=-2 * k); p.move("Head", x=.02 * k, z=-.075 * k)
EATING = 1.2
def eat(t):
    p = Pose(); nose_down(p, 1.0); c = .5 - .5 * math.cos(TAU * t / .3); p.turn("Head", pitch=2.5 * math.sin(TAU * t / .3), yaw=4 * wave(t, EATING), roll=3 * wave(t, EATING, .2)); p.face(open_=.15 + .5 * c, squint=.45, ears=-.3); return p
SNIFF = 4.0
def sniff(t):
    """Nose low, sweeping slowly, with quick little sniffs."""
    p = Pose(); nose_down(p, .92); quick = hold(t, .4, 1.8, .15) + hold(t, 2.4, 3.7, .15); a = steps(t, [(0.2, 13), (2.0, -12), (3.8, 0)], SNIFF, .9)
    p.turn("Neck", yaw=.5 * a); p.turn("Head", yaw=.5 * a, pitch=1.4 * math.sin(TAU * t * 5) * quick); p.scale("Chest", y=1 + .008 * math.sin(TAU * t * 5) * quick); p.face(open_=0, squint=.12, blink=blinks(t, 2.0), ears=.4); return p

BOW = 1.2
def bow(t):
    """Play bow: elbows down, bum up and wiggling."""
    p = Pose(); s = math.sin(TAU * t / .4); p.turn("Body", pitch=-15); p.move("Body", z=-.045, x=-.02); p.turn("Hips", yaw=10 * s, roll=2 * s); p.turn("Chest", yaw=-3 * s); p.turn("Neck", pitch=14); p.turn("Head", pitch=8, roll=6 * wave(t, BOW)); p.turn("Tail", yaw=26 * math.sin(TAU * (t / .4 - .12)), pitch=10)
    for n, k in SIDES: p.put_paw(f"FrontPaw.{n}", x=.115, y=k * .02); p.put_paw(f"BackPaw.{n}", x=-.01, y=k * .01)
    if NEW:
        p.turn("Body", pitch=-13); p.move("Body", z=-.055, x=-.02); p.turn("Neck", pitch=14); p.turn("Head", pitch=2); p.turn("Tail", pitch=S.B.get("HAPPY_TAIL", 0) * 1.2)
        for n, k in SIDES: p.put_paw(f"FrontPaw.{n}", x=.215, y=k * .02)
    p.face(open_=1, tongue=1, squint=.42, ears=.5, pant=.8 * s); return p

def trot(t):
    """Diagonal pairs, springy, head still and high."""
    p = Pose(); u = t / STEP; slow = math.sin(TAU * u / 4)
    for name, f in (("BackPaw.L", 0), ("FrontPaw.R", .03), ("BackPaw.R", .5), ("FrontPaw.L", .53)): paw_path(p, name, (u - f) % 1.0, .54, STRIDE, .062 if name[0] == "B" else .072, fold=46)
    s = lambda f=0: math.sin(TAU * (u - f)); c2 = lambda f=0: math.cos(2 * TAU * (u - f))
    p.move("Body", z=-.010 - .012 * c2(.10), y=.004 * s(.1)); p.turn("Body", roll=-1.2 * s(.1), pitch=.6 * c2(.3)); p.turn("Hips", roll=2.0 * s(.05), yaw=-2.4 * s(.3)); p.turn("Chest", yaw=1.8 * s(.5), roll=-1.2 * s(.2))
    p.turn("Neck", pitch=3 + .8 * c2(.3)); p.turn("Head", pitch=-1 - 1.0 * c2(.35), yaw=5 * slow); p.turn("Tail", pitch=4 * c2(.22), yaw=3 * s(.2)); p.face(open_=0, squint=.22, blink=blinks(t, .9)); return p

# --- The Shiba's own ways: light on its feet, proud, a bit cat-like. Replaces clips of the same name.
def shiba_idle(t):
    """Stands proud and still. Pants only now and then, and looks away as if it has better things to do."""
    p = Pose(); pant = 0; breathe(p, t, 3.0, .8); side = steps(t, [(0.6, 1), (5.8, -.8)], IDLE, .9)
    p.move("Body", y=.009 * side); p.turn("Body", roll=-1.0 * side); p.turn("Hips", roll=1.6 * side)
    away = steps(t, [(2.0, -26), (4.6, 6), (5.0, -26), (7.6, 0)], IDLE, .3); p.turn("Neck", yaw=.45 * away, pitch=2); p.turn("Head", yaw=.55 * away, pitch=steps(t, [(2.0, 5), (4.6, 0), (5.0, 6), (7.6, 0)], IDLE, .3))
    happy_pant(p, t, pant, squint=.22 + .22 * pant + .20 * hold(t, 2.1, 7.5, .3), blink=blinks(t, .8, 2.05, 4.62, 7.65, 11.5), ears=.35 * hold(t, 4.5, 5.1, .15))
    p.turn("Ear.R", pitch=-10 * bump(t, 3.4, .16)); return p

def shiba_side_eye(t):
    """Turns its head away, checks on you from the corner of its eye, turns away again."""
    p = Pose(); breathe(p, t, 3.0, .8); a = steps(t, [(0.3, 44), (2.4, 18), (3.3, 46), (5.3, 0)], LOOK, .36)
    p.turn("Neck", yaw=.45 * a, pitch=4); p.turn("Head", yaw=.55 * a, pitch=steps(t, [(0.3, 7), (2.4, -1), (3.3, 8), (5.3, 0)], LOOK, .36), roll=-5 * hold(t, 2.4, 3.3, .3))
    p.face(open_=0, squint=.50 * hold(t, .3, 5.4, .3) + .1, blink=blinks(t, .42, 3.4, 5.4), ears=.3); return p

def shiba_happy(t):
    """Airplane ears: folded out to the sides, eyes shut, chin up, rocking softly."""
    p = Pose(); w = math.sin(TAU * t / 1.2); breathe(p, t, 1.2, .6); p.turn("Head", pitch=11 + 1.5 * w, roll=5 * math.sin(TAU * t / 2.4)); p.turn("Neck", pitch=3); p.turn("Hips", yaw=4 * w); p.move("Body", y=.006 * w)
    p.face(open_=0, joy=1)
    for s, k in SIDES: p.turn(f"Ear.{s}", roll=-k * (58 + 3 * w), pitch=22)
    return p

def shiba_held(t):
    """Complains when picked up: goes stiff, tells you about it, then sulks."""
    p = Pose(); p.hang = 1.0; cry = hold(t, .15, 1.35, .14); w = math.sin(TAU * t / .6) * cry
    p.turn("Body", pitch=20 - 4 * cry, roll=2.5 * w); p.turn("Hips", pitch=8, yaw=5 * w); p.turn("Neck", pitch=-4 + 10 * cry); p.turn("Head", pitch=-8 + 18 * cry, yaw=-24 * (1 - cry) * ease((t - 1.5) / .4) * ease((3.0 - t) / .4))
    for f, x in (("Front", .05), ("Back", -.05)):
        for n, k in SIDES: p.put_paw(f"{f}Paw.{n}", x=x * (.4 + cry) + .010 * w * k, y=k * .02 * cry, z=-.02 + .02 * cry, pitch=-18 + 26 * cry)
    p.face(open_=1.15 * cry, squint=.35, joy=.75 * cry, ears=-2.2 * cry - .6); return p

GROOM = 4.0
def groom(t):
    """Sits and cleans a front paw like a cat."""
    p = sit_pose(1.0); breathe(p, t, 2.0); on = hold(t, .3, 3.6, .4); lick = math.sin(TAU * t * 2.2)
    p.put_paw("FrontPaw.R", x=.250 * on, y=.085 * on, z=(.440 + .016 * lick) * on, pitch=-12 * on); p.turn("Chest", roll=-3 * on, yaw=-3 * on)
    p.turn("Neck", pitch=-29 * on, yaw=-7 * on); p.turn("Head", pitch=(-15 + 5 * lick) * on, yaw=-7 * on, roll=7 * on); p.face(open_=.42 * on, tongue=on * (.55 + .35 * lick), joy=.8 * on, squint=.2, ears=-.3 * on); return p

def curl_pose(k):
    """From lying to curled up like a cinnamon roll: back in an arc, head resting by the back paws."""
    p = lie_pose(1.0); e = ease(k); p.hang = e; p.flat = 1.0; p.elbows_up += (S.B.get("CURL_ELBOWS", 1) - p.elbows_up) * e
    p.turn("Body", roll=-14 * e); p.move("Body", z=-CURL_DROP * e)
    p.turn("Hips", yaw=46 * e, pitch=-3 * e); p.turn("Chest", yaw=-44 * e, pitch=-6 * e); p.turn("Neck", yaw=-44 * e, pitch=-34 * e); p.turn("Head", yaw=-34 * e, pitch=20 * e, roll=10 * e); p.move("Head", z=-.15 * e, x=.02 * e)
    for s, y in SIDES:                                          # legs tucked in front of the belly
        a, _ = p.paw[f"FrontPaw.{s}"]; b, _ = p.paw[f"BackPaw.{s}"]; up = DROP["lie"] + .015
        p.paw[f"FrontPaw.{s}"] = (a * (1 - e) + (REST[N[f"FrontPaw.{s}"]] + (S.B.get("CURL_PAWS", (.10, .02))[0], -.02 - y * .03, up + S.B.get("CURL_PAWS", (.10, .02))[1])) * e, 0)
        p.paw[f"BackPaw.{s}"] = (b * (1 - e) + (REST[N[f"BackPaw.{s}"]] + (.20, -.05, up)) * e, 0)
    p.scale("Tail", x=1 - .10 * e, z=1 - .10 * e); p.turn("Tail", pitch=-34 * e, yaw=24 * e, roll=-30 * e); p.scale("Belly", y=1, z=1); return p
CURL_DROP = 0.0

# --- The Golden's own ways: everybody's friend.
def golden_idle(t):
    """Pants happily most of the time, looks around for someone to love, tilts its head."""
    p = Pose(); pant = 0; side = steps(t, [(0.4, 1), (4.6, -.8), (9.4, .1)], IDLE, 1.1); breathe(p, t, 3.0)
    p.move("Body", y=.012 * side, z=-.004); p.turn("Body", roll=-1.4 * side); p.turn("Hips", roll=2.0 * side, yaw=2.5 * wave(t, .75) * pant); p.turn("Chest", yaw=-1.0 * side)
    look = steps(t, [(0.6, 12), (3.0, -10), (5.4, 9), (8.4, 0)], IDLE, .28); p.turn("Neck", yaw=.4 * look, pitch=2 * pant); p.turn("Head", yaw=.6 * look, pitch=4 * pant)
    happy_pant(p, t, pant, tilt=16 * hold(t, 8.7, 11.2, .32), squint=.18 + .20 * pant, blink=blinks(t, .65, 3.05, 5.45, 8.45, 11.4), ears=.7 * hold(t, 8.5, 11.2, .2)); return p

PAW = 4.0
def give_paw(t):
    """Sits and offers you a paw, with a little wave."""
    p = sit_pose(1.0); breathe(p, t, 2.0); on = hold(t, .35, 3.5, .30); w = math.sin(TAU * t * 1.6) * on; beat = wave(t, 1 / 3.0) * on
    p.put_paw("FrontPaw.R", x=.255 * on, y=-.01 * on, z=(.315 + .030 * w) * on, pitch=(6 + 12 * w) * on); p.turn("Chest", roll=3 * on, pitch=2 * on); p.move("Body", y=.028 * on)
    p.turn("Neck", pitch=3 * on); p.turn("Head", pitch=4 * on, roll=12 * on); p.face(open_=on, tongue=on, squint=.2 + .25 * on, pant=beat, ears=.4 * on, blink=blinks(t, .3, 3.7)); return p

def golden_held(t):
    """Does not mind at all: hangs there, smiling."""
    return held(t, smiling=True)

SMILE = 14.0
def smile(t):
    """The Golden's favorite: sits, faces you and smiles. Tilts its head, wags slowly, shuts its mouth for a
    moment when something catches its eye, then smiles again."""
    p = sit_pose(1.0); shut = hold(t, 9.2, 10.9, .3); pant = 0; breathe(p, t, 2.8); beat = wave(t, SMILE / 40)
    tilt = 15 * hold(t, 3.0, 5.6, .4) - 13 * hold(t, 6.6, 8.8, .4) - 14 * hold(t, 11.3, 13.5, .4); p.turn("Tail", yaw=16 * wave(t, SMILE / 16) * (1 - .8 * shut)); p.turn("Hips", yaw=1.6 * wave(t, SMILE / 16, .1))
    p.turn("Chest", roll=.12 * tilt); p.turn("Neck", pitch=2 * pant, roll=.40 * tilt); p.turn("Head", pitch=2 + 1.2 * beat * pant, yaw=9 * shut, roll=tilt); p.move("Head", z=.002 * beat * pant)
    p.face(open_=.92 * pant, tongue=ease((pant - .2) / .8), squint=.42 * (1 - shut), pant=.8 * beat, ears=1.1 * shut - .2, blink=blinks(t, 1.6, 6.3, 9.0, 11.2)); return p

# --- The Corgi's own ways: short legs, big opinion, fluffy bottom.
WIGGLE = 5.0
def wiggle(t):
    """Stands with its bottom to you (the app turns it) and swings its hips: a long wiggle, a look, two short ones."""
    p = Pose(); breathe(p, t, 2.5); on = hold(t, .3, 2.0, .25) + hold(t, 3.3, 4.1, .18); s = lambda f=0: math.sin(TAU * (t / .36 - f)) * on
    p.turn("Hips", yaw=11 * s(), roll=5 * s(.12)); p.move("Hips", y=.014 * s()); p.turn("Body", yaw=-2.5 * s(.05)); p.turn("Chest", yaw=-4 * s(.08)); p.turn("Tail", yaw=24 * s(.12), pitch=-10 * on)
    p.move("Body", z=-.006 * on); p.turn("Head", roll=4 * s(.2), pitch=3); p.face(open_=REST_OPEN, squint=.3 + .2 * on, blink=blinks(t, 2.4), ears=.4 - .8 * on); return p

SPLOOT = 10.0
def sploot(t):
    """Flat on the belly with both back legs stretched out behind. Two bottom wiggles, then peace."""
    p = lie_pose(1.0, sploot=1.0); breathe(p, t, 3.333, 1.6); w = (hold(t, .4, 1.3, .2) + .7 * hold(t, 6.6, 7.2, .2)) * math.sin(TAU * t / .42)
    p.turn("Hips", yaw=6 * w, roll=4 * w); p.turn("Tail", yaw=18 * w); look = steps(t, [(1.6, 12), (4.4, -9), (8.6, 0)], SPLOOT, .3); p.turn("Neck", yaw=.4 * look, pitch=-4); p.turn("Head", yaw=.6 * look)
    p.face(open_=REST_OPEN, squint=.35, blink=max(blinks(t, 1.5, 8.7), .85 * hold(t, 4.8, 6.4, .5)), ears=-.2); return p

STYLES = {"golden": dict(Smile=(smile, SMILE, True), Idle=(golden_idle, IDLE, True), Held=(golden_held, HELD, True), GivePaw=(give_paw, PAW, True)),
          "corgi": dict(Wiggle=(wiggle, WIGGLE, True), Sploot=(sploot, SPLOOT, True)),
          "shiba": dict(Idle=(shiba_idle, IDLE, True), LookAround=(shiba_side_eye, LOOK, True), Happy=(shiba_happy, 2.4, True), Held=(shiba_held, 3.2, True), Groom=(groom, GROOM, True))}
if S.B["STYLE"] == "shiba": sleep_pose = curl_pose

# Lower each resting pose until the body just touches the floor.
def points(*bones): return np.nonzero((D["W"][:, 0] > 0) & np.isin(D["J"][:, 0], [N[b] for b in bones]))[0]
trunk_ = points("Hips", "Body", "Belly", "Chest")
rest = [("sit", lambda: sit_pose(1.0), trunk_[D["P"][trunk_, 0] < -.15]), ("lie", lambda: lie_pose(1.0), trunk_)]
if S.B["STYLE"] != "shiba": rest.append(("sleep", lambda: sleep_pose(1.0), trunk_))          # the Shiba's curl is lowered below
for key, make, pick in rest:
    for _ in range(12): DROP[key] += float(np.percentile(skin_points(make(), pick)[:, 2], .5)) + .006
    for _ in range(12): CURL_DROP += float(np.percentile(skin_points(sleep_pose(1.0), trunk_)[:, 2], 1)) + .010

# --- Follow-through: soft parts lag behind and bounce, worked out like small weights on springs.
def follow(poses, loop):
    dt, sub = 1 / FPS, 8; n = len(poses); solved = [p.solve() for p in poses]
    def track(bone, tip): return np.array([T[N[bone]] + G[N[bone]] @ tip for G, T, _, _ in solved])
    def pull(bone, tip):
        """The push a part feels, seen from its bone."""
        x = track(bone, tip); x = np.concatenate([x[-3:], x, x[:3]]) if loop else np.concatenate([x[:1]] * 3 + [x] + [x[-1:]] * 3)
        a = (x[2:] - 2 * x[1:-1] + x[:-2]) / dt**2; a = np.stack([np.convolve(a[:, k], [.25, .5, .25], "valid") for k in range(3)], 1)[1:-1]
        return np.array([-solved[i][0][N[bone]].T @ a[i] for i in range(n)])
    def spring(f, hz, damp):
        w = TAU * hz; d = np.zeros(3); v = np.zeros(3); out = np.zeros((n, 3))
        for lap in range(4 if loop else 1):
            for i in range(n):
                out[i] = d; g = f[(i + 1) % n] if loop else f[min(i + 1, n - 1)]
                for q in range(sub): h = dt / sub; e = f[i] + (g - f[i]) * q / sub; v += (e - w * w * d - 2 * damp * w * v) * h; d = d + v * h
        return out
    drop = S.B.get("EAR_DROP")                                 # hanging ears swing slower and wider
    if "Ear2.L" in N:
        # Separate ears: each half hangs on its own soft spring and follows gravity when the head tilts. They swing out freely but not into the head.
        down = np.array([G[N["Head"]].T @ np.array([0, 0, -1.0]) for G, _, _, _ in solved])
        for s, k in SIDES:
            for bone, hz, damp, gain, fall, inside in ((f"Ear.{s}", 1.9, .42, .62, .55, .03), (f"Ear2.{s}", 2.5, .34, .70, .30, .16)):
                w = TAU * hz; tip = REST[N[bone]] - REST[N["Head"]] + np.array([0, 0, -.10]); d = spring(pull("Head", tip) * gain / .15 + down * fall * w * w, hz, damp)
                for p, (x, y, _) in zip(poses, d):
                    out = y * k; out = .55 * math.tanh(out / .55) if out > 0 else -inside * math.tanh(-out / inside); p.turn(bone, pitch=math.degrees(.35 * math.tanh(x / .35)), roll=k * math.degrees(out))
    for s, k in SIDES if "Ear2.L" not in N else ():
        up = REST[N[f"Ear.{s}"]] - REST[N["Head"]] + ((0, k * .06, -.20) if drop else (0, k * .04, .19))
        d = np.clip(spring(pull("Head", up), 2.9 if drop else 4.6, .20 if drop else .22) * (-.9 if drop else .8) / .19, -.6 if drop else -.45, .6 if drop else .45)
        for p, (x, y, _) in zip(poses, d): p.turn(f"Ear.{s}", pitch=-math.degrees(x), roll=-math.degrees(y))
    d = np.clip(spring(pull("Body", np.array([-.02, 0, -.15])), 4.2, .28), -.022, .022)
    for p, v in zip(poses, d): p.move("Belly", *(v * (.4, 1, 1)))
    d = np.clip(spring(pull("Head", np.array([.26, 0, -.18])), 3.6, .25) / .07, -.5, .5)
    for p, (x, y, z) in zip(poses, d): p.turn("Tongue2", pitch=math.degrees(x) * .8 * p.tongue_out, roll=-math.degrees(y) * .8 * p.tongue_out)
    return poses

CLIPS = [("Idle", idle, IDLE, True), ("LookAround", look_around, LOOK, True), ("Sniff", sniff, SNIFF, True), ("Walk", walk, 4 * STEP, True), ("Trot", trot, 4 * STEP, True), ("Run", run, RUN, True),
         ("Pant", pant_loop, PANT, True), ("SitDown", sit_down, SIT_IN, False), ("Sit", sit, SITTING, True), ("SitUp", sit_up, .6, False),
         ("LieDown", lie_down, .9, False), ("SitToLie", sit_to_lie, .9, False), ("Lie", lie, LYING, True), ("LieUp", lie_up, .8, False),
         ("FallAsleep", fall_asleep, 2.0, False), ("Sleep", sleep, 8.0, True), ("WakeUp", wake_up, 1.0, False),
         ("Bark", bark, BARK, True), ("Alert", alert, ALERT, True), ("Happy", happy, HAPPY, True), ("Held", held, HELD, True), ("Falling", falling, 1.6, True), ("Land", land, LAND, False), ("Eat", eat, EATING, True), ("Bow", bow, BOW, True)]
own = dict(STYLES.get(S.B["STYLE"], {}))
CLIPS = [(n, *own.pop(n)) if n in own else (n, *rest) for n, *rest in CLIPS] + [(n, *v) for n, v in own.items()]

if os.environ.get("CLIPS"): exec(compile(open(os.environ["CLIPS"]).read(), os.environ["CLIPS"], "exec")); CLIPS = STICKERS      # other movements for the same dog (tools/stickers)

# --- Write model.bin and model.json (y up: x, z, -y)
Y = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]], float)
def quat(m):
    w = math.sqrt(max(0, 1 + m[0, 0] + m[1, 1] + m[2, 2])) / 2
    if w > 1e-3: return ((m[2, 1] - m[1, 2]) / (4 * w), (m[0, 2] - m[2, 0]) / (4 * w), (m[1, 0] - m[0, 1]) / (4 * w), w)
    x = math.sqrt(max(0, 1 + m[0, 0] - m[1, 1] - m[2, 2])) / 2; y = math.sqrt(max(0, 1 - m[0, 0] + m[1, 1] - m[2, 2])) / 2
    z = math.sqrt(max(0, 1 - m[0, 0] - m[1, 1] + m[2, 2])) / 2
    v = [x, y, z]; i = int(np.argmax(v)); s = [1, 1, 1]
    for j in range(3):
        if j != i and m[i, j] + m[j, i] < 0: s[j] = -1
    return (v[0] * s[0], v[1] * s[1], v[2] * s[2], w)

def local_frame(p):
    """T, R, S per bone. The app inherits size from parent to child; ours does not, so undo it."""
    _, _, L, O = p.solve(); f = []; total = {}
    for i in range(len(N)):
        a = S.PARENTS[i]; inh = total.get(a, np.ones(3)); own = p.size[i]; total[i] = own
        f += [*(Y @ O[i]), *quat(Y @ L[i] @ Y.T), *(np.abs(Y @ (own / inh)))]
    return f

frames, clips, at = [], [], 0
for name, fn, length, loop in CLIPS:
    n = round(length * FPS); poses = follow([fn(i / FPS) for i in range(n if loop else n + 1)], loop); rows = [local_frame(q) for q in poses]
    if loop: rows.append(rows[0])
    clips.append(dict(name=name, start=at / FPS, end=(at + n) / FPS, frames=n + 1)); frames += rows; at += n + 1
P, NN = D["P"] @ Y.T, D["N"] @ Y.T; C = np.clip(D["C"], 0, 1); srgb = np.where(C <= .0031308, C * 12.92, 1.055 * C**(1 / 2.4) - .055)
nv = len(P); v = np.zeros(nv, dtype=[("p", "<3f4"), ("n", "<3f4"), ("w", "<4f4"), ("j", "<4u2"), ("m", "<u2", 2), ("c", "u1", 4)])
v["p"], v["n"], v["w"], v["j"] = P, NN, D["W"], D["J"]; v["c"][:, :3] = np.round(srgb * 255); v["c"][:, 3] = np.clip(D["G"], 0, 1) * 255; v["m"][:, 0] = D["M"]                 # 1: long hair, 2: inside of the mouth, 3: face
FACE = {} if getattr(S, "FACE_CENTER", None) is None else dict(faceCenter=[float(x) for x in Y @ np.array(S.FACE_CENTER)])      # the hair on the face fans out from here
bind = []
for i in range(len(N)): t = -(Y @ REST[i]); bind += [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, *t, 1]
os.makedirs(out_dir, exist_ok=True); T = D["T"].astype("<u4").ravel()
with open(f"{out_dir}/model.bin", "wb") as f:
    f.write(b"DFM2" + struct.pack("<5I", nv, len(T), len(N), len(frames), v.dtype.itemsize)); f.write(v.tobytes()); f.write(T.tobytes())
    f.write(np.array(bind, "<f4").tobytes()); f.write(np.array(frames[0], "<f4").tobytes()); f.write(np.array(frames, "<f4").tobytes())
json.dump(dict(format="desktop-friends-model", version=2, fps=FPS, frameCount=len(frames), timelineDuration=len(frames) / FPS, vertexCount=nv, indexCount=len(T), triangles=len(T) // 3,
               bounds=dict(min=[float(x) for x in P.min(0)], max=[float(x) for x in P.max(0)]), materials=[dict(name="Paint", color="#FFFFFF"), dict(name="Hair", color="#FFFFFF"), dict(name="Mouth", color="#FFFFFF")] + ([dict(name="Face", color="#FFFFFF")] if FACE else []),
               joints=S.NAMES, parents=S.PARENTS, clips=clips, **FACE), open(f"{out_dir}/model.json", "w"), indent=1)
print("wrote", out_dir, "frames", len(frames), "stride", v.dtype.itemsize, "drops", {k: round(v, 3) for k, v in DROP.items()})
