# Throwaway test: a cute corgi from math shapes (signed distance fields), meshed with OpenVDB.
import bpy, sys, math
import numpy as np
import openvdb as vdb
from mathutils import Vector
OUT = sys.argv[sys.argv.index("--")+1]
H = 0.0085
lo = np.array([-0.85,-0.55,-0.06]); hi = np.array([1.05,0.55,1.45])
n = np.ceil((hi-lo)/H).astype(int)

def L(p,*a): return p-np.array(a,dtype=np.float32)
def ln(p): return np.sqrt((p*p).sum(-1))
def rot(p,ax,deg):
    a=math.radians(deg); c,s=math.cos(a),math.sin(a); q=p.copy(); i,j=[(1,2),(2,0),(0,1)][ax]
    q[...,i]=c*p[...,i]+s*p[...,j]; q[...,j]=-s*p[...,i]+c*p[...,j]; return q
def ell(p,c,r,ry=0,rx=0,rz=0):
    q=L(p,*c)
    if rz: q=rot(q,2,rz)
    if ry: q=rot(q,1,ry)
    if rx: q=rot(q,0,rx)
    r=np.array(r,dtype=np.float32); k0=ln(q/r); k1=ln(q/(r*r))+1e-9
    return k0*(k0-1)/k1
def cap(p,a,b,r1,r2):
    a=np.array(a,dtype=np.float32); b=np.array(b,dtype=np.float32); ba=b-a
    t=np.clip(((p-a)@ba)/(ba@ba),0,1); return ln(p-a-t[...,None]*ba)-(r1+(r2-r1)*t)
def su(a,b,k):
    h=np.maximum(k-np.abs(a-b),0)/k; return np.minimum(a,b)-h*h*h*k/6
def ss(a,b,k): return -su(-a,b,k)
def mir(p): q=p.copy(); q[...,1]=np.abs(q[...,1]); return q

def body(p):
    m=mir(p)
    d=cap(p,(-0.26,0,0.39),(0.18,0,0.40),0.235,0.235)
    d=su(d,ell(p,(-0.33,0,0.40),(0.225,0.255,0.235)),0.10)          # round fluffy bum
    d=su(d,ell(p,(0.30,0,0.44),(0.20,0.215,0.25),ry=-15),0.12)    # chest fluff
    d=su(d,cap(p,(0.22,0,0.50),(0.32,0,0.72),0.20,0.20),0.12)     # neck
    d=su(d,ell(m,(-0.29,0.145,0.27),(0.165,0.115,0.165)),0.08)      # thigh
    d=su(d,cap(m,(-0.33,0.145,0.18),(-0.33,0.145,0.07),0.078,0.070),0.06)
    d=su(d,ell(m,(-0.295,0.145,0.052),(0.098,0.076,0.056)),0.04)
    d=su(d,cap(m,(0.22,0.135,0.28),(0.235,0.135,0.07),0.088,0.070),0.07)
    d=su(d,ell(m,(0.27,0.135,0.052),(0.098,0.076,0.056)),0.04)
    d=su(d,ell(p,(-0.535,0,0.55),(0.070,0.075,0.070),ry=25),0.05) # tail nub
    return d
HX,HZ,HS=0.44,0.83,1.17
def hs(p): return (p-np.array([HX,0,HZ],dtype=np.float32))/HS+np.array([0.47,0,0.90],dtype=np.float32)
def head(p): return head0(hs(p))*HS
def head0(p):
    m=mir(p)
    d=ell(p,(0.47,0,0.90),(0.265,0.295,0.245))
    d=su(d,ell(m,(0.48,0.185,0.805),(0.185,0.165,0.150)),0.12)     # cheeks
    d=su(d,ell(p,(0.675,0,0.790),(0.150,0.125,0.095)),0.09)        # muzzle
    d=su(d,ell(m,(0.725,0.045,0.772),(0.085,0.062,0.060)),0.04)   # whisker pads
    # ears: flat rounded cones, tilted out, scooped in front
    q=rot(L(m,0.40,0.195,1.045),0,-22); q[...,0]*=1.9
    e=cap(q,(0,0,0),(0,0,0.235),0.150,0.040)/1.35
    s=q.copy(); s[...,0]-=0.115
    e=ss(e,cap(s,(0,0,0.02),(0,0,0.215),0.098,0.018)/1.35,0.03)
    d=su(d,e,0.05)
    # smile
    z=0.728+1.6*np.abs(np.abs(p[...,1])-0.045)**1.5*1.2
    g=np.maximum(np.sqrt((p[...,2]-z)**2+(np.maximum(0.68-p[...,0],0))**2)-0.0075,np.abs(p[...,1])-0.10)
    d=ss(d,g,0.012)
    return d
