"""The Corgi's sticker movements. motion.py runs this file when CLIPS points at it.

Stickers show the feeling with the dog alone, so the face gets more to act with here than in the app:
eyes that look around and go wide, lids that slant, and mouth corners that move."""

# --- More bones: eyeballs, mouth corners, middle of the lips
def add_bone(name, at, pick, strength, parent="Head"):
    """A new bone. `strength` (0...1 per picked point) is taken from the bones the points had."""
    global REST, D
    S.NAMES.append(name); S.PARENTS.append(N[parent]); REST = np.vstack([REST, at]); S.REST = REST; N[name] = len(S.NAMES) - 1
    J, W = D["J"].copy(), D["W"].copy(); i = np.nonzero(pick)[0]; s = strength[i]; low = np.argmin(W[i], 1)
    W[i, low] = 0; W[i] *= ((1 - s) / np.maximum(W[i].sum(1), 1e-6))[:, None]; J[i, low] = N[name]; W[i, low] = s; D = {**D, "J": J, "W": W}
D = {k: D[k] for k in D.files}; P_, M_ = D["P"], D["M"]; skin_ = np.arange(len(P_)) < np.nonzero(D["M"] == 2)[0].max() + 1
for n, k in SIDES:
    c = REST[N[f"LidTop.{n}"]]; far = np.linalg.norm(P_ - c, axis=1); add_bone(f"Eye.{n}", c, (far < .0345 * S.EYES * S.HEAD) & (M_ == 0), np.ones(len(P_)))
LIPS_AT = {"Lip.L": (.666, .116, .716), "Lip.R": (.666, -.116, .716), "LipMid": (.752, 0, .678)}
for n, at in LIPS_AT.items():
    size = np.array([.115, .085, .075] if n != "LipMid" else [.06, .085, .040]); away = np.linalg.norm((P_ - np.array(at)) / size, axis=1); above = P_[:, 2] < .80
    lower = (D["W"] * (D["J"] == N["Jaw"])).sum(1) > .5                      # the lower lip keeps following the jaw
    for name, part, parent in ((n, ~lower, "Head"), (f"Low{n}", lower, "Jaw")): add_bone(name, np.array(at), (away < 1) & np.isin(M_, (1, 2)) & above & part, np.clip(1 - away**2, 0, 1)**2, parent)
for n, k in SIDES:                                                      # brows: the light spots above the eyes
    c = REST[N[f"LidTop.{n}"]] + np.array([.012, -.020 * k, .058]); away = np.linalg.norm((P_ - c) / np.array([.085, .052, .046]), axis=1); add_bone(f"Brow.{n}", c, (away < 1) & (M_ == 1), np.clip(1 - away**2, 0, 1)**1.5)

_face = Pose.face
def act(p, blink=0.0, wink=None, look=(0, 0), eye=1.0, slant=0.0, frown=0.0, small=0.0, brow=0.0, droop=0.0, **k):
    """The whole face. look: right and up in degrees (as the dog's own left and up). eye: size. slant: + sad (outer
    corners down), - angry. frown: mouth corners down. small: mouth pulled together. wink: "L" or "R". brow: + inner ends up (sad),
    - down (angry). droop: ears folded out and down."""
    _face(p, blink=blink, **k)
    if wink:
        q = Pose(); _face(q, joy=1.0)
        for b in ("LidTop", "LidLow", "Rim"): i = N[f"{b}.{wink}"]; p.rot[i], p.size[i] = q.rot[i], q.size[i]
    joy = k.get("joy", 0)
    for n, s in SIDES: p.turn(f"Ear.{n}", roll=-s * 52 * droop, pitch=20 * droop)
    for n, s in SIDES:
        g, axis = S.GAZE * (1, s, 1), S.GAZE_SIDE * (1, s, 1) * s; top, low, rim = N[f"LidTop.{n}"], N[f"LidLow.{n}"], N[f"Rim.{n}"]
        if joy < .05 and wink != n:
            # Half shut: only the upper lid moves, as a smooth cap over the rim, so its edge is one clean line.
            shut = ease((blink - .72) / .24); open_low = max(-50 + S.B.get("SQUINT", 100) * k.get("squint", 0), -50)
            p.rot[top] = R(g, -s * slant * (1 - shut)) @ R(axis, -(100 - 62 * blink - 14 * (1 - shut) * ease(blink / .3))); p.rot[low] = R(axis, 50 - (open_low * (1 - shut) - 5 * shut))
            for b, v in ((top, .80 + .36 * ease(blink / .12)), (low, (.80 if eye > 1.16 else 1.0) * (1 - shut) + 1.14 * shut), (rim, (.80 if eye > 1.16 else 1.0) * (1 - shut) + .84 * shut)): p.size[b] = np.full(3, v)
        p.rot[N[f"Eye.{n}"]] = turn(yaw=look[0], pitch=look[1]); p.scale(f"Eye.{n}", eye, eye, eye); p.off[N[f"Eye.{n}"]] += g * .010 * (eye - 1)
        raise_ = brow * (1 if eye <= 1.15 else .25); p.move(f"Brow.{n}", z=.024 * raise_ + .05 * max(eye - 1.0, 0), x=-.03 * max(eye - 1.0, 0), y=-s * .004 * raise_)
        for b in ("Lip", "LowLip"): p.move(f"{b}.{n}", z=-.046 * frown, y=-s * .030 * small, x=.022 * small - .004 * frown)
    for b in ("LipMid", "LowLipMid"): p.move(b, z=.005 * frown * (1 - min(k.get("open_", 0) * 3, 1)), x=.010 * small)


