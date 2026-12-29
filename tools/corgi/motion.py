"""Moves the Corgi: poses every bone for every frame, then writes the app's model files.

    blender -b --factory-startup -noaudio --python tools/corgi/motion.py -- <cache.npz> <Resources/Models/corgi>

Takes a second, so movement can be tuned without rebuilding the mesh. Blender is used only
because it ships numpy. Bones have no turn of their own at rest, so all angles below are
around the dog's own axes: pitch + = nose up, yaw + = to its left, roll + = leans to its right.
"""
import json, math, os, struct, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np
import shape as S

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
        self.paw = {f"{f}Paw.{s}": (REST[N[f"{f}Paw.{s}"]].copy(), 0.0) for f in ("Front", "Back") for s, _ in SIDES}
    def turn(self, bone, **k): self.rot[N[bone]] = self.rot[N[bone]] @ turn(**k)
    def move(self, bone, x=0, y=0, z=0): self.off[N[bone]] += (x, y, z)
    def scale(self, bone, x=1, y=1, z=1): self.size[N[bone]] *= (x, y, z)
    def put_paw(self, name, x=0, y=0, z=0, pitch=0): self.paw[name] = (REST[N[name]] + (x, y, z), pitch)
    def face(self, smile=0.0, open_=0.0, tongue=0.0, blink=0.0, squint=0.0, tilt=0.0, ears=0.0, pant=0.0):
        """smile/open_/tongue/blink/squint 0...1. `pant` wiggles jaw and tongue (-1...1)."""
        self.turn("Jaw", pitch=JAW_SHUT * (1 - open_) - 3.0 * pant * open_)
        t = ease(tongue)
        self.move("Tongue1", x=-0.125 * (1 - t), z=0.004 * (1 - t)); self.scale("Tongue1", x=0.55 + 0.45 * t, y=0.6 + 0.4 * t, z=0.35 + 0.65 * t)
        self.turn("Tongue2", pitch=55 * (1 - t) + 7 * pant); self.scale("Tongue2", x=0.5 + 0.5 * t, z=0.3 + 0.7 * t + 0.06 * pant)
        for s, k in SIDES:
            axis = S.GAZE_SIDE * (1, k, 1) * k
            top = 100 * (1 - blink); low = 100 * (1 - squint)
            self.rot[N[f"LidTop.{s}"]] = R(axis, -top); self.rot[N[f"LidLow.{s}"]] = R(axis, low)
            self.turn(f"Ear.{s}", pitch=-ears * 12, roll=-k * ears * 5)
        self.turn("Head", roll=tilt)

    def solve(self):
        """Global turns and positions, with legs bent so the paws reach their spots."""
        n = len(N); G = [None] * n; T = np.zeros((n, 3)); L = [None] * n; O = np.zeros((n, 3))
        size = np.ones((n, 3)); reach = np.ones(n)
        def place(i, g=None):
            p = S.PARENTS[i]
            if p < 0: G[i] = self.rot[i]; T[i] = REST[i] + self.off[i]; L[i] = G[i]; O[i] = T[i]; return
            O[i] = (REST[i] - REST[p]) * reach[i] + self.off[i]; T[i] = T[p] + G[p] @ (O[i] * size[p])
            G[i] = G[p] @ self.rot[i] if g is None else g; L[i] = G[p].T @ G[i]
        for i, name in enumerate(S.NAMES):
            size[i] = self.size[i]
            if name.startswith(("Front", "Back")): continue
            place(i)
        for f in ("Front", "Back"):
            for s, _ in SIDES:
                paw = f"{f}Paw.{s}"; target, pitch = self.paw[paw]; Rp = turn(pitch=pitch)
                up, lo = N[f"{f}Upper.{s}"], N[f"{f}Lower.{s}"]; end = N[paw] if f == "Front" else N[f"BackHock.{s}"]
                goal = target if f == "Front" else target + Rp @ (REST[end] - REST[N[paw]])
                place(up); base = G[S.PARENTS[up]]
                a, b = base @ (REST[lo] - REST[up]), base @ (REST[end] - REST[lo]); la, lb = np.linalg.norm(a), np.linalg.norm(b)
                d = goal - T[up]; far = np.linalg.norm(d); u = d / far
                grow = min(max(far / ((la + lb) * 0.985), 1), 1.3); a, b, la, lb = a * grow, b * grow, la * grow, lb * grow   # legs may stretch a little
                reach[lo] = reach[end] = grow; dist = np.clip(far, abs(la - lb) + 1e-4, (la + lb) * 0.9995)
                bend = base @ np.array([-1.0 if f == "Front" else 1.0, 0, 0]); bend = bend - u * (bend @ u); bend /= np.linalg.norm(bend)
                c = (la * la + dist * dist - lb * lb) / (2 * la * dist); knee = u * la * c + bend * la * math.sqrt(max(1 - c * c, 0))
                place(up, align(a, knee) @ base); place(lo, align(b, u * dist - knee) @ base)
                if f == "Back": place(end, Rp @ np.eye(3))
                place(N[paw], Rp)
        return G, T, L, O