def dog(p): return su(body(p),head(p),0.07)

def grid(f):
    ax=[lo[i]+np.arange(n[i])*H for i in range(3)]
    out=np.empty(n,dtype=np.float32)
    for s in range(0,n[0],16):
        g=np.stack(np.meshgrid(ax[0][s:s+16],ax[1],ax[2],indexing='ij'),-1).astype(np.float32); out[s:s+16]=f(g)
    return out
def mesh(f,name):
    g=vdb.FloatGrid(1.0); g.copyFromArray(np.clip(grid(f),-1,1)); g.transform=vdb.createLinearTransform(voxelSize=H)
    pts,quads=g.convertToQuads(isovalue=0)
    pts=pts+lo; me=bpy.data.meshes.new(name); me.from_pydata(pts.tolist(),[],quads[:,::-1].tolist()); me.update()
    ob=bpy.data.objects.new(name,me); bpy.context.collection.objects.link(ob)
    for q in me.polygons: q.use_smooth=True
    return ob,pts.astype(np.float32)
def sm(e0,e1,x): t=np.clip((x-e0)/(e1-e0),0,1); return t*t*(3-2*t)
def lin(h): c=np.array([int(h[i:i+2],16)/255 for i in (0,2,4)]); return np.where(c<=.04045,c/12.92,((c+.055)/1.055)**2.4)
def mat(name,col=None,rough=.7,attr=False):
    m=bpy.data.materials.new(name); m.use_nodes=True; b=m.node_tree.nodes["Principled BSDF"]
    b.inputs["Roughness"].default_value=rough
    if attr:
        a=m.node_tree.nodes.new("ShaderNodeVertexColor"); a.layer_name="Col"; m.node_tree.links.new(a.outputs[0],b.inputs[0])
        b.inputs["Sheen Weight"].default_value=.25
    else: b.inputs[0].default_value=(*lin(col),1)
    return m

ob,P=mesh(dog,"corgi"); m=mir(P)
orange,white,pink,dark=lin("E8923F"),lin("FFF6E9"),lin("F2A9A0"),lin("3A2622")
w=np.zeros(len(P)); Pb,mb=P,m; Ph=hs(P); mh=mir(Ph); isH=1-sm(-.02,.03,head(P)-body(P))
def add(d,s=.012):
    global w; w=np.maximum(w,1-sm(-s,s,d))
P,m=Ph,mh
add(ell(P,(0.76,0,0.755),(0.20,0.17,0.125)))                      # muzzle
add(ell(P,(0.70,0,0.97),(0.16,0.052,0.22)))                       # blaze
add(ell(m,(0.58,0.15,0.695),(0.25,0.20,0.115)))                     # lower cheeks
w=w*isH; P,m=Pb,mb
add(ell(P,(0.42,0,0.46),(0.23,0.25,0.30),ry=-10))                 # chest bib
add(P[:,2]-0.135-0.02*np.sin(P[:,0]*9)); add(ell(P,(-0.05,0,0.14),(0.60,0.17,0.13)))   # socks, belly
add(ell(m,(-0.55,0.075,0.36),(0.17,0.125,0.17)))                       # white bum
head_w=1-sm(.0,.02,0.0*P[:,0])
col=orange*(1-w[:,None])+white*w[:,None]; P,m=Ph,mh
q=rot(L(m,0.40,0.195,1.045),0,-22); q[:,0]*=1.9; q[:,0]-=0.10
i=(1-sm(-.01,.012,cap(q,(0,0,0.02),(0,0,0.21),0.094,0.018)))*(P[:,2]>1.02)*sm(0.40,0.42,P[:,0]); col=col*(1-i[:,None])+pink*i[:,None]
z=0.728+1.6*np.abs(np.abs(P[:,1])-0.045)**1.5*1.2
g=(1-sm(.004,.011,np.abs(P[:,2]-z)))*(np.abs(P[:,1])<0.10)*(P[:,0]>0.695); col=col*(1-g[:,None])+dark*g[:,None]
ca=ob.data.color_attributes.new("Col","FLOAT_COLOR","POINT"); ca.data.foreach_set("color",np.c_[col,np.ones(len(P))].astype(np.float32).ravel())
ob.data.materials.append(mat("fur",attr=True))
def ball(c,r,ma,rz=0,ry=0):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=48,ring_count=24,location=c,rotation=(0,ry,rz)); o=bpy.context.object; o.scale=r
    bpy.ops.object.shade_smooth(); o.data.materials.append(ma)
