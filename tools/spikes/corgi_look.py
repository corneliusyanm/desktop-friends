"""Corgi look study: natural proportions, shapes from math, meshed with OpenVDB, drawn in Blender.
blender -b --factory-startup --python corgi_look.py -- <out dir> <variant A|B|C> [fast]"""
import bpy, sys, math
import numpy as np
import openvdb as vdb
from mathutils import Vector, Matrix
args=sys.argv[sys.argv.index("--")+1:]; OUT,VAR=args[0],args[1]; FAST="fast" in args
P0=dict(head=1.0, hx=0.0, hz=0.0, leg=0.0, blen=0.0, girth=1.0, muzzle=1.0, cheek=1.0, ear=1.0, eye=1.0, mouth=1.0, closed=False, tail="nub", tongue=True, belly=0.0, limb=1.0, jaw=1.0, grin=0.0, wedge=False, up=.0235, low=.02, nose=1.0, lid=.7, coat="BF662B", light="E0A067")
V=dict(
 A=dict(head=1.20, muzzle=0.84, leg=-0.03, blen=-0.03, lid=.78),
 B=dict(head=1.34, hz=0.015, cheek=1.14, muzzle=0.80, eye=1.12, mouth=1.55, tail="fluffy", blen=-0.04, lid=.62, coat="D47A2B", light="EDAF6C"),
 C=dict(head=1.10, hz=0.055, leg=0.085, girth=0.90, blen=-0.04, muzzle=0.92, closed=True, tail="fluffy", mouth=0.75, tongue=False, coat="C98548", light="EBBC8A"),
 D=dict(head=1.29, hz=-0.010, muzzle=0.68, cheek=1.10, leg=-0.045, blen=-0.045, girth=1.13, belly=0.6, limb=1.10, ear=0.93, eye=1.04, mouth=0.95, lid=.80, jaw=0.72),
 E=dict(head=1.36, hz=-0.020, muzzle=0.60, cheek=1.22, leg=-0.060, blen=-0.050, girth=1.27, belly=1.0, limb=1.20, ear=0.88, eye=1.04, mouth=0.95, lid=.80, jaw=0.66),
 F=dict(head=1.38, hz=-0.020, muzzle=0.30, cheek=1.22, leg=-0.060, blen=-0.050, girth=1.27, belly=1.0, limb=1.20, ear=0.72, eye=1.04, mouth=1.0, lid=.74, jaw=0.66, grin=0.064, nose=1.18),
 G=dict(head=1.36, hz=-0.020, muzzle=0.40, cheek=1.06, leg=-0.060, blen=-0.050, girth=1.27, belly=1.0, limb=1.20, ear=0.78, eye=1.03, mouth=1.0, jaw=0.66, nose=1.12, wedge=True, grin=0.020, up=.0235, low=.0200),
 H=dict(head=1.36, hz=-0.020, muzzle=0.40, cheek=1.06, leg=-0.060, blen=-0.050, girth=1.27, belly=1.0, limb=1.20, ear=0.78, eye=1.03, mouth=1.0, jaw=0.66, nose=1.12, wedge=True, grin=0.034, up=.0225, low=.0115),
 I=dict(head=1.36, hz=-0.020, muzzle=0.40, cheek=1.06, leg=-0.060, blen=-0.050, girth=1.27, belly=1.0, limb=1.20, ear=0.78, eye=1.03, mouth=1.0, jaw=0.66, nose=1.12, wedge=True, grin=0.030, closed=True),
)[VAR]
K={**P0,**V}
H=0.0075 if FAST else 0.0048
lo=np.array([-0.95,-0.42,-0.04]); hi=np.array([1.05,0.42,1.42]); n=np.ceil((hi-lo)/H).astype(int)
F=np.float32
def ln(p): return np.sqrt((p*p).sum(-1))
def A(*a): return np.array(a,dtype=F)
def rot(p,ax,deg):
    a=math.radians(deg); c,s=math.cos(a),math.sin(a); q=p.copy(); i,j=[(1,2),(2,0),(0,1)][ax]
    q[...,i]=c*p[...,i]+s*p[...,j]; q[...,j]=-s*p[...,i]+c*p[...,j]; return q
def ell(p,c,r,ry=0,rx=0,rz=0):
    q=p-A(*c)
    if rz: q=rot(q,2,rz)
    if ry: q=rot(q,1,ry)
    if rx: q=rot(q,0,rx)
    r=A(*r); k0=ln(q/r); return k0*(k0-1)/(ln(q/(r*r))+1e-9)