def skin_points(pose, pick):
    G, T, _, _ = pose.solve(); P = D["P"][pick]; q = np.zeros_like(P, dtype=float)
    for k in range(4):
        j = D["J"][pick, k]; w = D["W"][pick, k]
        q += w[:, None] * (np.einsum("nij,nj->ni", np.array(G)[j], (P - REST[j]) * pose.size[j]) + T[j])
    return q

JAW_SHUT = 15.0

# --- Movements. Each returns a Pose for time t.
def breathe(p, t, period, amount=1.0):
    b = wave(t, period); p.scale("Chest", y=1 + .014 * b * amount, z=1 + .010 * b * amount); p.scale("Belly", y=1 + .020 * b * amount, z=1 + .012 * b * amount)
    p.move("Neck", z=.003 * b * amount)

IDLE = 12.0
def idle(t):
    """Stands, breathes, shifts weight, blinks. For a few seconds it pants with its tongue out."""
    p = Pose(); pant = hold(t, 6.4, 10.4, .45); w = wave(t, IDLE)
    breathe(p, t, 3.0 if pant < .5 else 3.0)
    p.move("Body", y=.010 * w, z=-.003 + .003 * wave(t, 3.0)); p.turn("Body", roll=-1.3 * w)
    p.turn("Head", pitch=1.2 * wave(t, 3.0, .15) + 4 * pant, yaw=5 * wave(t, 6.0, .1) * (1 - pant), roll=0)
    tilt = 13 * hold(t, 3.2, 5.4, .4)
    beat = wave(t, 1 / 3.0) * pant
    if pant: p.move("Head", z=.004 * beat); p.scale("Belly", y=1 + .012 * beat)
    blink = max(bump(t, 1.6, .24), bump(t, 5.9, .24), bump(t, 6.15, .22), bump(t, 11.2, .24))
    p.face(open_=.95 * pant, tongue=ease((pant - .25) / .75), squint=.44 * pant, blink=blink, tilt=tilt, pant=beat,
           ears=.5 * hold(t, 3.1, 5.4, .3) - .3 * pant)
    p.turn("Ear.L", pitch=-9 * bump(t, 2.5, .2) - 7 * bump(t, 2.72, .18))
    return p

STEP = 0.6; STRIDE = 0.190; DUTY = 0.62
def walk(t):
    """Quick little steps with a waddle. Lateral sequence: back left, front left, back right, front right."""
    p = Pose(); u = t / STEP
    for name, ph in (("BackPaw.L", 0), ("FrontPaw.L", .25), ("BackPaw.R", .5), ("FrontPaw.R", .75)):
        k = (u - ph) % 1.0; back = name.startswith("Back")
        if k < DUTY: x = STRIDE * (.5 - k / DUTY); z = 0; pitch = -16 * ease((k / DUTY - .72) / .28)
        else:
            s = (k - DUTY) / (1 - DUTY); x = STRIDE * (-.5 + ease(s)); z = (.050 if back else .058) * math.sin(math.pi * s)**1.0
            pitch = -16 * (1 - ease(s / .45)) + 12 * math.sin(math.pi * max(0, (s - .4) / .6))
        p.put_paw(name, x=x, z=z, pitch=pitch)
    s = lambda ph=0: math.sin(TAU * (u + ph)); d = lambda ph=0: math.sin(2 * TAU * (u + ph))
    p.move("Body", y=.014 * s(.06), z=-.012 + .009 * d(.10)); p.turn("Body", roll=-3.2 * s(.06), yaw=2.2 * s(.30), pitch=.9 * d(.0))
    p.turn("Hips", yaw=-5.0 * s(.30), roll=3.4 * s(.10)); p.turn("Chest", yaw=2.6 * s(.30), roll=-1.6 * s(.05))
    p.move("Belly", z=.010 * d(-.06), y=.010 * s(-.10)); p.scale("Belly", z=1 + .02 * d(-.06))
    p.turn("Neck", pitch=2.0 * d(.02)); p.turn("Head", pitch=2 - 2.6 * d(.05), yaw=-1.5 * s(.30), roll=2.4 * s(.02))
    p.turn("Tail", yaw=10 * s(.12), pitch=8 * d(-.05))
    p.face(open_=.12, blink=0)
    for n, k in SIDES: p.turn(f"Ear.{n}", pitch=5.0 * d(-.10), roll=k * 2.0 * d(-.10))
    return p

SIT_PITCH = 19.0
def sit_pose(k, dip=0.0):
    """k: 0 standing, 1 sitting. The bum goes down and forward, the front paws stay."""
    p = Pose(); th = SIT_PITCH * k
    c = REST[N["Hips"]] - REST[N["Body"]]; drop = SIT_DROP * k
    p.turn("Body", pitch=th - 5 * dip)
    want = REST[N["Hips"]] + np.array([.075 * k, 0, -drop]); p.off[N["Body"]] = want - REST[N["Body"]] - turn(pitch=th - 5 * dip) @ c + (0, 0, -.012 * dip)
    p.turn("Hips", pitch=20 * k); p.turn("Chest", pitch=9 * k); p.turn("Neck", pitch=-9 * k + 4 * dip); p.turn("Head", pitch=-17 * k + 2 * dip)
    lift = math.sin(math.pi * min(k, 1)) if k < 1 else 0
    for s, y in SIDES:
        p.put_paw(f"BackPaw.{s}", x=.155 * k, y=y * .035 * k, z=.018 * max(lift, 0))
        p.put_paw(f"FrontPaw.{s}", x=.012 * k, y=-y * .012 * k)
    p.turn("Tail", pitch=-20 * k); p.scale("Belly", y=1 + .05 * k, z=1 + .02 * k); p.move("Belly", z=-.012 * k, x=-.01 * k)
    return p