blk=mat("eye","1B1210",.12); nose=mat("nose","2A1B1A",.3); hl=mat("hl","FFFFFF",.3)
hl.node_tree.nodes["Principled BSDF"].inputs["Emission Color"].default_value=(1,1,1,1); hl.node_tree.nodes["Principled BSDF"].inputs["Emission Strength"].default_value=1
def hb(c,r,ma,rz=0): ball(tuple((np.array(c)-np.array([.47,0,.90]))*HS+np.array([HX,0,HZ])),tuple(np.array(r)*HS),ma,rz)
hb((0.825,0,0.838),(0.034,0.048,0.032),nose)
from mathutils import Matrix
for s in (1,-1):
    o=Vector((3,s*0.205,0.835)); d=Vector((-1,0,0)); hit,loc,nor,_=ob.ray_cast(o,d)
    nor=(nor+Vector((.9,0,0.05))).normalized()              # look a bit more forward
    R=nor.to_track_quat('X','Z').to_matrix().to_4x4()
    def eb(off,r,ma):
        bpy.ops.mesh.primitive_uv_sphere_add(segments=48,ring_count=24); e=bpy.context.object
        e.matrix_world=Matrix.Translation(loc)@R@Matrix.Translation(off)@Matrix.Diagonal((*r,1)); bpy.ops.object.shade_smooth(); e.data.materials.append(ma)
    eb((-.012,0,0),(.040,.058,.070),blk)
    eb((.020,-.016,.026),(.008,.017,.019),hl)
    eb((.022,.018,-.026),(.005,.008,.008),hl)
print("faces",len(ob.data.polygons))
# scene
sc=bpy.context.scene
for o in list(sc.objects):
    if o.name in("Cube","Light","Camera"): bpy.data.objects.remove(o)
bpy.ops.mesh.primitive_plane_add(size=30); fl=bpy.context.object; fl.data.materials.append(mat("floor","DCE6EC",.9)); fl.is_shadow_catcher=('-T' in sys.argv)
sc.world.use_nodes=True; sc.world.node_tree.nodes["Background"].inputs[0].default_value=(.80,.88,.95,1); sc.world.node_tree.nodes["Background"].inputs[1].default_value=.75
def area(loc,e,size):
    d=bpy.data.lights.new("a","AREA"); d.energy=e; d.size=size; o=bpy.data.objects.new("a",d); sc.collection.objects.link(o); o.location=loc
    o.rotation_euler=(Vector((0.1,0,.5))-Vector(loc)).to_track_quat('-Z','Y').to_euler()
area((2.5,-2.5,3.2),130,2.5); area((-2.5,-1,2.5),50,2)
cd=bpy.data.cameras.new("c"); cam=bpy.data.objects.new("c",cd); sc.collection.objects.link(cam); sc.camera=cam; cd.type='ORTHO'; cd.ortho_scale=1.85
sc.render.engine='CYCLES'; sc.cycles.samples=48; sc.cycles.use_denoising=True; sc.view_settings.view_transform='Standard'
sc.render.film_transparent=('-T' in sys.argv); sc.render.resolution_x=760; sc.render.resolution_y=640
for name,az in (("side",-90),("q",-45),("front",-8)):
    a=math.radians(az); t=Vector((0.08,0,.62)); v=Vector((math.cos(a)*math.cos(.2),math.sin(a)*math.cos(.2),math.sin(.2)))
    cam.location=t+v*6; cam.rotation_euler=(-v).to_track_quat('-Z','Y').to_euler(); sc.render.filepath=f"{OUT}/{name}.png"; bpy.ops.render.render(write_still=True)