# --- Timing
D_ = lambda t, n, f=0.0: math.sin(TAU * (t / n - f))                    # a beat of n seconds
def wag(p, t, n=.4, big=30): p.turn("Tail", yaw=big * D_(t, n))
some_ = np.arange(0, len(P_), 23)
def on_floor(p):
    """Sets the dog down so that its lowest point touches the floor (for poses that do not stand on the paws)."""
    for _ in range(2): p.move("Body", z=-float(skin_points(p, some_)[:, 2].min()))
    return p

def st_hi(t):                                                           # 2.0 s, pops up from below (sticker.swift moves it)
    p = sit_pose(1.0); up = hold(t, .20, 1.80, .30); p.turn("Head", roll=10 * D_(t, 2.0, .2) + 3 * D_(t, .5) * up, pitch=4); wag(p, t); act(p, open_=.95 * up, tongue=.9 * up, squint=.25, pant=.6 * D_(t, .25), ears=.9 - .7 * up + .3 * D_(t, .5), eye=1.06); return p
def st_love(t):                                                         # 1.6 s, rubs its head against you
    p = sit_pose(1.0); b = D_(t, 1.6); p.turn("Body", pitch=-5, roll=5 * b); p.move("Body", x=.03, y=.012 * b); p.turn("Neck", roll=7 * b, yaw=9 * D_(t, 1.6, .1)); p.turn("Head", roll=13 * D_(t, 1.6, .06), yaw=8 * D_(t, 1.6, .12), pitch=9 + 3 * D_(t, .8)); wag(p, t); act(p, joy=1, ears=-1.6, small=-.25); return p
def st_laugh(t):                                                        # 1.6 s, on its back, helpless: two bursts, a gasp for air
    b = hold(t, .02, .66, .08) + hold(t, .86, 1.42, .08); s = D_(t, .16) * b; p = Pose(); p.hang = 1.0; p.turn("Body", roll=150 + 10 * D_(t, .8), yaw=-8); p.turn("Hips", yaw=12 * D_(t, .4, .1) * b); p.turn("Neck", pitch=-4 + 5 * s); p.turn("Head", pitch=-4 + 9 * s, roll=9 * D_(t, .8, .2)); p.scale("Belly", y=1 + .08 * s, z=1 + .08 * s); p.scale("Chest", y=1 + .04 * s); wag(p, t, .2)
    for n, k in SIDES:
        for f, ph in (("Front", 0), ("Back", .5)): a = TAU * (t / .266667 - ph - (.5 if k < 0 else 0)); x, _ = p.paw[f"{f}Paw.{n}"]; p.paw[f"{f}Paw.{n}"] = (x + ((.015 + .055 * b) * math.cos(a), k * .015, .020 + (.01 + .035 * b) * math.sin(a)), -20 + 26 * math.sin(a) * b)
    act(p, open_=1.0 + .22 * s - .25 * (1 - min(b, 1)), tongue=.6, joy=1, pant=s, ears=-1.0, small=-.35); return on_floor(p)
