"""Turns the math shapes into a light mesh with colors and bone weights (headless Blender):

    blender -b --factory-startup -noaudio --python tools/dogs/mesh.py -- <cache.npz> [triangles]

Slow part (about 20 s), so the result is cached; motion.py reads it.
"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bpy, bmesh
import numpy as np
import openvdb as vdb
import importlib
S = importlib.import_module("anatomy" if os.environ.get("DOG") in ("shiba", "golden") else "shape")      # the Corgi has its own builder

out, *rest = sys.argv[sys.argv.index("--") + 1:]
TRIS = int(rest[0]) if rest else S.B["TRIS"]
F = np.float32

def grid_mesh(f, lo, hi, step):
    n = np.ceil((np.array(hi) - lo) / step).astype(int)
    ax = [(lo[i] + np.arange(n[i]) * step).astype(F) for i in range(3)]; d = np.empty(n, dtype=F)
    k = 8; m = -(-n // k); mid = [lo[i] + (np.arange(m[i]) * k + (k - 1) / 2) * step for i in range(3)]          # blocks: only those near the surface are worked out in full
    rough = f(np.stack(np.meshgrid(*mid, indexing="ij"), -1).astype(F)); d[:] = np.repeat(np.repeat(np.repeat(rough, k, 0), k, 1), k, 2)[:n[0], :n[1], :n[2]]
    near = np.argwhere(np.abs(rough) < k * step * 2.2); o = np.stack(np.meshgrid(*[np.arange(k)] * 3, indexing="ij"), -1).reshape(-1, 3)
    for s in range(0, len(near), 1500):
        q = (near[s:s + 1500, None] * k + o).reshape(-1, 3); q = q[(q < n).all(1)]; d[tuple(q.T)] = f((np.array(lo) + q * step).astype(F))
    g = vdb.FloatGrid(1.0); g.copyFromArray(np.clip(d, -1, 1)); g.transform = vdb.createLinearTransform(voxelSize=step)
    pts, quads = g.convertToQuads(isovalue=0)
    return pts + np.array(lo), quads[:, ::-1]

def decimate(pts, faces, tris, keep=None):
    """Fewer triangles; `keep` (0...1 per point) protects detail such as the face."""
    me = bpy.data.meshes.new("m"); me.from_pydata(pts.tolist(), [], faces.tolist()); me.update()
    ob = bpy.data.objects.new("m", me); bpy.context.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    ob.modifiers.new("t", "TRIANGULATE")
    dec = ob.modifiers.new("d", "DECIMATE"); dec.ratio = min(1, tris / (2 * len(faces)))
    if keep is not None:
        g = ob.vertex_groups.new(name="keep"); q = np.round(keep * 20).astype(int)
        for v in np.unique(q): g.add(np.nonzero(q == v)[0].tolist(), float(v) / 20, "REPLACE")
        dec.vertex_group = "keep"; dec.invert_vertex_group = True; dec.vertex_group_factor = 1.0
    ob.modifiers.new("t2", "TRIANGULATE")
    ev = ob.evaluated_get(bpy.context.evaluated_depsgraph_get()).to_mesh()
    P = np.empty(len(ev.vertices) * 3, F); ev.vertices.foreach_get("co", P)
    T = np.empty(len(ev.polygons) * 3, np.int32); ev.polygons.foreach_get("vertices", T)
    return P.reshape(-1, 3), T.reshape(-1, 3)

def normals(f, P, e=0.003):
    n = np.stack([f(P + d) - f(P - d) for d in np.eye(3, dtype=F) * e], -1)
    return n / (np.linalg.norm(n, axis=1, keepdims=True) + 1e-9)

def smooth(W, T, count, rounds):
    e = np.concatenate([T[:, [0, 1]], T[:, [1, 2]], T[:, [2, 0]]]); e = np.concatenate([e, e[:, ::-1]])
    deg = np.bincount(e[:, 0], minlength=count)[:, None]
    for _ in range(rounds):
        s = np.zeros_like(W); np.add.at(s, e[:, 0], W[e[:, 1]]); W = 0.5 * W + 0.5 * s / np.maximum(deg, 1)
    return W

ears = []           # which parts are ears
parts = []          # (points, triangles, normals, linear colors, gloss, weights)
one = lambda n, name: np.eye(len(S.NAMES))[[S.NAMES.index(name)] * n]
faced = getattr(S, "FACE_CENTER", None) is not None         # the Golden: a face made for the front view
level = getattr(S, "level", lambda v: v)                    # the newer dogs' heads are tilted a little
flat = lambda n, hexc: np.tile(S.lin(hexc), (n, 1))

# Skin
lo, hi = getattr(S, "BOUNDS", ([-0.80, -0.42, -0.04], [0.95, 0.42, 1.20]))
P, Q = grid_mesh(S.skin, lo, hi, S.B["GRID"])
P = P.astype(F); h = S.hs(P); hm = S.mir(h)
inhead = 1 - S.sm(-.03, .05, S.head(h) * S.HEAD - S.body(P))
g, xr, _ = S.mouth(h); o, a = S.eye_opening(hm)
detail = np.maximum((1 - S.sm(.004, .020, np.abs(g))) * (xr > -.02) * (np.abs(h[:, 1]) < .11), (1 - S.sm(.004, .020, np.abs(o))) * (a > 0) * (S.ln(hm - S.A(*S.EYE_AT)) < .055))
detail = np.maximum(detail * 1.5, 1.2 * (1 - S.sm(.002, .012, np.abs(S.nose_edge(h)))))
if hasattr(S, "fine_detail"): detail = np.maximum(detail, S.fine_detail(h))
# Colors live on the points, so keep more of them where the paint changes.
C = np.clip(S.paint(P), 0, 1)**(1 / 2.2 if "TAN" in S.B else 1); e = np.concatenate([Q[:, [0, 1]], Q[:, [1, 2]]]); change = np.zeros(len(P))
np.maximum.at(change, e[:, 0], np.abs(C[e[:, 0]] - C[e[:, 1]]).max(1)); np.maximum.at(change, e[:, 1], change[e[:, 0]])
edge = S.sm(.008, .045, change)
P, T = decimate(P, Q, TRIS, np.clip(.30 + .10 * inhead + .50 * np.clip(detail, 0, 1.5) * inhead + .25 * edge, 0, 1))
W = S.face_weights(P, smooth(S.body_weights(P), T, len(P), S.B.get("SOFT", 6)))
skin_points = P; wet, bare = S.in_mouth(P), S.is_nose(P)           # everything else is fur: there the last number is the hair length instead of the gloss
parts.append((P, T, normals(S.skin, P), S.paint(P), np.where(wet, 0, np.where(bare, S.gloss(P), S.hair_length(P))), W))

# Tongue: the tip has its own bone
c, a, b = getattr(S, "TONGUE_BOX", (S.from_head(S.MUZZLE_TIP, 0, -0.13), (-0.16, -0.08, -0.12), (0.09, 0.08, 0.10)))
P, Q = grid_mesh(S.tongue, list(c + np.array(a)), list(c + np.array(b)), S.B.get("TONGUE_GRID", 0.0024))
P, T = decimate(P.astype(F), Q, 3600 if "TONGUE_GRID" in S.B else 1400)
if "TONGUE_GRID" in S.B: P = smooth(P.astype(np.float64), T, len(P), 5).astype(F)      # its thin edge comes out of the grid like a saw
x = S.hs(P)[:, 0]
bend = getattr(S, "TONGUE_BEND", S.MUZZLE_TIP); w = S.sm(bend - .030, bend - .002, x)[:, None]
pink = flat(len(P), S.TONGUE)
if faced: y = np.abs(S.hs(P)[:, 1]); pink = pink * (1 - .17 * np.exp(-(y / .008)**2) - .28 * (1 - S.sm(bend - .110, bend - .010, x)))[:, None]      # a soft line down the middle, darker toward the throat
parts.append((P, T, normals(S.tongue, P), pink, np.full(len(P), .16), one(len(P), "Tongue1") * (1 - w) + one(len(P), "Tongue2") * w))

# Hanging ears that are parts of their own: the first bone swings the ear, the second one its lower half
for name, s in (("L", 1), ("R", -1)) if getattr(S, "EAR_PARTS", False) else ():
    f = S.ear_part(s); P, Q = grid_mesh(f, *S.ear_box(s), .0022); P, T = decimate(P.astype(F), Q, 2600); P = smooth(P.astype(np.float64), T, len(P), 4).astype(F)
    t = S.ear_along(P); root = S.sm(.02, .20, t); low = S.sm(.30, .80, t); W = one(len(P), "Head") * (1 - root)[:, None] + one(len(P), f"Ear.{name}") * (root * (1 - low))[:, None] + one(len(P), f"Ear2.{name}") * (root * low)[:, None]
    n_ = normals(f, P); k = S.sm(.12, .42, t)[:, None]; n_ = normals(S.skin, P) * (1 - k) + n_ * k; n_ /= np.linalg.norm(n_, axis=1, keepdims=True)      # lit like the skull where it starts, so no edge shows there
    ears.append(len(parts)); parts.append((P, T, n_, S.paint_ear(P), S.B["HAIR"] * (.5 + .5 * t), W))

def ball(center, radii, basis, color, gloss, bone, keep=None, rings=10, segs=16):
    """Ellipsoid in head space. `basis` rows are its axes. `keep(direction)` cuts it."""
    bm = bmesh.new(); bmesh.ops.create_uvsphere(bm, u_segments=segs, v_segments=rings, radius=1)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    d = np.array([v.co[:] for v in bm.verts]); t = np.array([[v.index for v in f.verts] for f in bm.faces]); bm.free()
    d = d[:, [2, 0, 1]]; t = t                                        # poles along the first axis
    p = (d * np.array(radii)) @ basis + np.array(center); n = (d / np.array(radii)) @ basis; n /= np.linalg.norm(n, axis=1, keepdims=True)
    if keep is not None: t = t[keep(d)[t].all(1)]
    col = color(d) if callable(color) else flat(len(d), color)
    parts.append(((S.HEAD_AT + level(p) * S.HEAD).astype(F), t, level(n), col, np.full(len(d), gloss), one(len(d), bone)))

def eyeball(c, e, L):
    """An iris that gets lighter toward the pupil and toward the bottom, a round pupil, a dark ring around it,
    dark corners, and the shadow of the upper lid."""
    size = S.B["PUPIL_SIZE"]; dark, low, high = S.B.get("LID_SHADE", (.55, .18, .58))      # how dark the shadow is, and where it starts and ends
    def color(d):
        away = np.arccos(np.clip(d[:, 0], -1, 1)); mix = lambda c, to, w: c * (1 - w[:, None]) + S.lin(to) * w[:, None]
        spokes = .10 * np.sin(np.arctan2(d[:, 2], d[:, 1]) * 11 + 1.3) * S.sm(size, size + .15, away)
        col = mix(flat(len(d), S.B["IRIS"]), S.B["IRIS_LIGHT"], np.clip((1 - S.sm(size, .88, away)) * .60 + .55 * S.sm(.05, .60, -d[:, 2]) + spokes, 0, 1))
        col = mix(col, S.B["LINER"], .90 * S.sm(.80, .98, away)); col = mix(col, S.PUPIL, 1 - S.sm(size - .05, size + .05, away))
        return col * (1 - dark * S.sm(low, high, d[:, 2]))[:, None]
    ball(c, [.0315 * e] * 3, L, color, S.B["EYE_GLOSS"], "Head", rings=44, segs=36)

def liner(c, e, B, bone):
    """The dark rim of the lids as one clean band on the skin: thicker above, running into the inner corner."""
    W, full = S.EYE_SHAPE; f = np.linspace(0, 2 * np.pi, 72, endpoint=False); s_, c_ = np.sin(f), np.cos(f)      # 0 = outer corner, pi = inner corner
    lid = np.where(s_ > 0, S.LID_UP, S.LID_LOW); u = W * c_; v = np.sign(s_) * lid * np.abs(s_)**(2 * full) + S.EYE_TILT * u
    n = np.stack([c_ / W, s_ / lid], 1); n /= np.linalg.norm(n, axis=1, keepdims=True); near = lambda at, w: np.exp(-((np.abs(f - at) if at else np.minimum(f, 2 * np.pi - f)) / w)**2)
    wide = S.B["RIM_WIDTH"] * (np.where(s_ > 0, .0038, .0021) + .0026 * near(np.pi, .34) + .0004 * near(0, .30)); drop = -.0016 * near(np.pi, .30)
    a = np.linspace(.075, .0, 90); rows, shade = [], []
    for k, lift, dark in ((-.0024, None, 1), (-.0016, .0002, 1), (-.0004, .0009, 1), (.04, .0010, 1), (.12, .0014, 1), (.34, .0013, .85), (.65, .0009, .38), (1.0, .0002, 0)):      # solid at the rim, fading into the fur
        o = (np.full(len(f), k) if lift is None else (k * wide if k >= 0 else np.full(len(f), k)))[:, None]; q = np.stack([u, v + (0 if lift is None else max(k, 0) * drop)], 1) + n * o
        flat_ = (q[:, :1] * B[1] + q[:, 1:] * B[2]) * e
        # on the skin: the first hit coming from outside
        P_ = (c + flat_)[:, None] + a[None, :, None] * B[0]; hit = S.head(P_.reshape(-1, 3).astype(F), cut_mouth=False, cut_eyes=False).reshape(len(f), -1) < 0
        i = np.argmax(hit, 1); depth = np.where(hit.any(1), a[i], .03 * e)
        if lift is None: depth = np.sqrt(np.maximum(.0318**2 - (q**2).sum(1), .0)) * e              # down to the eyeball
        at = c + flat_ + depth[:, None] * B[0]
        if lift: at = at + normals(lambda x: S.head(x, cut_mouth=False, cut_eyes=False), at.astype(F)) * lift      # straight off the skin; toward the viewer it would slide along the steep nose
        rows.append(at); shade.append(np.full(len(f), dark, float))
    m = len(f); p = np.concatenate(rows); q = np.arange(m); r = (q + 1) % m; t = []
    for k in range(len(rows) - 1): t += [np.stack([q + k * m, r + k * m, q + (k + 1) * m], 1), np.stack([r + k * m, r + (k + 1) * m, q + (k + 1) * m], 1)]
    t = np.concatenate(t); x = p[t]; facing = np.cross(x[:, 1] - x[:, 0], x[:, 2] - x[:, 0]) @ B[0]; t = np.where((facing < 0)[:, None], t[:, [0, 2, 1]], t)
    n_ = normals(lambda x: S.head(x, cut_mouth=False, cut_eyes=False), p.astype(F))
    parts.append(((S.HEAD_AT + level(p) * S.HEAD).astype(F), t, level(n_), (lambda w, fur: fur * (1 - w) + S.lin(S.B["LINER"]) * w)(np.concatenate(shade)[:, None], S.paint((S.HEAD_AT + level(p) * S.HEAD).astype(F), eyes=False)), np.zeros(len(p)), one(len(p), bone)))

def plug(c, e, B, bone):
    """Fur that closes the socket while the eye is shut (it hides inside the eyeball otherwise). Needed where the
    skin rises steeply next to the nose, so the lids alone leave a gap."""
    W, full = S.EYE_SHAPE; f = np.linspace(0, 2 * np.pi, 48, endpoint=False); s_, c_ = np.sin(f), np.cos(f); u = W * c_; v = np.sign(s_) * np.where(s_ > 0, S.LID_UP, S.LID_LOW) * np.abs(s_)**(2 * full) + S.EYE_TILT * u
    size = [0, .25, .5, .72, .9, 1.02, 1.14]; a = np.linspace(.085, .0, 120); rows = []
    for k in size:
        flat_ = (k * u[:, None] * B[1] + k * v[:, None] * B[2]) * e; P_ = (c + flat_)[:, None] + a[None, :, None] * B[0]
        hit = S.head(P_.reshape(-1, 3).astype(F), cut_mouth=False, cut_eyes=False).reshape(len(f), -1) < 0; at = c + flat_ + np.where(hit.any(1), a[np.argmax(hit, 1)], .03 * e)[:, None] * B[0]
        rows.append(at + normals(lambda x: S.head(x, cut_mouth=False, cut_eyes=False), at.astype(F)) * (.0009 if k < 1.1 else -.0004))
    m = len(f); p = np.concatenate(rows); q = np.arange(m); r = (q + 1) % m
    t = np.concatenate([np.stack(x, 1) for k in range(len(size) - 1) for x in ((q + k * m, q + (k + 1) * m, r + k * m), (r + k * m, q + (k + 1) * m, r + (k + 1) * m))])
    x = p[t]; n_ = normals(lambda x: S.head(x, cut_mouth=False, cut_eyes=False), p.astype(F)); facing = (np.cross(x[:, 1] - x[:, 0], x[:, 2] - x[:, 0]) * n_[t[:, 0]]).sum(1); t = np.where((facing < 0)[:, None], t[:, [0, 2, 1]], t)
    at = (S.HEAD_AT + level(p) * S.HEAD).astype(F); parts.append((at, t, level(n_), S.paint(at, eyes=False), np.zeros(len(p)), one(len(p), bone)))

def lash_line(c, e, B, bone, joy=False):
    """The soft curve of an eye shut in a blink or in sleep, thin at both ends. Happy eyes arch up instead."""
    W = S.EYE_SHAPE[0]; u = np.linspace(-1.02, .98, 26); arch = np.maximum(1 - u**2, 0); mid = (.0165 * arch**.8 - .0075 if joy else -.0095 * arch**.8) + S.EYE_TILT * u * W; half = .0004 + (.0019 if joy else .0013) * arch**.6; a = np.linspace(.085, .0, 120); rows = []
    for k in (-1.0, 0.0, 1.0):
        flat_ = ((u * W)[:, None] * B[1] + (mid + k * half)[:, None] * B[2]) * e; P_ = (c + flat_)[:, None] + a[None, :, None] * B[0]
        hit = S.head(P_.reshape(-1, 3).astype(F), cut_mouth=False, cut_eyes=False).reshape(len(u), -1) < 0; at = c + flat_ + np.where(hit.any(1), a[np.argmax(hit, 1)], .03 * e)[:, None] * B[0]
        rows.append(at + normals(lambda x: S.head(x, cut_mouth=False, cut_eyes=False), at.astype(F)) * (.0028 if k == 0 else .0022))
    m = len(u); p = np.concatenate(rows); q = np.arange(m - 1); t = np.concatenate([np.stack(x, 1) for k in (0, 1) for x in ((q + k * m, q + 1 + k * m, q + (k + 1) * m), (q + 1 + k * m, q + 1 + (k + 1) * m, q + (k + 1) * m))])
    x = p[t]; n_ = normals(lambda x: S.head(x, cut_mouth=False, cut_eyes=False), p.astype(F)); facing = (np.cross(x[:, 1] - x[:, 0], x[:, 2] - x[:, 0]) * n_[t[:, 0]]).sum(1); t = np.where((facing < 0)[:, None], t[:, [0, 2, 1]], t)
    parts.append(((S.HEAD_AT + level(p) * S.HEAD).astype(F), t, level(n_), flat(len(p), S.B["LASH"]), np.zeros(len(p)), one(len(p), bone)))

furry, soft = [], []      # parts that count as face fur, and parts without edge light (only on dogs with a "face")
lid_size = getattr(S, "lid_size", lambda up, side: .0342 if side > 0 else .0349)
for name, s in (("L", 1), ("R", -1)):
    M = np.array([1, s, 1]); c = np.array(S.EYE_AT) * M; e = S.EYES
    B = np.array([S.GAZE, S.GAZE_SIDE, S.GAZE_UP]) * M; B[1] *= s      # forward, left, up
    fine = "IRIS_LIGHT" in S.B                          # the Golden and the Corgi; the Shiba keeps its plain dark eyes
    look = np.array([1, (.34 if fine else .30) * s, .05 if fine else .03]); look /= np.linalg.norm(look)
    side = np.cross([0, 0, 1], look); side /= np.linalg.norm(side); L = np.array([look, side, np.cross(look, side)])
    if fine: soft.append(len(parts)); eyeball(c, e, L); furry.append(len(parts)); liner(c, e, B * np.array([[1], [s], [1]]), f"Rim.{name}")      # its side axis points outward on both eyes
    if f"Plug.{name}" in S.NAMES: Bo = B * np.array([[1], [s], [1]]); furry.append(len(parts)); plug(c, e, Bo, f"Plug.{name}"); lash_line(c, e, Bo, f"Lash.{name}"); lash_line(c, e, Bo, f"Joy.{name}", joy=True)
    if not fine:
        ball(c, [.0315 * e] * 3, L, S.IRIS, S.B.get("EYE_GLOSS", .9), "Head")
        ball(c + L[0] * .0008, [.0318 * e, .0215 * e, .0215 * e], L, S.PUPIL, S.B.get("EYE_GLOSS", .9), "Head")
    for off, r in S.B.get("GLINTS", (((-.0095, .0105), .0072), ((.0085, -.0095), .0036))):  # painted shine
        f = np.sqrt(.0318**2 - off[0]**2 - off[1]**2)
        out_ = L[0] * f + L[1] * off[0] + L[2] * off[1]; up = np.cross(out_, L[1]); up /= np.linalg.norm(up)
        flatly = np.array([out_ / np.linalg.norm(out_), np.cross(up, out_ / np.linalg.norm(out_)), up])        # lies on the eye
        if fine: ball(c + out_ * e * .990, [.0004, r * e * .85, r * e * 1.1], flatly, "FFFDF8" if r > .003 else "C9A886", 1.6 if r > .003 else .3, "Head", rings=6, segs=18)      # flat, a little taller than wide
        else: ball(c + out_ * e * .985, [.0012, r * e, r * e], flatly, "FFFFFF", 2.0, "Head", rings=4, segs=10)
    # Lids: shells that turn around the eye's side axis. Built closed; motion.py opens them.
    # Made as a grid whose first row is the lid's edge, so the closed eye is one clean curve.
    for bone, sg in (("LidTop", 1), ("LidLow", -1)):
        up = np.radians([-50, -44, -39, -34, -26, -14, 2, 20, 40, 62, 86, 110, 128]); across = np.radians(np.linspace(-84, 84, 17))
        U, A = np.meshgrid(up, across, indexing="ij"); d = np.stack([np.cos(A) * np.cos(U), np.sin(A), sg * np.cos(A) * np.sin(U)], -1).reshape(-1, 3)
        rows, cols = U.shape; q = (np.arange(rows - 1)[:, None] * cols + np.arange(cols - 1)).ravel()
        t = np.concatenate([np.stack([q, q + 1, q + cols], 1), np.stack([q + 1, q + cols + 1, q + cols], 1)])
        edge = (1 - S.sm(-43, -36, np.degrees(U).ravel()))[:, None]; lash = S.lin(S.B.get("LASH", S.DARK))
        p = d * np.reshape(lid_size(np.degrees(U).ravel(), sg), (-1, 1)) * e @ B + c; n_ = d @ B; n_ /= np.linalg.norm(n_, axis=1, keepdims=True)
        at = (S.HEAD_AT + level(p) * S.HEAD).astype(F); shut = U.ravel() + np.radians(55 if sg > 0 else 37); q = np.stack([np.cos(A).ravel() * np.cos(shut), np.sin(A).ravel(), sg * np.cos(A).ravel() * np.sin(shut)], -1) * .036 * e @ B + c      # where the lid sits when shut
        fur = S.paint((S.HEAD_AT + level(q) * S.HEAD).astype(F), eyes=False)      # shut lids look like the fur around them
        if hasattr(S, "lid_size"):                      # and catch the light like the skin around them: its normals, turned back to the open lid
            k = shut - U.ravel(); m_ = normals(lambda x: S.head(x, cut_mouth=False, cut_eyes=False), q.astype(F)) @ B.T; k = -k * sg; n_ = np.stack([m_[:, 0] * np.cos(k) - m_[:, 2] * np.sin(k), m_[:, 1], m_[:, 0] * np.sin(k) + m_[:, 2] * np.cos(k)], -1) @ B
        if S.B.get("PAINT") == "shiba" and sg > 0: fur = S.lin(S.COAT)
        if faced: fur = np.median(fur[np.abs(np.degrees(A).ravel()) < 40], 0) * .6 + S.lin(S.B["HEAD_COAT"]) * .4      # one even tone: happy, blinking and sleeping eyes put the lids in different spots
        furry.append(len(parts)); parts.append((at, t, level(n_), fur * (1 - edge) + lash * edge, np.full(len(d), .02), one(len(d), f"{bone}.{name}")))

if faced:
    for i in furry: p = parts[i]; parts[i] = (*p[:4], np.where(p[3].sum(1) < .20, 0, S.hair_length(p[0])), p[5])      # the dark rim itself stays smooth
kind = lambda i, p: (1 if i in ears else 3 if i in furry else 2 if i in soft else 0) if faced else int(len(p[0]) == 221)
n = 0; idx = []
for p in parts: idx.append(p[1] + n); n += len(p[0])
cat = lambda i: np.concatenate([p[i] for p in parts])
W = cat(5); order = np.argsort(-W, axis=1)[:, :4]; w4 = np.take_along_axis(W, order, 1); w4 /= w4.sum(1, keepdims=True)
np.savez(out, M=np.concatenate([np.where(wet, 2, np.where(bare, 0, np.where(S.on_face(skin_points), 3, 1) if faced else 1)), np.concatenate([np.full(len(p[0]), kind(i, p)) for i, p in enumerate(parts) if i])]), P=cat(0), T=np.concatenate(idx), N=cat(2), C=cat(3), G=cat(4), J=order, W=w4)
print("vertices", n, "triangles", sum(len(p[1]) for p in parts), [len(p[1]) for p in parts][:3])