def cap(p,a,b,r1,r2,flat=1.0):
    a=A(*a); b=A(*b); ba=b-a; t=np.clip(((p-a)@ba)/(ba@ba),0,1); d=p-a-t[...,None]*ba
    if flat!=1.0: d=d*A(1,flat,1)
    return ln(d)-(r1+(r2-r1)*t)
def su(a,b,k):
    h=np.maximum(k-np.abs(a-b),0)/k; return np.minimum(a,b)-h*h*h*k/6
def ss(a,b,k): return -su(-a,b,k)
def mir(p): q=p.copy(); q[...,1]=np.abs(q[...,1]); return q
def sm(e0,e1,x): t=np.clip((x-e0)/(e1-e0),0,1); return t*t*(3-2*t)

LT=K["limb"]; LZ=K["leg"]; G=K["girth"]; BL=K["blen"]
def limbs(p):
    m=mir(p); Z=LZ
    f=cap(m,(0.235-0,0.125*G,0.40+Z),(0.262,0.122*G,0.135+Z*.35),0.078*LT,0.047*LT)
    f=su(f,cap(m,(0.262,0.122*G,0.135+Z*.35),(0.268,0.122*G,0.06),0.047*LT,0.045*LT),0.03)
    f=su(f,ell(m,(0.298,0.122*G,0.040),(0.078,0.056*LT,0.043)),0.035)
    h=cap(m,(-0.365,0.118*G,0.36+Z),(-0.40,0.128*G,0.235+Z*.6),0.085*LT,0.058*LT)
    h=su(h,cap(m,(-0.40,0.128*G,0.235+Z*.6),(-0.462,0.126*G,0.155+Z*.4),0.056*LT,0.043*LT),0.04)
    h=su(h,cap(m,(-0.462,0.126*G,0.155+Z*.4),(-0.452,0.126*G,0.055),0.043*LT,0.042*LT),0.03)
    h=su(h,ell(m,(-0.417,0.126*G,0.040),(0.078,0.056*LT,0.043)),0.035)
    d=np.minimum(f,h)
    for px in (0.298,-0.417):                               # toes
        for dy in (-0.018,0.018):
            d=ss(d,np.minimum(cap(m,(px+.046,0.124*G+dy,0.080),(px+.079,0.124*G+dy,0.052),0.004,0.007),cap(m,(px+.079,0.124*G+dy,0.052),(px+.082,0.124*G+dy,0.018),0.007,0.007)),0.012)
    return d
def trunk(p):
    m=mir(p); Z=LZ
    d=cap(p,(-0.40-BL,0,0.475+Z),(-0.12,0,0.48+Z),0.185*G,0.180*G)
    d=su(d,cap(p,(-0.12,0,0.48+Z),(0.20,0,0.475+Z),0.182*G,0.208*G),0.10)
    d=su(d,ell(p,(0.30,0,0.465+Z),(0.165,0.185*G,0.205),ry=-18),0.10)            # chest
    if K["belly"]: d=su(d,ell(p,(-0.07,0,0.400+Z),(0.29,0.205*G,0.165+0.040*K["belly"])),0.09); d=su(d,ell(p,(-0.40-BL,0,0.465+Z),(0.185,0.195*G,0.195+0.02*K["belly"])),0.08)
    d=su(d,ell(m,(-0.37,0.105*G,0.405+Z),(0.150,0.098,0.175),ry=12),0.07)        # thighs
    d=su(d,ell(m,(-0.505,0.066,0.42+Z),(0.090,0.080,0.130),ry=-8),0.05)          # fluffy pants
    d=su(d,ell(m,(0.205,0.118*G,0.42+Z),(0.105,0.078,0.150)),0.06)               # shoulders
    for a,b,rr in (((0.40,0.045,0.42+Z),(0.455,0.040,0.335+Z),.050),((0.36,0.115,0.44+Z),(0.390,0.135,0.350+Z),.045),((0.43,0.0,0.50+Z),(0.505,0.0,0.435+Z),.050),
                   ((-0.52-BL,0.085,0.36+Z),(-0.590-BL,0.100,0.285+Z),.045),((-0.55-BL,0.055,0.42+Z),(-0.640-BL,0.065,0.360+Z),.045)):
        b=tuple(x+(y-x)*.72 for x,y in zip(a,b)); d=su(d,cap(m,a,b,rr*1.08,.020),0.050)
    return d