def st_wiggle(t):                                                       # 1.2 s, from behind: big swings with a bounce at each end
    p = Pose(); s = lambda f=0: math.tanh(1.7 * D_(t, .6, f)) / math.tanh(1.7); e = abs(D_(t, .6)) ** 3; p.turn("Hips", yaw=30 * s(), roll=17 * s(.06)); p.move("Hips", y=.052 * s(), z=.020 * e - .006); p.turn("Chest", yaw=-12 * s(.05)); p.turn("Tail", yaw=44 * s(.12), pitch=20); p.move("Body", z=-.012)
    for n, k in SIDES: p.put_paw(f"FrontPaw.{n}", y=k * .012); p.put_paw(f"BackPaw.{n}", y=k * .016, z=.022 * max(0, -k * D_(t, .6)))
    p.turn("Neck", yaw=-16 + 5 * s(.2)); p.turn("Head", yaw=-36, roll=9 * s(.15), pitch=5); act(p, open_=.5, tongue=.2, squint=.4, ears=-.3, look=(-14, 0)); return p
def st_lazy(t):                                                         # 3.6 s, a pancake; only the eyes bother to move
    p = sleep_pose(1.0); breathe(p, t, 3.6, 3.4); x = steps(t, [(.5, 30), (1.5, -26), (2.9, 0)], 3.6, .22); p.turn("Ear.R", pitch=-10 * bump(t, 2.3, .2)); act(p, blink=max(.52, bump(t, .5, .3), bump(t, 1.5, .3), bump(t, 2.9, .5)), look=(x, 4), frown=.75, ears=-1.6, slant=6); return p
def st_sleep(t):                                                        # 3.2 s
    p = sleep_pose(1.0); breathe(p, t, 3.2, 4.4); p.move("Head", z=.007 * D_(t, 3.2)); p.turn("Ear.R", pitch=-10 * bump(t, 2.2, .18)); act(p, blink=1, ears=-.8 + .2 * D_(t, 3.2), small=.35, open_=.05 + .05 * D_(t, 3.2)); return p
def st_cry(t):                                                          # 2.4 s, lip quivers, then a sob
    p = sit_pose(1.0); sob = bump(t, 1.35, .5) + bump(t, 1.85, .5); q = D_(t, .1) * (1 - min(sob, 1)); p.scale("Chest", y=1 + .035 * sob, z=1 + .03 * sob); p.turn("Body", pitch=3 * sob); p.turn("Neck", pitch=-7 + 9 * sob); p.turn("Head", pitch=-5 + 10 * sob, roll=4); p.move("Head", y=.0014 * q)
    act(p, open_=.55 * min(sob, 1), eye=1.12, blink=.27 + .73 * min(sob, 1), slant=13, frown=1.0 + .10 * q, small=.45, brow=1, look=(0, 10), droop=.95 - .15 * min(sob, 1)); return p
def st_angry(t):                                                        # 1.4 s, trembles, rears up, slams down
    p = Pose(); st = bump(t, .72, .46); hit = bump(t, 1.00, .22); sh = D_(t, .1) * (1 - st); p.turn("Body", pitch=-5 + 21 * st - 6 * hit); p.move("Body", x=.012 - .02 * st + .03 * hit, z=-.022 + .020 * st - .022 * hit, y=.0026 * sh); p.turn("Neck", pitch=-3 - 6 * hit); p.turn("Head", pitch=4 - 3 * st, roll=2.4 * sh); p.turn("Tail", pitch=26)
    for n, k in SIDES: p.put_paw(f"FrontPaw.{n}", x=.02 + .02 * st, y=k * .026, z=.165 * st, pitch=-30 * st); p.put_paw(f"BackPaw.{n}", y=k * .014)
    p.scale("Chest", y=1.04 + .02 * sh, z=1.03); act(p, blink=.36, slant=-20, frown=1.15, small=.45, brow=-1, look=(0, 2), droop=.42 + .25 * hit); return p
def st_shock(t):                                                        # 1.8 s, a jolt backward, then frozen
    p = Pose(); go = ease((t - .12) / .10) * (1 - ease((t - 1.62) / .16)); j = bump(t, .24, .30); f = go; sh = D_(t, .1) * hold(t, .90, 1.6, .2)
    p.move("Body", x=-.065 * f, z=.105 * j + .012 * f); p.turn("Body", pitch=7 * f); p.turn("Neck", pitch=9 * f); p.move("Neck", x=-.018 * f, z=.022 * f); p.turn("Head", pitch=-4 * f); p.move("Head", y=.0026 * sh); p.turn("Tail", pitch=36 * f)
    for n, k in SIDES:
        for b, w in (("FrontPaw", .040), ("BackPaw", .030)): x, _ = p.paw[f"{b}.{n}"]; p.paw[f"{b}.{n}"] = (x + ((.03 if b[0] == "F" else -.02) * f, k * w * f, .13 * j), -20 * j)
    for b in ("Chest", "Belly", "Hips"): p.scale(b, y=1 + .07 * f, z=1 + .05 * f)
    act(p, eye=1 + .155 * f, small=1.0 * f, frown=.95 * f, open_=.20 * f, tongue=0, brow=1.1 * f, look=(0, 0), ears=2.4 * f); return p
