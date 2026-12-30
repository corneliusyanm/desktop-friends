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

parts = []          # (points, triangles, normals, linear colors, gloss, weights)
one = lambda n, name: np.eye(len(S.NAMES))[[S.NAMES.index(name)] * n]
level = getattr(S, "level", lambda v: v)                    # the newer dogs' heads are tilted a little
flat = lambda n, hexc: np.tile(S.lin(hexc), (n, 1))

# Skin
lo, hi = getattr(S, "BOUNDS", ([-0.80, -0.42, -0.04], [0.95, 0.42, 1.20]))
P, Q = grid_mesh(S.skin, lo, hi, S.B.get("GRID", 0.0042))
P = P.astype(F); h = S.hs(P); hm = S.mir(h)
inhead = 1 - S.sm(-.03, .05, S.head(h) * S.HEAD - S.body(P))
g, xr, _ = S.mouth(h); o, a = S.eye_opening(hm)
detail = np.maximum((1 - S.sm(.004, .020, np.abs(g))) * (xr > -.02) * (np.abs(h[:, 1]) < .11), (1 - S.sm(.004, .020, np.abs(o))) * (a > 0) * (S.ln(hm - S.A(*S.EYE_AT)) < .055))
if S.B.get("GRID"): detail = np.maximum(detail * 1.5, 1.2 * (1 - S.sm(.002, .012, np.abs(S.nose_edge(h)))))
# Colors live on the points, so keep more of them where the paint changes.
C = np.clip(S.paint(P), 0, 1)**(1 / 2.2 if "TAN" in S.B else 1); e = np.concatenate([Q[:, [0, 1]], Q[:, [1, 2]]]); change = np.zeros(len(P))
np.maximum.at(change, e[:, 0], np.abs(C[e[:, 0]] - C[e[:, 1]]).max(1)); np.maximum.at(change, e[:, 1], change[e[:, 0]])
edge = S.sm(.008, .045, change)
P, T = decimate(P, Q, TRIS, np.clip(0.30 * inhead + detail * inhead + 0.55 * edge, 0, 1) if S.B.get("GRID") is None else np.clip(.30 + .10 * inhead + .50 * np.clip(detail, 0, 1.5) * inhead + .25 * edge, 0, 1))
W = S.face_weights(P, smooth(S.body_weights(P), T, len(P), S.B.get("SOFT", 6)))
hairy = bool(S.B.get("HAIR"))                 # long hair: the last number is its length instead of the gloss
parts.append((P, T, normals(S.skin, P), S.paint(P), np.where(S.in_mouth(P), 0, np.where(S.is_nose(P), S.gloss(P), S.hair_length(P))) if hairy else np.zeros(len(P)), W)); wet = S.in_mouth(P); bare = S.is_nose(P) if hairy else np.zeros(len(P), bool)

# Tongue: the tip has its own bone
c, a, b = getattr(S, "TONGUE_BOX", (S.from_head(S.MUZZLE_TIP, 0, -0.13), (-0.16, -0.08, -0.12), (0.09, 0.08, 0.10)))
P, Q = grid_mesh(S.tongue, list(c + np.array(a)), list(c + np.array(b)), 0.0024 if S.B.get("GRID") else 0.004)
P, T = decimate(P.astype(F), Q, 1400 if S.B.get("GRID") else 500); x = S.hs(P)[:, 0]
w = (S.sm(S.MUZZLE_TIP - .030, S.MUZZLE_TIP - .002, x) if hairy else S.sm(S.MUZZLE_TIP - .002, S.MUZZLE_TIP + .030, x))[:, None]
parts.append((P, T, normals(S.tongue, P), flat(len(P), S.TONGUE), np.full(len(P), .16 if S.B.get("GRID") else .35), one(len(P), "Tongue1") * (1 - w) + one(len(P), "Tongue2") * w))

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