# --- head, in its own space (origin: middle of the skull)
HO=A(0.505+K["hx"],0,0.865+LZ+K["hz"]); HS=K["head"]
def hs(p): return (p-HO)/F(HS)
MZ=K["muzzle"]; CK=K["cheek"]
NOSE=(0.150+0.115*MZ+0.034,0,-0.030) if K["grin"] else (0.150+0.168*MZ,0,-0.038)
def neck(p):
    b=HO+A(-0.060,0,-0.040)*HS
    d=cap(p,(0.225,0,0.545+LZ),tuple(b),0.200*G,0.146*HS)
    d=su(d,ell(p,(0.375,0,0.600+LZ),(0.125,0.170*G,0.170),ry=-25),0.09)
    return su(d,ell(mir(p),(0.345,0.085,0.660+LZ),(0.095,0.090,0.125),ry=-20),0.07)   # side ruff
def ear(q):
    """leaf shape in ear space: z up along the ear, y across, x front"""
    L=0.178; t=np.clip(q[...,2]/L,0,1); w=0.079*(1-t**2.6)**0.55*(0.98+0.25*t*(1-t))+0.004; dp=0.034*(1-0.50*t)
    x=q[...,0]+0.35*q[...,1]**2/0.08*0.5                     # cup
    e=np.sqrt((q[...,1]/w)**2+(x/dp)**2)-1; e=e*np.minimum(w,dp)*0.9
    e=np.maximum(e,q[...,2]-L); e=np.maximum(e,-q[...,2]-0.06)
    s=np.sqrt((q[...,1]/(w*0.70+1e-3))**2+((x-0.034)/0.026)**2+((q[...,2]-0.078)/0.092)**2)-1
    return e,s*0.024
def earspace(m):
    q=(m-(A(-0.045,0.122,0.066) if WD else A(-0.040,0.112,0.088)))/F(K["ear"]); q=rot(q,0,-20); q=rot(q,1,-8); return rot(q,2,-24)
def smile_z(p):
    if WD: return -0.092+4.2*np.maximum(np.abs(p[...,1])-0.018,0)**1.75
    return -0.088+1.25*np.maximum(np.abs(p[...,1])-0.022,0)**1.35
GR=K["grin"]; WD=K["wedge"]; CX=0.092 if GR else 0.128; MW=(0.092 if WD else 0.108) if GR else 0.100
def gapf(p):
    """signed distance-like value of the mouth opening (negative inside)"""
    mo=K["mouth"]; xr=p[...,0]-CX
    if GR: op=GR*sm(-0.004,0.085,xr)*np.sqrt(np.maximum(1-(p[...,1]/MW)**2,0))
    else: op=0.105*mo*np.maximum(xr,0)**0.85
    zc=p[...,2]-smile_z(p)
    return np.abs(zc+op*0.5)-op*0.5, xr