def st_what(t):                                                         # 2.8 s, one side, the other side
    r = steps(t, [(.15, 21), (1.55, -21)], 2.8, .20); p = sit_pose(1.0); p.turn("Neck", roll=.40 * r); p.turn("Head", roll=r, pitch=3); act(p, blink=max(bump(t, .22, .22), bump(t, 1.62, .22), bump(t, 1.05, .2)), ears=1.5, eye=1.08, small=.45, look=(0, 3), brow=.5); return p
def st_please(t):                                                       # 1.6 s, chin down, eyes up, two small pushes closer
    p = sit_pose(1.0); w = D_(t, .4); g = bump(t, .35, .5) + bump(t, .80, .5); p.turn("Body", pitch=2 - 3 * g); p.move("Body", x=.030 * g)
    for n, k in SIDES: p.put_paw(f"FrontPaw.{n}", x=.135 + .02 * g, y=-k * .034, z=.215 + .020 * w, pitch=-46)
    p.turn("Neck", pitch=-9 + 3 * g); p.turn("Head", pitch=-9 + 2 * g, roll=7 * D_(t, 1.6)); wag(p, t, .4, 14); act(p, eye=1.155, look=(0, 20), brow=1.35, frown=.85, small=.75, droop=.85 - .1 * g); return p
def st_omw(t):                                                          # .867 s, two leaps
    _keep = Pose.face; Pose.face = lambda self, **k: None; p = run(t % RUN); Pose.face = _keep; p.turn("Neck", pitch=2); act(p, open_=1, tongue=1, squint=.3, ears=-2.0 + .8 * D_(t, RUN), pant=D_(t, RUN)); return p
def st_dance(t):                                                        # 1.6 s
    p = Pose(); s = D_(t, .8); b = abs(D_(t, .8, .25)); p.move("Body", y=.040 * s, z=.020 * b - .010); p.turn("Body", roll=11 * s); p.turn("Hips", yaw=13 * s); p.turn("Chest", roll=6 * s); p.turn("Neck", roll=7 * D_(t, .8, .1)); p.turn("Head", roll=14 * D_(t, .8, .12), pitch=6); wag(p, t)
    for n, k in SIDES: p.put_paw(f"FrontPaw.{n}", z=.095 * max(0, -k * s) ** .8, x=.02 * max(0, -k * s), pitch=-20 * max(0, -k * s))
    act(p, open_=.95, tongue=.85, joy=1, pant=.5 * D_(t, .4), ears=-.6); return p
def st_judge(t):                                                        # 3.2 s, turned away; the eyes slide back to you and stay
    p = sit_pose(1.0); a = .72 + .28 * hold(t, .30, 2.9, .35); b = hold(t, .95, 2.35, .14); breathe(p, t, 3.2, 1.0); p.turn("Neck", yaw=14 * a, pitch=3); p.turn("Head", yaw=23 * a, pitch=6, roll=-4 * a); act(p, blink=max(.44, bump(t, .92, .24), bump(t, 2.42, .30)), look=(26 - 84 * b, 2), frown=.95, small=.40, ears=-.5, brow=-.25); return p
def st_lick(t):                                                         # 1.4 s, lunges at the screen and licks it (sticker.swift moves the camera in)
    p = sit_pose(1.0); u = (t / .7) % 1.0; l = ease(u / .45) * (1 - ease((u - .62) / .30)); up = ease((u - .22) / .34) * (1 - ease((u - .66) / .26)); p.turn("Body", pitch=-8 * l); p.move("Body", x=.05 * l); p.turn("Neck", pitch=-8 + 10 * l); p.turn("Head", pitch=2 + 15 * up, roll=5 * D_(t, 1.4)); wag(p, t, .35)
    act(p, open_=.30 + .62 * l, tongue=1, eye=1.04, ears=-1.2 + .8 * up, look=(0, -6)); p.move("Tongue1", x=.020 * l, z=.006 + .016 * up); p.turn("Tongue1", pitch=24 * up); p.scale("Tongue1", x=1 + .12 * l); p.scale("Tongue2", x=1.35, y=1.12, z=1.0); p.turn("Tongue2", pitch=64 * up - 18 * l); return p
