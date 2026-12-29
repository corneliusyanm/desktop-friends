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
    STEP=0.6, STRIDE=0.190,   # seconds and length of one walking step
    RUN_STRIDE=0.300, SIT_PITCH=19.0, TRIS=25000,
)

SHIBA = {**CORGI, **dict(
    DROP=0.045, SHORT=-0.075, GIRTH=0.93, LEGS=0.98, HEAD=1.22, JOWLS=1.10, MUZZLE=0.24,
    EARS=0.66, EAR_WIDE=1.12, EAR_POINT=1.9, EAR_AT=(-0.040, 0.108, 0.078), EAR_OUT=12,
    EYES=0.98, HEAD_X=0.450, HEAD_Z=0.850,
    COAT="2E2826", LIGHT="3A312D", TAN="C98647", LASH="B08A66", PAINT="shiba", TAIL="curl",
    STEP=0.6333, STRIDE=0.235, RUN_STRIDE=0.360, SIT_PITCH=24.0, TRIS=29000,
)}

BREEDS = dict(corgi=CORGI, shiba=SHIBA)
