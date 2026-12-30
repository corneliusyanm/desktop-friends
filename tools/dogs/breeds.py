"""Each breed: its proportions and colors. shape.py turns these numbers into a body.
Pick one with the environment variable DOG (default corgi)."""

CORGI = dict(
    DROP=-0.060,      # body height offset (negative: shorter legs)
    SHORT=-0.050,     # body length offset (negative: shorter)
    GIRTH=1.27,       # body width
    LEGS=1.20,        # leg thickness
    PAWS=1.0,         # paw size
    DEEP=1.0,         # how deep chest and bum are, top to bottom
    BELLY=1.0,        # hanging belly (0: none, the belly line rises toward the back legs)
    WAIST=1.0,        # thickness of the body between ribs and hips
    NECK=1.0,         # neck thickness
    STYLE="corgi",    # whose way of moving (see motion.py)
    HEAD=1.36,        # head size
    JOWLS=1.06,       # cheek width
    MUZZLE=0.165,      # muzzle length
    EARS=0.78, EAR_WIDE=1.0, EAR_POINT=2.6, EAR_AT=(-0.045, 0.122, 0.066), EAR_OUT=20,
    EYES=1.03, NOSE_SIZE=1.12, HEAD_X=0.470, HEAD_Z=0.845,
    EYE_TILT=.02, EYE_GLOSS=.45, GLINTS=(((-.0070, .0086), .0040), ((.0066, -.0082), .0018)), IRIS="472814", IRIS_LIGHT="794820", RIM_WIDTH=.76, LINER="26140D", PUPIL_SIZE=.47, LASH="4A2E20", SQUINT=52,
    COAT="D27832", LIGHT="F2BB82", DEEP_COAT="B15C24", WHITE="FDF4E7", PAINT="corgi", TAIL="nub",
    HAIR=.145,         # how strongly the shader draws combed hair
    STEP=0.6, STRIDE=0.190,   # seconds and length of one walking step
    RUN_STRIDE=0.300, SIT_PITCH=19.0, TRIS=47000, GRID=.0030, SOFT=12,
)

SHIBA = {**CORGI, **dict(
    DROP=0.045, SHORT=-0.085, GIRTH=0.74, LEGS=1.10, PAWS=1.12, DEEP=0.74, BELLY=0.0, WAIST=0.95, NECK=0.90, HEAD=1.18, JOWLS=1.04, MUZZLE=0.26,
    EARS=0.72, EAR_WIDE=1.12, EAR_POINT=1.9, EAR_AT=(-0.040, 0.108, 0.076), EAR_OUT=13,
    EYES=0.98, NOSE_SIZE=1.28, HEAD_X=0.450, HEAD_Z=0.850,
    COAT="2A2523", LIGHT="332C29", TAN="C59768", WHITE="EBDCC4", IRIS="33190E", LASH="B08A66", PAINT="black_tan", TAIL="curl", STYLE="shiba",
    STEP=14 / 30, STRIDE=0.235, RUN_STRIDE=0.360, SIT_PITCH=24.0, TRIS=29000, SOFT=10, HEEL=66, SIT_PAW=0.125, SLEEP_NECK=(-27, 19, 0.120),
)}

GOLDEN = {**CORGI, **dict(
    DROP=0.075, SHORT=-0.045, GIRTH=0.90, LEGS=1.12, PAWS=1.16, DEEP=0.90, BELLY=0.0, NECK=1.08, HEAD=1.24, JOWLS=0.96, MUZZLE=0.36,
    EARS=1.06, EAR_WIDE=1.02, EAR_POINT=3.2, EAR_AT=(-0.045, 0.132, 0.050), EAR_OUT=165, EAR_TURN=78, EAR_DROP=True,
    EYES=1.04, EYE_TILT=-0.10, NOSE_SIZE=1.36, HEAD_X=0.465, HEAD_Z=0.865,
    COAT="CF9145", LIGHT="E8BE80", DEEP_COAT="B06C2A", WHITE="F3D6A4", IRIS="3E1F0E", PAINT="golden", TAIL="plume", FUR=1.0, STYLE="golden",
    STEP=0.6333, STRIDE=0.250, RUN_STRIDE=0.370, SIT_PITCH=23.0, TRIS=30000, SOFT=10, HEEL=66, SIT_PAW=0.125, SLEEP_NECK=(-27, 19, 0.120), BACK=-1.02,
)}

BREEDS = dict(corgi=CORGI, shiba=SHIBA, golden=GOLDEN)
