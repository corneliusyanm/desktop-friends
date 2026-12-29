"""Each breed: its proportions and colors. shape.py turns these numbers into a body.
Pick one with the environment variable DOG (default corgi)."""

CORGI = dict(
    DROP=-0.060,      # body height offset (negative: shorter legs)
    SHORT=-0.050,     # body length offset (negative: shorter)
    GIRTH=1.27,       # body width
    LEGS=1.20,        # leg thickness
    HEAD=1.36,        # head size
    JOWLS=1.06,       # cheek width
    MUZZLE=0.12,      # muzzle length
    EARS=0.78, EAR_WIDE=1.0, EAR_POINT=2.6, EAR_AT=(-0.045, 0.122, 0.066), EAR_OUT=20,
    EYES=1.03, NOSE_SIZE=1.12, HEAD_X=0.470, HEAD_Z=0.845,
    COAT="C97238", LIGHT="E9B27C", WHITE="FFF8EE", PAINT="corgi", TAIL="nub",
)

SHIBA = {**CORGI, **dict(
    DROP=0.020, SHORT=-0.075, GIRTH=1.10, LEGS=1.10, HEAD=1.30, JOWLS=1.16, MUZZLE=0.16,
    EARS=0.66, EAR_WIDE=1.12, EAR_POINT=1.9, EAR_AT=(-0.040, 0.108, 0.078), EAR_OUT=12,
    EYES=0.98, HEAD_X=0.450, HEAD_Z=0.850,
    COAT="C8702E", LIGHT="E7A968", WHITE="FFF8EE", PAINT="shiba", TAIL="curl",
)}

BREEDS = {
    "corgi": CORGI,
    "shiba-a": {**SHIBA, **dict(DROP=-0.005, GIRTH=1.22, LEGS=1.18, HEAD=1.36, JOWLS=1.24)},       # chubby
    "shiba-b": {**SHIBA, **dict(DROP=0.045, GIRTH=1.00, LEGS=1.02, HEAD=1.22, JOWLS=1.10, MUZZLE=0.24)},  # slim
    "shiba-c": {**SHIBA, **dict(DROP=-0.005, GIRTH=1.22, LEGS=1.18, HEAD=1.36, JOWLS=1.24, COAT="2E2826", LIGHT="3A312D", TAN="C98647")},
}