def headf(p):
    m=mir(p)
    if WD:
        d=ell(p,(-0.015,0,-0.002),(0.160,0.172,0.112))
        d=su(d,ell(m,(0.045,0.050,0.030),(0.090,0.066,0.062)),0.05)             # flat forehead, soft brows
        d=su(d,ell(m,(-0.005,0.098,-0.062),(0.112,0.076,0.074),rz=0),0.07)       # jowls, low and to the back
        d=su(d,ell(m,(0.098,0.074,-0.034),(0.048,0.036,0.030)),0.035)            # cheek pushed up by the smile
    else:
        d=ell(p,(-0.005,0,0.008),(0.165,0.168,0.130))
        d=su(d,ell(p,(0.070,0,0.040),(0.085,0.118,0.075)),0.05)
        d=su(d,ell(m,(0.015,0.092*CK,-0.050),(0.122,0.088,0.090)),0.07)
    d=su(d,cap(p,(0.095,0,-0.042),(0.150+0.115*MZ,0,-0.050 if GR else -0.056),0.078 if WD else 0.092,0.053 if GR else 0.056,flat=0.90 if GR else 0.93),0.065)
    d=su(d,ell(m,(0.145+0.105*MZ-(0.010 if GR else 0),0.034 if GR else 0.030,-0.066),(0.050,0.042,0.034)),0.03)
    for a,b,rr in (((-0.030,0.140*CK,-0.045),(-0.085,0.188*CK,-0.075),.036),((-0.020,0.130*CK,-0.085),(-0.065,0.170*CK,-0.140),.036),((0.010,0.105*CK,-0.110),(-0.015,0.125*CK,-0.172),.034)):
        if GR: continue
        b=tuple(x+(y-x)*(.55 if K["belly"] else .72) for x,y in zip(a,b)); d=su(d,cap(m,a,b,rr*1.08,.024 if K["belly"] else .017),0.060 if K["belly"] else 0.040)
    if GR and not WD: d=su(d,ell(m,(-0.030,0.120,-0.090),(0.095,0.080,0.085)),0.07)
    e,s=ear(earspace(m)); d=su(d,e*F(K["ear"]),0.04); d=ss(d,s*F(K["ear"]),0.014)
    if WD:
        e_=K["eye"]; d=su(d,ln(m-A(*EYE))-0.0362*e_,0.020)                      # eyelids: a soft ball in the fur
        if not K["closed"]:
            o2,al=eyeopen(m); d=ss(d,np.maximum(o2,-al),0.004)
    elif not K["closed"]: d=ss(d,ell(m,EYE,(0.030,0.031,0.028)),0.030 if not WD else 0.022)
    J=K["jaw"]
    if GR:
        x1=0.150+0.115*MZ
        d=su(d,cap(p,(0.030,0,-0.120),(x1-0.050,0,-0.098-GR-0.002),0.066,0.040,flat=0.64),0.035)
    else: q=rot(p-A(0.060,0,-0.085+.012*(1-J)/.3),1,5+9*K["mouth"]*(J if J<1 else 1))
    if not GR: d=su(d,cap(q,(0,0,-0.018),(0.085+0.105*MZ-0.045*(1-J)/.3*.5,0,-0.018),0.066 if J==1 else .060,0.040*(J if J<1 else 1)**.6,flat=0.84),0.035)
    g,xr=gapf(p)
    d=ss(d,np.maximum(np.maximum(g-0.0015,-xr*0.6),np.abs(p[...,1])-MW),0.012)
    return d
EYE=(0.117,0.069,0.020) if WD else (0.122,0.078,0.030)
GZ=np.array([1,.46,.06])/np.linalg.norm([1,.46,.06]); GU=np.cross([0,0,1],GZ); GU/=np.linalg.norm(GU); GV=np.cross(GZ,GU)
def eyeopen(m):
    """almond opening of the eye: (2D distance, depth along the gaze)"""
    q=(m-A(*EYE))/F(K["eye"]); a=q@A(*GZ); u=q@A(*GU); v=q@A(*GV)-0.10*u     # outer corner a little up
    k=np.maximum(1-(u/0.0290)**2,-1.5); d=np.maximum(v-K["up"]*k,-K["low"]*k-v)*0.75
    return d*F(K["eye"]),a*F(K["eye"])
def tailf(p):
    Z=LZ
    if K["tail"]=="nub": return ell(p,(-0.575-BL-0.030*K["belly"],0,0.575+Z+0.030*K["belly"]),(0.066,0.054,0.054),ry=30)
    t=np.linspace(0,1,14); bx=(1-t)**2*-0.52+2*t*(1-t)*-0.80+t**2*-0.665; bz=(1-t)**2*0.56+2*t*(1-t)*0.62+t**2*0.93
    rr=0.045+0.040*np.sin(np.pi*np.minimum(t*1.02,1)**1.2)-0.030*t**5
    d=None
    for k in range(13):
        c=cap(p,(bx[k]-BL,0,bz[k]+Z),(bx[k+1]-BL,0,bz[k+1]+Z),rr[k],rr[k+1]); d=c if d is None else su(d,c,0.02)
    return d
def noise(p,f,seed):
    r=np.random.RandomState(seed); o=0
    for _ in range(5):
        k=r.normal(size=3)*f; o=o+np.sin(p@A(*k)+r.uniform(0,6.3))
    return o/5
def bodyf(p):
    d=su(trunk(p),neck(p),0.10); d=su(d,limbs(p),0.045); return su(d,tailf(p),0.045)
def dog(p):
    d=su(bodyf(p),headf(hs(p))*F(HS),0.045)
    q=p*A(0.45,1,1)
    return d+0.0022*noise(q,60,1)                             # a hint of fur clumps