def st_sulk(t):                                                         # 3.6 s, back to you; one look over the shoulder, then no
    p = sit_pose(1.0); lk = hold(t, .55, 2.05, .28); huff = bump(t, 2.50, .5); p.scale("Chest", y=1 + .06 * huff, z=1 + .05 * huff); p.scale("Belly", y=1 + .05 * huff); p.turn("Body", pitch=3 * huff); p.turn("Neck", pitch=-8 * (1 - lk) + 6 * huff, yaw=-44 * lk); p.turn("Head", pitch=-9 * (1 - lk) + 8 * huff, yaw=-52 * lk, roll=5 * lk); p.turn("Tail", yaw=22 * (bump(t, 1.2, .24) - bump(t, 1.45, .24)))
    act(p, blink=max(.50, bump(t, .55, .3), .95 * bump(t, 2.15, .4)), slant=-9, look=(-20 * lk, 0), frown=1, brow=-.6, ears=-1.5 - .6 * huff); return p
def st_faint(t):                                                        # 2.6 s, freezes, tips over like a plank, stays there with open eyes
    a = ease((t - .42) / .40) ** 2.2 * (1 - ease((t - 2.34) / .20)); bnc = bump(t, .90, .20) + .4 * bump(t, 1.08, .14); w = hold(t, .06, 2.42, .10); p = Pose(); p.hang = 1.0 if a > 0 else 0.0; p.turn("Body", roll=(90 - 10 * bnc) * a + 3 * bump(t, .36, .2)); p.turn("Neck", pitch=4 * w); p.turn("Head", roll=-6 * bnc * a)
    for n, k in SIDES:
        for b in ("FrontPaw", "BackPaw"): x, _ = p.paw[f"{b}.{n}"]; p.paw[f"{b}.{n}"] = (x + ((.045 if b[0] == "F" else -.045) * w, k * .024 * w, 0), 0)
    act(p, eye=1 + .155 * w, small=.6 * w, frown=.5 * w, open_=.10 * w + .32 * a, tongue=1.0 if a > .9 else 0.0, brow=.9 * w, ears=1.6 * w); return on_floor(p) if a > 0 else p
def st_ok(t):                                                           # 1.6 s, a nod and a wink
    p = sit_pose(1.0); n_ = bump(t, .30, .34) + .7 * bump(t, .62, .30); w = hold(t, .22, 1.25, .12); p.turn("Neck", pitch=-7 * n_); p.turn("Head", pitch=4 - 13 * n_, roll=9 * hold(t, .1, 1.45, .25)); wag(p, t); act(p, wink="L" if w > .5 else None, blink=0 if w > .5 else .9 * bump(t, 1.42, .2), open_=.55 * hold(t, .80, 1.4, .15), tongue=0, ears=.5 * w, squint=.2); return p
def st_blep(t):                                                         # 3.0 s, nobody home: nothing moves but one slow blink and an ear
    p = sit_pose(1.0); breathe(p, t, 3.0, .7); p.turn("Head", pitch=2); act(p, open_=.20, tongue=1, blink=max(.26, bump(t, 1.6, .7)), look=(0, 1), ears=.2, small=.55, frown=.35); p.move("Tongue1", z=.016, x=.006); p.scale("Tongue1", y=.80); p.scale("Tongue2", x=1.0, y=.82, z=.80); p.turn("Ear.L", pitch=-14 * bump(t, 2.5, .2)); return p

STICKERS = [(n, f, s, True) for n, f, s in (("hi", st_hi, 2.0), ("love", st_love, 1.6), ("laugh", st_laugh, 1.6), ("wiggle", st_wiggle, 1.2), ("cry", st_cry, 2.4), ("angry", st_angry, 1.4), ("shock", st_shock, 1.8), ("judge", st_judge, 3.2), ("sulk", st_sulk, 3.6),
    ("please", st_please, 1.6), ("what", st_what, 2.8), ("lick", st_lick, 1.4), ("ok", st_ok, 1.6), ("blep", st_blep, 3.0), ("faint", st_faint, 2.6), ("lazy", st_lazy, 3.6), ("sleep", st_sleep, 3.2), ("omw", st_omw, 2 * RUN), ("dance", st_dance, 1.6))]