nose = (S.MUZZLE_TIP + 0.027, 0, -0.021)
if not hairy: ball(nose, [v * S.NOSE_SIZE for v in (.024, .036, .024)], np.eye(3), S.NOSE_COLOR, .8, "Head")       # the new builder has the nose in its skin
for name, s in (("L", 1), ("R", -1)):
    M = np.array([1, s, 1]); c = np.array(S.EYE_AT) * M; e = S.EYES
    B = np.array([S.GAZE, S.GAZE_SIDE, S.GAZE_UP]) * M; B[1] *= s      # forward, left, up
    look = np.array([1, .30 * s, .03]); look /= np.linalg.norm(look)
    side = np.cross([0, 0, 1], look); side /= np.linalg.norm(side); L = np.array([look, side, np.cross(look, side)])
    ball(c, [.0315 * e] * 3, L, S.IRIS, S.B.get("EYE_GLOSS", .9), "Head")
    ball(c + L[0] * .0008, [.0318 * e, .0215 * e, .0215 * e], L, S.PUPIL, S.B.get("EYE_GLOSS", .9), "Head")
    for off, r in S.B.get("GLINTS", (((-.0095, .0105), .0072), ((.0085, -.0095), .0036))):  # painted shine
        f = np.sqrt(.0318**2 - off[0]**2 - off[1]**2)
        out_ = L[0] * f + L[1] * off[0] + L[2] * off[1]; up = np.cross(out_, L[1]); up /= np.linalg.norm(up)
        flatly = np.array([out_ / np.linalg.norm(out_), np.cross(up, out_ / np.linalg.norm(out_)), up])        # lies on the eye
        ball(c + out_ * e * .985, [.0012, r * e, r * e], flatly, "FFFFFF", 2.0, "Head", rings=4, segs=10)
    # Lids: shells that turn around the eye's side axis. Built closed; motion.py opens them.
    # Made as a grid whose first row is the lid's edge, so the closed eye is one clean curve.
    for bone, sg in (("LidTop", 1), ("LidLow", -1)):
        up = np.radians([-50, -44, -39, -34, -26, -14, 2, 20, 40, 62, 86, 110, 128]); across = np.radians(np.linspace(-84, 84, 17))
        U, A = np.meshgrid(up, across, indexing="ij"); d = np.stack([np.cos(A) * np.cos(U), np.sin(A), sg * np.cos(A) * np.sin(U)], -1).reshape(-1, 3)
        rows, cols = U.shape; q = (np.arange(rows - 1)[:, None] * cols + np.arange(cols - 1)).ravel()
        t = np.concatenate([np.stack([q, q + 1, q + cols], 1), np.stack([q + 1, q + cols + 1, q + cols], 1)])
        edge = (1 - S.sm(-43, -36, np.degrees(U).ravel()))[:, None]; lash = S.lin(S.B.get("LASH", S.DARK))
        p = d * (.0342 if sg > 0 else .0349) * e @ B + c; n_ = d @ B; n_ /= np.linalg.norm(n_, axis=1, keepdims=True)
        at = (S.HEAD_AT + level(p) * S.HEAD).astype(F); shut = U.ravel() + np.radians(55 if sg > 0 else 37); q = np.stack([np.cos(A).ravel() * np.cos(shut), np.sin(A).ravel(), sg * np.cos(A).ravel() * np.sin(shut)], -1) * .036 * e @ B + c      # where the lid sits when shut
        fur = S.paint((S.HEAD_AT + level(q) * S.HEAD).astype(F), eyes=False) if hasattr(S, "level") else S.lin(S.COAT)      # shut lids look like the fur around them
        if S.B.get("PAINT") == "shiba" and sg > 0: fur = S.lin(S.COAT)
        parts.append((at, t, level(n_), fur * (1 - edge) + lash * edge, np.full(len(d), .02 if hasattr(S, "level") else 0.0), one(len(d), f"{bone}.{name}")))

n = 0; idx = []
for p in parts: idx.append(p[1] + n); n += len(p[0])
cat = lambda i: np.concatenate([p[i] for p in parts])
W = cat(5); order = np.argsort(-W, axis=1)[:, :4]; w4 = np.take_along_axis(W, order, 1); w4 /= w4.sum(1, keepdims=True)
np.savez(out, M=np.concatenate([np.where(wet, 2, np.where(bare, 0, 1 if hairy else 0)), np.concatenate([np.full(len(p[0]), int(len(p[0]) == 221 and hasattr(S, "level"))) for p in parts[1:]])]), P=cat(0), T=np.concatenate(idx), N=cat(2), C=cat(3), G=cat(4), J=order, W=w4)
print("vertices", n, "triangles", sum(len(p[1]) for p in parts), [len(p[1]) for p in parts][:3])