def grid(f):
    ax=[(lo[i]+np.arange(n[i])*H).astype(F) for i in range(3)]; out=np.empty(n,dtype=F)
    for s in range(0,n[0],12):
        g=np.stack(np.meshgrid(ax[0][s:s+12],ax[1],ax[2],indexing='ij'),-1); out[s:s+12]=f(g)
    return out
def mesh(f,name):
    g=vdb.FloatGrid(1.0); g.copyFromArray(np.clip(grid(f),-1,1)); g.transform=vdb.createLinearTransform(voxelSize=H)
    pts,quads=g.convertToQuads(isovalue=0); pts=pts+lo; me=bpy.data.meshes.new(name); me.from_pydata(pts.tolist(),[],quads[:,::-1].tolist()); me.update()
    ob=bpy.data.objects.new(name,me); bpy.context.collection.objects.link(ob); me.polygons.foreach_set("use_smooth",[True]*len(me.polygons))
    return ob,pts.astype(F)
def lin(h): c=np.array([int(h[i:i+2],16)/255 for i in (0,2,4)]); return np.where(c<=.04045,c/12.92,((c+.055)/1.055)**2.4)
def mat(name,col=None,rough=.7,attr=False,coat=0):
    m=bpy.data.materials.new(name); b=m.node_tree.nodes["Principled BSDF"]; b.inputs["Roughness"].default_value=rough
    if attr:
        a=m.node_tree.nodes.new("ShaderNodeVertexColor"); a.layer_name="Col"; m.node_tree.links.new(a.outputs[0],b.inputs[0]); b.inputs["Sheen Weight"].default_value=.3
        b.inputs["Subsurface Weight"].default_value=.06; b.inputs["Subsurface Radius"].default_value=(.05,.03,.02)
    else: b.inputs[0].default_value=(*lin(col),1)
    b.inputs["Coat Weight"].default_value=coat; return m
ob,P=mesh(dog,"corgi"); m=mir(P); h=hs(P); hm=mir(h)
isH=1-sm(-.03,.03,headf(h)*HS-bodyf(P)); isH1=isH[:,None]
nz=noise(P,22,3)*0.010
coat,light,white,pink,dark,mouthc=lin(K["coat"]),lin(K["light"]),lin("FFF5E8"),lin("EDA79B"),lin("2A1A16"),lin("7A2A2C")
def mask(d,s=.022): return 1-sm(-s,s,d+nz)
Z=LZ
# body coat: darker saddle on the back, lighter to the sides
up=sm(0.40+Z,0.66+Z,P[:,2])[:,None]; body=light*(1-up)+coat*up; body=body*(1-0.18*sm(0.60+Z,0.70+Z,P[:,2])[:,None])
wb=np.maximum.reduce([mask(ell(P,(0.43,0,0.50+Z),(0.19,0.175,0.34),ry=-20)),mask(P[:,2]-(0.215+Z*.7)),mask(ell(P,(-0.05,0,0.27+Z),(0.62,0.125,0.09))),
  mask(ell(m,(-0.60-BL,0.045,0.40+Z),(0.10,0.095,0.15))),mask(ss(0.315-(P[:,0]+0.42*(P[:,2]-Z-0.50)),-((P[:,2]-Z-0.615)-1.25*(P[:,0]-0.30)),0.10)),
  mask(-(P[:,2]-(0.850+Z)))*(P[:,0]<-0.5) if K["tail"]!="nub" else 0*nz])[:,None]
body=body*(1-wb)+white*wb
hc=coat*(1-sm(-.02,-.13,h[:,2])[:,None])+light*sm(-.02,-.13,h[:,2])[:,None]
wh=np.maximum.reduce([mask(ell(h,(0.160,0,-0.145),(0.150,0.110,0.075)),.016),mask(ell(h,(0.245,0,-0.080),(0.165,0.108,0.078)),.016),mask(ell(h,(0.150,0,0.070),(0.085,0.024 if WD else 0.021,0.120)),.012),
  mask(ell(hm,(0.085,0.090,-0.112),(0.135,0.095,0.068)),.02)])[:,None]