SIT_IN = 0.8
def sit_down(t):
    """Small dip, bum drops, squashes a little, settles."""
    u = t / SIT_IN; dip = bump(u, .16, .32); k = ease((u - .12) / .60); over = bump(u, .78, .34)
    p = sit_pose(k + .045 * over, dip); p.scale("Hips", y=1 + .05 * over, z=1 - .05 * over); p.scale("Belly", y=1 + .05 * over, z=1 - .03 * over)
    p.face(open_=.12, blink=.9 * bump(u, .62, .36), ears=-.6 * bump(u, .75, .4)); return p

SITTING = 10.0
def sit(t):
    """Sits facing you, breathing. Closed smile first, then a happy pant."""
    p = sit_pose(1.0); pant = hold(t, 4.6, 9.2, .45); breathe(p, t, 2.5, 1.3); beat = wave(t, 1 / 3.0) * pant
    tilt = 15 * hold(t, 1.7, 4.0, .38)
    p.turn("Head", pitch=1.2 * wave(t, 2.5, .15) + 5 * pant, yaw=4 * wave(t, 5.0, .05) * (1 - pant)); p.turn("Chest", roll=.8 * wave(t, 5.0))
    p.move("Head", z=.004 * beat)
    p.face(open_=.12 * (1 - pant) + pant, tongue=ease((pant - .25) / .75), squint=.46 * pant, tilt=tilt, pant=beat,
           blink=max(bump(t, 1.2, .24), bump(t, 4.2, .24), bump(t, 9.6, .24)), ears=.6 * hold(t, 1.6, 4.0, .3) - .3 * pant)
    return p

# Lower the sitting hips until the bum just touches the floor.
SIT_DROP = 0.10
bum = np.nonzero((D["P"][:, 0] < -0.15) & (D["W"][:, 0] > 0) & np.isin(D["J"][:, 0], [N["Hips"], N["Body"], N["Belly"]]))[0]
for _ in range(12): SIT_DROP += float(np.percentile(skin_points(sit_pose(1.0), bum)[:, 2], .5)) + .006

CLIPS = [("Idle", idle, IDLE, True), ("Walk", walk, STEP, True), ("SitDown", sit_down, SIT_IN, False), ("Sit", sit, SITTING, True)]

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
    n = round(length * FPS); rows = [local_frame(fn(i / FPS)) for i in range(n)] + [local_frame(fn(0.0 if loop else length))]
    clips.append(dict(name=name, start=at / FPS, end=(at + n) / FPS, frames=n + 1)); frames += rows; at += n + 1
P, NN = D["P"] @ Y.T, D["N"] @ Y.T; C = np.clip(D["C"], 0, 1); srgb = np.where(C <= .0031308, C * 12.92, 1.055 * C**(1 / 2.4) - .055)
nv = len(P); v = np.zeros(nv, dtype=[("p", "<3f4"), ("n", "<3f4"), ("w", "<4f4"), ("j", "<4u2"), ("m", "<u2", 2), ("c", "u1", 4)])
v["p"], v["n"], v["w"], v["j"] = P, NN, D["W"], D["J"]; v["c"][:, :3] = np.round(srgb * 255); v["c"][:, 3] = np.clip(D["G"], 0, 1) * 255
bind = []
for i in range(len(N)): t = -(Y @ REST[i]); bind += [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, *t, 1]
os.makedirs(out_dir, exist_ok=True); T = D["T"].astype("<u4").ravel()
with open(f"{out_dir}/model.bin", "wb") as f:
    f.write(b"DFM2" + struct.pack("<5I", nv, len(T), len(N), len(frames), v.dtype.itemsize)); f.write(v.tobytes()); f.write(T.tobytes())
    f.write(np.array(bind, "<f4").tobytes()); f.write(np.array(frames[0], "<f4").tobytes()); f.write(np.array(frames, "<f4").tobytes())
json.dump(dict(format="desktop-friends-model", version=2, fps=FPS, frameCount=len(frames), timelineDuration=len(frames) / FPS, vertexCount=nv, indexCount=len(T), triangles=len(T) // 3,
               bounds=dict(min=[float(x) for x in P.min(0)], max=[float(x) for x in P.max(0)]), materials=[dict(name="Paint", color="#FFFFFF")],
               joints=S.NAMES, parents=S.PARENTS, clips=clips), open(f"{out_dir}/model.json", "w"), indent=1)
print("wrote", out_dir, "frames", len(frames), "stride", v.dtype.itemsize, "sit drop %.3f" % SIT_DROP)