hc=hc*(1-wh)+white*wh
br=((0.42 if WD else 0.60)*mask(ell(hm,(0.122,0.060 if WD else 0.062,0.070 if WD else 0.084),(0.05,0.021,0.013),rx=(4 if WD else -14)),.008))[:,None]; hc=hc*(1-br)+white*br
q=earspace(hm); _,s=ear(q); er=(1-sm(-.004,.012,s))*(q[:,2]>-0.01)*(q[:,0]>-0.004); er=er[:,None]; inner=pink*.55+white*.45
hc=hc*(1-er)+inner*er
if not K["closed"]:                                           # dark eyelids
    if WD:
        o2,al=eyeopen(hm); el=((1-sm(.0008,.0050,o2))*(al>0)*(ln(hm-A(*EYE))<.05))[:,None]; hc=hc*(1-el)+dark*el
    else:
        qe=rot(hm-A(*EYE),0,16); el=(1-sm(.030*K["eye"],(.036 if WD else .039)*K["eye"],np.sqrt((qe[:,1]*.86)**2+(qe[:,2]*1.12)**2+(qe[:,0]*.7)**2)))[:,None]; hc=hc*(1-el)+dark*el
else:
    ey=(hm[:,1]-(EYE[1]+.004))/0.034; ez=hm[:,2]-(EYE[2]+.012-0.020*ey**2); el=((1-sm(.0025,.0065,np.abs(ez)+.004*np.abs(ey)**3))*(1-sm(.95,1.1,np.abs(ey)))*(hm[:,0]>0.05))[:,None]; hc=hc*(1-el)+dark*el
# mouth: soft dark lips, red inside
g,xr=gapf(h); ends=(sm(-.004,.030,xr) if WD else sm(-.004,.012,xr))*(1-sm(MW-.012,MW+.002,np.abs(h[:,1])))
lip=((1-sm(.0010,.0050,g))*ends)[:,None]; lipc=lin('4A2C25') if WD else dark; hc=hc*(1-lip)+lipc*lip
hc=hc*(1-0)+0; ins=(sm(.002,.010,-g)*ends)[:,None]; hc=hc*(1-ins)+mouthc*ins
col=body*(1-isH1)+hc*isH1
ca=ob.data.color_attributes.new("Col","FLOAT_COLOR","POINT"); ca.data.foreach_set("color",np.c_[col,np.ones(len(P))].astype(F).ravel()); ob.data.materials.append(mat("fur",attr=True,rough=.75))
def ball(c,r,ma,M=Matrix()):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=40,ring_count=20); o=bpy.context.object
    o.matrix_world=Matrix.Translation(Vector(HO))@Matrix.Scale(HS,4)@Matrix.Translation(Vector(c))@M@Matrix.Diagonal((*r,1)); bpy.ops.object.shade_smooth(); o.data.materials.append(ma)
nose=mat("nose","241815",.32,coat=.3); ball((NOSE[0]-.012,0,NOSE[2]+.012),tuple(v*K["nose"] for v in ((.024,.036,.024) if K["grin"] else (.027,.034,.025))),nose)
furm=mat("lid",K["coat"],.75)
if not K["closed"]:
    e=K["eye"]; iris=mat("eye","4A2614",.18); pup=mat("pupil","080404",.12); hl=mat("hl","FFFFFF",.3)
    b=hl.node_tree.nodes["Principled BSDF"]; b.inputs["Emission Color"].default_value=(1,1,1,1); b.inputs["Emission Strength"].default_value=1
    for s in (1,-1):
        c=Vector((EYE[0]-.002,s*(EYE[1]-.001),EYE[2])); R=Vector((1,s*(.40 if WD else .50),.03)).to_track_quat('X','Z').to_matrix().to_4x4()
        ball(c,(.0315*e,)*3,iris); ball(c,(.0326*e,.0225*e,.0225*e),pup,R)
        for off,rad in (((.0305*e,-.0095,.0105),.0068*e),((.0312*e,.0085,-.0095),.0032*e)): ball(c+R@Vector(off),(rad,)*3,hl)
        import bmesh
        def lid(keep,rx,ry,size=.0352):
            bpy.ops.mesh.primitive_uv_sphere_add(segments=64,ring_count=48); o=bpy.context.object
            bm=bmesh.new(); bm.from_mesh(o.data); bmesh.ops.delete(bm,geom=[v for v in bm.verts if not keep(v.co)],context='VERTS'); bm.to_mesh(o.data); bm.free()
            T=Matrix.Rotation(math.radians(rx),4,'X')@Matrix.Rotation(math.radians(ry),4,'Y')
            o.matrix_world=Matrix.Translation(Vector(HO))@Matrix.Scale(HS,4)@Matrix.Translation(c)@R@T@Matrix.Scale(size*e,4); bpy.ops.object.shade_smooth(); o.data.materials.append(furm)
        if not WD: lid(lambda v:v.z>K["lid"],-s*7,10)
if K["tongue"]:
    mo=K["mouth"]; x1=0.140+0.100*MZ; zt=lambda x:-0.088-0.092*mo*max(x-CX,0)**0.85+0.010
    def tf(p):
        q=hs(p)*A(1,.50,1); t=cap(q,(0.13,0,zt(.13)),(x1,0,zt(x1)),.010,.0125)
        t=su(t,cap(q,(x1,0,zt(x1)),(x1+.030,0,zt(x1)-.012),.0125,.0125),.01); t=su(t,cap(q,(x1+.030,0,zt(x1)-.012),(x1+.036,0,zt(x1)-.048),.0125,.0115),.01)
        return ss(t,cap(hs(p),(0.13,0,zt(.13)+.012),(x1+.03,0,zt(x1)+.004),.003,.003),.008)*F(HS)
    if GR:
        def tf(p):
            q=hs(p); zl=lambda x:-0.088-GR*float(sm(-0.004,0.085,np.float32(x-CX)))
            xa,xb=0.100,x1-0.006; y=q[...,1]; q=q.copy(); q[...,1]=y*.42
            t=cap(q,(xa,0,zl(xa)+.016),(xb-.025,0,zl(xb)+.016),.012,.0145)
            t=su(t,cap(q,(xb-.025,0,zl(xb)+.016),(xb+.014,0,zl(xb)+.004),.0145,.0150),.014)
            t=su(t,ell(hs(p),(xb+.019,0,zl(xb)-.022),(.0135,.038,.044),ry=-6),.014)
            t=t+0.0030*np.exp(-(y/.006)**2)*sm(zl(xb)-.058,zl(xb)-.035,q[...,2])
            return t*F(HS)
    to,_=mesh(tf,"tongue"); to.data.materials.append(mat("tongue","E9808A",.4,coat=.2))
print("faces",len(ob.data.polygons))
# --- picture
sc=bpy.context.scene
for o in list(sc.objects):
    if o.name in("Cube","Light","Camera"): bpy.data.objects.remove(o)
bpy.ops.mesh.primitive_plane_add(size=400); bpy.context.object.data.materials.append(mat("floor","D9DEE3",.9))
w=sc.world.node_tree.nodes["Background"]; w.inputs[0].default_value=(.86,.90,.95,1); w.inputs[1].default_value=.65
def area(loc,e,size,c=(1,1,1)):
    d=bpy.data.lights.new("a","AREA"); d.energy=e; d.size=size; d.color=c; o=bpy.data.objects.new("a",d); sc.collection.objects.link(o); o.location=loc; o.rotation_euler=(Vector((0.1,0,.5))-Vector(loc)).to_track_quat('-Z','Y').to_euler()
area((2.6,-2.4,3.0),105,2.0,(1,.96,.90)); area((-2.4,-1.6,2.2),35,2); area((-1.5,2.5,2.5),60,1.5)
cd=bpy.data.cameras.new("c"); cam=bpy.data.objects.new("c",cd); sc.collection.objects.link(cam); sc.camera=cam; cd.type='ORTHO'
sc.render.engine='CYCLES'; sc.cycles.samples=24 if FAST else 40; sc.cycles.use_denoising=True; sc.view_settings.view_transform='Standard'
sc.render.resolution_x=760; sc.render.resolution_y=640
views=[("side",-90,.12,1.85,(0.05,0,.58)),("q",-42,.18,1.62,(0.08,0,.58)),("face",-28,.10,.80,(0.55,0,.875+LZ)),("front",-6,.10,1.40,(0.1,0,.56)),("hf",-5,.06,.80,(0.55,0,.855+LZ))]
if WD: views=[v for v in views if v[0]!="front"]
for name,az,el,sz,t in views:
    a=math.radians(az); v=Vector((math.cos(a)*math.cos(el),math.sin(a)*math.cos(el),math.sin(el))); cd.ortho_scale=sz
    cam.location=Vector(t)+v*6; cam.rotation_euler=(-v).to_track_quat('-Z','Y').to_euler(); sc.render.filepath=f"{OUT}/{VAR}-{name}.png"; bpy.ops.render.render(write_still=True)
