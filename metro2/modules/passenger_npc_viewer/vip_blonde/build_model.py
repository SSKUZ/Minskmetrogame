"""Author the adult VIP variant as portable skinned glTF, without running Godot.

Reuses the project's licensed adult face, loose hair, hands, skeleton and clips.
Only the new character is written. Requires Python, numpy and Pillow.
"""
import copy
import io
import json
import math
from pathlib import Path
import struct
import subprocess

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[3]
OUT = ROOT / 'assets/passengers/vip_blonde'
REF = 'd13ec4c0fedde37f7876dec2ad3d46314c016ffd'
LIFT = .055

def source(path):
    return subprocess.check_output(['git', 'show', REF + ':metro2/' + path], cwd=ROOT)

def read_glb(name):
    raw = source('assets/passengers/' + name + '.glb')
    size = struct.unpack_from('<I', raw, 12)[0]
    return json.loads(raw[20:20+size]), bytearray(raw[28+size:])

doc, binary = read_glb('woman-skirt')
hair_doc, hair_binary = read_glb('woman-longhair')
names = {n.get('name'): i for i, n in enumerate(doc['nodes'])}
joints = {doc['nodes'][n]['name']: i for i, n in enumerate(doc['skins'][0]['joints'])}

def read(index, d=doc, data=None):
    data = binary if data is None else data
    a = d['accessors'][index]
    count = {'SCALAR':1,'VEC2':2,'VEC3':3,'VEC4':4,'MAT4':16}[a['type']]
    dtype = {5126:'<f4',5123:'<u2',5125:'<u4',5121:'u1'}[a['componentType']]
    if 'bufferView' not in a:
        return np.zeros((a['count'], count))
    v = d['bufferViews'][a['bufferView']]
    offset = v.get('byteOffset', 0) + a.get('byteOffset', 0)
    stride = v.get('byteStride', np.dtype(dtype).itemsize*count)
    return np.ndarray((a['count'], count), dtype=dtype, buffer=data,
                      offset=offset, strides=(stride, np.dtype(dtype).itemsize)).copy()

def put(values, kind, component=5126):
    a = np.asarray(values, dtype={5126:'<f4',5123:'<u2',5125:'<u4'}[component])
    while len(binary)%4: binary.append(0)
    offset = len(binary)
    binary.extend(a.tobytes())
    view = len(doc['bufferViews'])
    doc['bufferViews'].append({'buffer':0,'byteOffset':offset,'byteLength':a.nbytes})
    entry = {'bufferView':view,'componentType':component,'count':len(a),'type':kind}
    if kind=='VEC3' and len(a):
        entry.update(min=a.min(axis=0).tolist(), max=a.max(axis=0).tolist())
    doc['accessors'].append(entry)
    return len(doc['accessors'])-1

def unit(v):
    v=np.asarray(v, dtype=float)
    return v/max(np.linalg.norm(v),1e-10)

def qmul(a,b):
    x,y,z,w=a; X,Y,Z,W=b
    return np.array([w*X+x*W+y*Z-z*Y,w*Y-x*Z+y*W+z*X,
                     w*Z+x*Y-y*X+z*W,w*W-x*X-y*Y-z*Z])

def qaxis(axis, angle):
    return np.r_[unit(axis)*math.sin(angle/2),math.cos(angle/2)]

def qmatrix(q):
    x,y,z,w=unit(q)
    return np.array([[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],
                     [2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],
                     [2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]])

def matrixq(m):
    # Stable matrix-to-quaternion conversion, including near-180 degree poses.
    k=np.array([[m[0,0]-m[1,1]-m[2,2],m[1,0]+m[0,1],m[2,0]+m[0,2],m[2,1]-m[1,2]],
                [m[1,0]+m[0,1],m[1,1]-m[0,0]-m[2,2],m[2,1]+m[1,2],m[0,2]-m[2,0]],
                [m[2,0]+m[0,2],m[2,1]+m[1,2],m[2,2]-m[0,0]-m[1,1],m[1,0]-m[0,1]],
                [m[2,1]-m[1,2],m[0,2]-m[2,0],m[1,0]-m[0,1],m.trace()]])/3
    _,vec=np.linalg.eigh(k)
    q=vec[:,-1]
    return q if q[3]>=0 else -q

def rotation_between(a,b):
    a=unit(a); b=unit(b)
    return qmatrix(unit(np.r_[np.cross(a,b),1+np.dot(a,b)]))

def globals_for(d):
    result={}
    def visit(i,parent):
        n=d['nodes'][i]; t=np.eye(4)
        t[:3,:3]=qmatrix(n.get('rotation',[0,0,0,1]))@np.diag(n.get('scale',[1,1,1]))
        t[:3,3]=n.get('translation',[0,0,0]); result[i]=parent@t
        for child in n.get('children',[]): visit(child,result[i])
    for scene in d['scenes']:
        for i in scene['nodes']: visit(i,np.eye(4))
    return result

rest=globals_for(doc)
hr=globals_for(hair_doc)
pos=lambda name:rest[names[name]][:3,3]+np.array([0,LIFT,0])

def material(name,color,roughness=.65,metallic=0):
    doc['materials'].append({'name':name,'pbrMetallicRoughness':{
        'baseColorFactor':list(color)+[1],'roughnessFactor':roughness,'metallicFactor':metallic}})
    return len(doc['materials'])-1

skin=material('VIP warm skin',(.72,.49,.38),.70)
top=material('VIP burgundy satin top',(.20,.012,.040),.43)
skirt=material('VIP graphite fitted skirt',(.025,.028,.040),.72)
stocking=material('VIP sheer charcoal stockings',(.19,.13,.115),.72)
lace=material('VIP stocking woven band',(.035,.025,.030),.86)
leather=material('VIP black patent high heels',(.012,.009,.014),.24)
bagmat=material('VIP oxblood shoulder bag',(.105,.014,.028),.53)
gold=material('VIP champagne hardware',(.72,.51,.24),.32,.78)
seammat=material('VIP stitched leather seams',(.24,.065,.080),.70)

primitives=[]
chew_targets={}
grip_targets={}
original=doc['meshes'][0]['primitives']
base_attributes=original[0]['attributes']
base_points=read(base_attributes['POSITION'])
bone_indices=read(base_attributes['JOINTS_0']).astype(int)
bone_weights=read(base_attributes['WEIGHTS_0'])

# Keep the textured adult head, neck, eyes, brows, lashes and separate fingers.
# All covered torso/old garments/shoes are replaced in this new file only.
for primitive in original:
    title=doc['materials'][primitive['material']]['name']
    if title in ['Outfit','Shoes','Hair']: continue
    p=copy.deepcopy(primitive)
    points=read(p['attributes']['POSITION']); points[:,1]+=LIFT
    p['attributes']['POSITION']=put(points,'VEC3')
    if title=='Skin':
        idx=read(p['indices']).reshape(-1,3).astype(int)
        weights=read(p['attributes']['WEIGHTS_0'])
        bones=read(p['attributes']['JOINTS_0']).astype(int)
        dominant=bones[np.arange(len(bones)),weights.argmax(axis=1)]
        hand=np.isin(dominant,[joints['LeftHand'],joints['RightHand']])
        head=(points[:,1]>1.31+LIFT)&(np.abs(points[:,0])<.13)
        idx=idx[np.all((hand|head)[idx],axis=1)]
        p['indices']=put(idx.reshape(-1,1),'SCALAR',5125)
        chew=np.zeros_like(points)
        # Millimetre-scale closed-mouth chewing, including chin and lower lip.
        m=np.exp(-((points[:,0]/.035)**4)-((points[:,1]-(1.446+LIFT))/.026)**4)
        m*=np.clip((points[:,2]-.075)/.035,0,1)
        chew[:,1]=-.0022*m; chew[:,0]=.0007*m; chew[:,2]=.0006*m
        chew_targets[len(primitives)]=chew
        local=(np.linalg.inv(rest[names['LeftHand']])@np.c_[base_points,np.ones(len(base_points))].T).T[:,:3]
        grip=np.zeros_like(points)
        selected=np.flatnonzero(hand & (dominant==joints['LeftHand']) & (local[:,1]>.032))
        for i in selected:
            length=local[i,1]-.032; angle=min(1.9,length/.025)
            bent=local[i].copy(); bent[1]=.032+.025*math.sin(angle)
            bent[0]+=.025*(1-math.cos(angle))
            grip[i]=rest[names['LeftHand']][:3,:3]@(bent-local[i])
        grip_targets[len(primitives)]=grip
    primitives.append(p)

class Mesh:
    def __init__(self): self.p=[];self.j=[];self.w=[];self.tri=[];self.mat=[]
    def vertex(self,p,weights):
        self.p.append(np.asarray(p)); pairs=list(weights.items())[:4]
        self.j.append([joints[n] for n,w in pairs]+[0]*(4-len(pairs)))
        self.w.append([w for n,w in pairs]+[0]*(4-len(pairs)))
        return len(self.p)-1
    def face(self,a,b,c,mat):self.tri.append((a,b,c));self.mat.append(mat)
    def rings(self,rings,weights,mat,segments=48,choose=None):
        start=len(self.p)
        for r,(centre,rx,rz) in enumerate(rings):
            for k in range(segments):
                theta=2*math.pi*k/segments
                self.vertex(centre+np.array([rx*math.sin(theta),0,rz*math.cos(theta)]),weights(r,k))
        for r in range(len(rings)-1):
            for k in range(segments):
                j=(k+1)%segments;a=start+r*segments+k;b=start+r*segments+j
                c=a+segments;e=b+segments
                paint=choose(np.mean([self.p[a],self.p[b],self.p[c]],axis=0)) if choose else mat
                self.face(a,b,c,paint);self.face(b,e,c,paint)
        return start
    def finish(self):
        points=np.asarray(self.p); normal=np.zeros_like(points)
        for a,b,c in self.tri:
            n=np.cross(points[b]-points[a],points[c]-points[a])
            normal[a]+=n;normal[b]+=n;normal[c]+=n
        normal/=np.maximum(np.linalg.norm(normal,axis=1)[:,None],1e-12)
        # Godot's glTF importer requires UVs when preparing tangent frames.
        # These solid-colour surfaces retain metre-based planar coordinates
        # and an explicit orthonormal tangent, including vertical side faces.
        uv=points[:,[0,1]]
        reference=np.tile([0.,1.,0.],(len(points),1))
        reference[np.abs(normal[:,1])>.9]=[0.,0.,1.]
        tangent=np.cross(reference,normal)
        tangent/=np.maximum(np.linalg.norm(tangent,axis=1)[:,None],1e-12)
        attrs={'POSITION':put(points,'VEC3'),'NORMAL':put(normal,'VEC3'),
               'TEXCOORD_0':put(uv,'VEC2'),
               'TANGENT':put(np.c_[tangent,np.ones(len(points))],'VEC4'),
               'JOINTS_0':put(self.j,'VEC4',5123),'WEIGHTS_0':put(self.w,'VEC4')}
        for paint in sorted(set(self.mat)):
            tris=[t for t,m in zip(self.tri,self.mat) if m==paint]
            primitives.append({'attributes':attrs,'indices':put(np.array(tris).reshape(-1,1),'SCALAR',5125),'material':paint})

mesh=Mesh()

def torso_weights(y):
    t=np.clip((y-.90)/.37,0,1)
    return {'Hips':1-float(t),'Spine2':float(t)}

# A fitted adult silhouette, built as continuous skinned garment/body surfaces.
knots=[(.79,.137,.092),(.87,.158,.115),(.96,.108,.073),(1.04,.105,.076),
       (1.13,.137,.096),(1.21,.150,.108),(1.28,.144,.082),
       (1.31,.150,.067),(1.34,.135,.052),(1.365,.045,.040)]
rings=[]
for y in np.linspace(.79,1.365,49):
    rx=np.interp(y,[k[0] for k in knots],[k[1] for k in knots])
    rz=np.interp(y,[k[0] for k in knots],[k[2] for k in knots])
    rings.append((np.array([0,y+LIFT,.024]),rx,rz))
start=mesh.rings(rings,lambda r,k:torso_weights(rings[r][0][1]-LIFT),skin)
for r in range(len(rings)):
    for k in range(48):
        p=mesh.p[start+r*48+k]; y=p[1]-LIFT
        if p[2]>.024:
            fullness=.040*math.exp(-((y-1.205)/.075)**2)*math.exp(-((abs(p[0])-.073)/.055)**2)
            p[2]+=fullness
        elif y<.95:p[2]-=.015*math.exp(-((y-.86)/.065)**2)
# A separate close-fitting opaque satin garment, with a continuous V neckline
# rather than a stair-stepped material mask on the skin.
garment_start=len(mesh.p)
for r in range(25):
    for k in range(64):
        theta=2*math.pi*k/64
        neckline=(1.175+.160*abs(math.sin(theta))**.75 if math.cos(theta)>=0
                  else 1.275+.060*abs(math.sin(theta))**.75)
        y=1.015+(neckline-1.015)*r/24
        rx=np.interp(y,[q[0] for q in knots],[q[1] for q in knots])
        rz=np.interp(y,[q[0] for q in knots],[q[2] for q in knots])
        x=rx*math.sin(theta);z=.024+rz*math.cos(theta)
        if z>.024:z+=.040*math.exp(-((y-1.205)/.075)**2)*math.exp(-((abs(x)-.073)/.055)**2)
        outward=unit([x,0,z-.024])*.003
        mesh.vertex(np.array([x,y+LIFT,z])+outward,torso_weights(y))
for r in range(24):
    for k in range(64):
        j=(k+1)%64;a=garment_start+r*64+k;b=garment_start+r*64+j
        mesh.face(a,b,a+64,top);mesh.face(b,b+64,a+64,top)

# Short fitted skirt with a separate waist and rounded hem; no old skirt below.
skirt_rings=[]
for y in np.linspace(.697,.995,28):
    rx=np.interp(y,[.697,.78,.87,.94,.995],[.155,.162,.166,.133,.112])
    rz=np.interp(y,[.697,.78,.87,.94,.995],[.105,.121,.133,.095,.080])
    skirt_rings.append((np.array([0,y+LIFT,.014]),rx,rz))
mesh.rings(skirt_rings,lambda r,k:{'Hips':1},skirt)

def limb(side,upper,lower,end,radii,leg=False):
    a=pos(side+upper); b=pos(side+lower); c=pos(side+end)
    rows=[]; weights=[]
    for t in np.linspace(0,2,49):
        p=a+(b-a)*t if t<=1 else b+(c-b)*(t-1)
        radius=np.interp(t,[v[0] for v in radii],[v[1] for v in radii])
        depth=radius*(.89 if leg else .85)
        if leg:p[2]+=.004*math.exp(-((t-.97)/.12)**2)
        rows.append((p,radius,depth))
        w=float(np.clip((t-.78)/.44,0,1))
        weights.append({side+upper:1-w,side+lower:w})
    def paint(p):
        y=p[1]-LIFT
        if leg and y<.659:return lace if y>.639 else stocking
        return skin
    # Rings follow the authored leg axis. Arm cross sections need an axis frame.
    if leg:mesh.rings(rows,lambda r,k:weights[r],skin,choose=paint)
    else:
        origin=len(mesh.p)
        for r,(p,rx,rz) in enumerate(rows):
            tangent=unit((b-a) if r<24 else (c-b))
            x=unit(np.cross(tangent,[0,0,1]));z=unit(np.cross(x,tangent))
            for k in range(48):
                th=2*math.pi*k/48;mesh.vertex(p+x*rx*math.sin(th)+z*rz*math.cos(th),weights[r])
        for r in range(48):
            for k in range(48):
                j=(k+1)%48;a0=origin+r*48+k;b0=origin+r*48+j
                mesh.face(a0,b0,a0+48,skin);mesh.face(b0,b0+48,a0+48,skin)

for side in ['Left','Right']:
    limb(side,'UpLeg','Leg','Foot',[(0,.069),(.27,.073),(.65,.053),(.96,.040),(1.05,.037),(1.30,.046),(1.63,.036),(2,.024)],True)
    limb(side,'Arm','ForeArm','Hand',[(0,.044),(.35,.043),(.95,.029),(1.1,.030),(1.5,.027),(2,.022)])

def tube(points,radii,bone,mat,sides=12,weight_fn=None):
    start=len(mesh.p)
    for i,p in enumerate(points):
        tangent=unit(np.asarray(points[min(i+1,len(points)-1)])-points[max(0,i-1)])
        ref=[0,1,0] if abs(tangent[1])<.9 else [1,0,0]
        x=unit(np.cross(tangent,ref)); z=np.cross(tangent,x)
        for k in range(sides):
            th=2*math.pi*k/sides;mesh.vertex(np.asarray(p)+radii[i]*(x*math.cos(th)+z*math.sin(th)),weight_fn(p) if weight_fn else {bone:1})
    for i in range(len(points)-1):
        for k in range(sides):
            j=(k+1)%sides;a=start+i*sides+k;b=start+i*sides+j
            mesh.face(a,b,a+sides,mat);mesh.face(b,b+sides,a+sides,mat)

for side in [-1,1]:
    strap=[[side*.137,1.315+LIFT,.080],[side*.144,1.358+LIFT,.045],[side*.139,1.325+LIFT,-.035],[side*.129,1.285+LIFT,-.045]]
    tube(strap,[.006]*4,'Spine2',top,12)

# Tapered closed-toe pumps: raised heel seat, curved arch, thin sole and stiletto.
for side in ['Left','Right']:
    ankle=pos(side+'Foot');x=ankle[0];z=ankle[2]
    sections=[(-.050,.116,.002,.003),(-.045,.116,.025,.019),(-.015,.113,.029,.026),
              (.025,.087,.030,.029),(.075,.049,.034,.025),(.125,.028,.029,.017),(.168,.022,.016,.010),(.180,.021,.001,.002)]
    start=len(mesh.p)
    for dz,cy,rx,ry in sections:
        for k in range(48):
            th=2*math.pi*k/48
            mesh.vertex([x+rx*math.sin(th),cy+ry*math.cos(th),z+dz],{side+'Foot':1})
    for r in range(len(sections)-1):
        for k in range(48):
            j=(k+1)%48;a=start+r*48+k;b=start+r*48+j
            mesh.face(a,a+48,b,leather);mesh.face(b,a+48,b+48,leather)
    tube([[x,.010,z-.036],[x,.045,z-.031],[x,.085,z-.021],[x,.114,z-.019]],
         [.004,.0045,.006,.010],side+'Foot',leather,20)

# Rounded handbag body, quilt stitching, clasp and a shoulder strap with
# chest-to-hip skin weights. The strap is part of the rig, never a world prop.
bag_centre=np.array([.226,.94+LIFT,.008])
bagrows=[(bag_centre+[0,y,0],rx,rz) for y,rx,rz in [(-.090,.001,.001),(-.085,.087,.033),(-.080,.106,.043),(.055,.108,.043),(.080,.090,.034),(.085,.001,.001)]]
mesh.rings(bagrows,lambda r,k:{'Hips':1},bagmat)
for y in [-.084,.078]:
    pts=[bag_centre+[.09*math.sin(t),y,.034*math.cos(t)] for t in np.linspace(0,2*math.pi,65)]
    tube(pts,[.0012]*len(pts),'Hips',seammat,8)
for dz in [-.035,.035]:
    pts=[[.23,.99+LIFT,dz],[.20,1.16+LIFT,.115],[.15,1.33+LIFT,.055],[.14,1.34+LIFT,-.04],[.21,1.16+LIFT,-.065],[.25,.99+LIFT,dz]]
    tube(pts,[.006]*len(pts),'Spine2',bagmat,12,lambda p:torso_weights(p[1]-LIFT))
for offset in [-.05,0,.05]:
    tube([[.15+offset,.90+LIFT,.051],[.22+offset,.97+LIFT,.052],[.27+offset,1.00+LIFT,.049]],
         [.0008]*3,'Hips',seammat,6)
tube([[.22,1.005+LIFT,.052],[.24,1.005+LIFT,.052]],[.007,.007],'Hips',gold,16)
mesh.finish()
doc['materials'][top]['doubleSided']=True
doc['materials'][skirt]['doubleSided']=True

# Transfer loose shoulder-length hair from the existing adult long-haired NPC.
hp=next(p for p in hair_doc['meshes'][0]['primitives'] if hair_doc['materials'][p['material']]['name']=='Hair')
hair_points=read(hp['attributes']['POSITION'],hair_doc,hair_binary)
head_source=next(i for i,n in enumerate(hair_doc['nodes']) if n.get('name')=='Head')
alignment=rest[names['Head']]@np.linalg.inv(hr[head_source])
hair_points=(alignment@np.c_[hair_points,np.ones(len(hair_points))].T).T[:,:3]
idx=read(hp['indices'],hair_doc,hair_binary).astype(int)
used=np.unique(idx)
low=hair_points[used,1].min()
mask=hair_points[:,1]<1.45
hair_points[mask,1]=1.265+(hair_points[mask,1]-low)/max(.001,1.45-low)*.185
hair_points[:,1]+=LIFT
hair_normals=read(hp['attributes']['NORMAL'],hair_doc,hair_binary)@alignment[:3,:3].T
hair_normals/=np.maximum(np.linalg.norm(hair_normals,axis=1)[:,None],1e-8)
hair_uv=read(hp['attributes']['TEXCOORD_0'],hair_doc,hair_binary)[used]
remap=np.full(len(hair_points),-1,dtype=int);remap[used]=np.arange(len(used))
idx=remap[idx];hair_points=hair_points[used];hair_normals=hair_normals[used]
hair_material=copy.deepcopy(next(m for m in hair_doc['materials'] if m['name']=='Hair'))
hair_image=hair_doc['images'][hair_doc['textures'][hair_material['pbrMetallicRoughness']['baseColorTexture']['index']]['source']]
doc['materials'].append(hair_material);hair_mat=len(doc['materials'])-1
hair_joint=np.tile([joints['Head'],0,0,0],(len(hair_points),1))
hair_weights=np.tile([1,0,0,0],(len(hair_points),1))
primitives.append({'attributes':{'POSITION':put(hair_points,'VEC3'),'NORMAL':put(hair_normals,'VEC3'),
    'TEXCOORD_0':put(hair_uv,'VEC2'),
    'JOINTS_0':put(hair_joint,'VEC4',5123),'WEIGHTS_0':put(hair_weights,'VEC4')},
    'indices':put(idx,'SCALAR',5125),'material':hair_mat})

# Keep original textures external and shared. Only blonde hair and blue irises
# receive new albedos; source face detail and alpha hair strands remain intact.
OUT.mkdir(parents=True,exist_ok=True)
for im in doc['images']:
    if 'uri' in im:im['uri']='../'+im['uri']

def recolor_texture(uri,filename,mode):
    im=Image.open(io.BytesIO(source('assets/passengers/'+uri))).convert('RGBA')
    a=np.asarray(im).copy();rgb=a[:,:,:3].astype(float)/255
    if mode=='hair':
        lum=rgb@np.array([.2126,.7152,.0722]);t=np.clip((lum-.04)/.72,0,1)**.70
        dark=np.array([.23,.15,.065]);light=np.array([.97,.83,.50])
        a[:,:,:3]=np.clip((dark+(light-dark)*t[:,:,None])*255,0,255).astype('uint8')
    else:
        mx=rgb.max(axis=2);mn=rgb.min(axis=2);mask=(mx-mn>.10)&(mx>.12)&(mn<.75)
        lum=rgb@np.array([.2126,.7152,.0722]);blue=np.stack([lum*.40,lum*.80+.08,lum*.95+.17],axis=2)
        a[:,:,:3][mask]=np.clip(blue[mask]*255,0,255).astype('uint8')
    Image.fromarray(a).save(OUT/filename,optimize=True)
    doc['images'].append({'uri':filename,'name':filename});doc['textures'].append({'source':len(doc['images'])-1})
    return len(doc['textures'])-1

hair_tex=recolor_texture(hair_image['uri'],'blonde_hair.png','hair')
doc['materials'][hair_mat]['pbrMetallicRoughness']['baseColorTexture']={'index':hair_tex}
doc['materials'][hair_mat]['name']='VIP shoulder-length blonde hair'
eye_material=doc['materials'][1]
eye_tex=eye_material['pbrMetallicRoughness']['baseColorTexture']['index']
eye_uri=doc['images'][doc['textures'][eye_tex]['source']]['uri'].removeprefix('../')
eye_material['pbrMetallicRoughness']['baseColorTexture']['index']=recolor_texture(eye_uri,'blue_eyes.png','eyes')

# Morphs are standard glTF targets and belong to this mesh only.
zero_targets={}
for i,p in enumerate(primitives):
    p['attributes']=p['attributes'].copy()
    old_indices=read(p['indices']).astype(int).ravel()
    used=np.unique(old_indices)
    remap=np.full(int(used.max())+1,-1,dtype=int);remap[used]=np.arange(len(used))
    for key,index in list(p['attributes'].items()):
        p['attributes'][key]=put(read(index)[used],doc['accessors'][index]['type'],5123 if key.startswith('JOINTS') else 5126)
    p['indices']=put(remap[old_indices,None],'SCALAR',5125)
    count=len(used)
    if count not in zero_targets:zero_targets[count]=put(np.zeros((count,3)),'VEC3')
    p['targets']=[{'POSITION':put(chew_targets[i][used],'VEC3') if i in chew_targets else zero_targets[count]},
                  {'POSITION':put(grip_targets[i][used],'VEC3') if i in grip_targets else zero_targets[count]}]
doc['meshes'][0]={'name':'VIP adult blonde passenger','primitives':primitives,
                  'weights':[0,1],'extras':{'targetNames':['VipChew','HandbagGrip']}}
doc['nodes'][0]['name']='VIPBlondeAdult'
doc['nodes'][names['Hips']]['translation'][1]+=LIFT
ib=read(doc['skins'][0]['inverseBindMatrices']).reshape(-1,4,4).transpose(0,2,1)
shift=np.eye(4);shift[1,3]=-LIFT
ib=np.array([m@shift for m in ib]).transpose(0,2,1).reshape(-1,16)
doc['skins'][0]['inverseBindMatrices']=put(ib,'MAT4')

# Solve the left shoulder bag pose once in bind space. Local rotations then
# inherit torso motion in every original clip; the right hand stays available.
a=pos('LeftArm');b=pos('LeftForeArm');c=pos('LeftHand')
target=np.array([.190,1.165+LIFT,.102]);l1=np.linalg.norm(b-a);l2=np.linalg.norm(c-b)
direction=unit(target-a);distance=np.clip(np.linalg.norm(target-a),abs(l1-l2)+.01,l1+l2-.01)
bend=np.array([.25,-1,-.12]);bend=unit(bend-direction*np.dot(bend,direction))
along=(l1*l1-l2*l2+distance*distance)/(2*distance)
elbow=a+direction*along+bend*math.sqrt(max(0,l1*l1-along*along));wrist=a+direction*distance
upper_global=rotation_between(b-a,elbow-a)@rest[names['LeftArm']][:3,:3]
fore_global=rotation_between(c-b,wrist-elbow)@rest[names['LeftForeArm']][:3,:3]
hand_global=np.array([[0,0,1],[0,1,0],[-1,0,0]])
fixed={'LeftShoulder':doc['nodes'][names['LeftShoulder']]['rotation'],
       'LeftArm':matrixq(rest[names['LeftShoulder']][:3,:3].T@upper_global).tolist(),
       'LeftForeArm':matrixq(upper_global.T@fore_global).tolist(),
       'LeftHand':matrixq(fore_global.T@hand_global).tolist()}

for animation in doc['animations']:
    duration=max(float(read(s['input']).max()) for s in animation['samplers'])
    walking=animation.get('name')=='Walk'
    for channel in animation['channels']:
        sampler=animation['samplers'][channel['sampler']];node=channel['target'].get('node')
        name=doc['nodes'][node].get('name');path=channel['target']['path']
        values=read(sampler['output']).astype(float);times=read(sampler['input']).ravel()
        if name=='Hips' and path=='translation':values[:,1]+=LIFT
        if name in fixed and path=='rotation':values[:]=fixed[name]
        if walking and path=='rotation' and name in ['Hips','Spine2','LeftUpLeg','RightUpLeg']:
            for i,t in enumerate(times):
                phase=2*math.pi*t/max(duration,.01)
                if name=='Hips':q=qmul(qaxis([0,1,0],.055*math.sin(phase)),qaxis([0,0,1],.035*math.sin(phase)))
                elif name=='Spine2':q=qaxis([0,0,1],-.022*math.sin(phase))
                else:q=qaxis([0,0,1],-.025 if name=='LeftUpLeg' else .025)
                values[i]=unit(qmul(values[i],q))
        sampler['output']=put(values,doc['accessors'][sampler['output']]['type'])
    for name,q in fixed.items():
        if not any(c['target'].get('node')==names[name] and c['target']['path']=='rotation' for c in animation['channels']):
            sampler=len(animation['samplers']);animation['samplers'].append({'input':put([[0],[duration]],'SCALAR'),'output':put([q,q],'VEC4'),'interpolation':'LINEAR'})
            animation['channels'].append({'sampler':sampler,'target':{'node':names[name],'path':'rotation'}})
    frames=max(2,math.ceil(duration*30)+1);times=np.linspace(0,duration,frames)
    # Integral cycles close exactly at the loop boundary. Lips stay closed.
    cycles=max(1,round(duration*1.6));chew=(.5-.5*np.cos(2*math.pi*cycles*times/max(duration,.01)))*.68
    values=np.c_[chew,np.ones(frames)].reshape(-1,1)
    sampler=len(animation['samplers']);animation['samplers'].append({'input':put(times[:,None],'SCALAR'),'output':put(values,'SCALAR'),'interpolation':'LINEAR'})
    animation['channels'].append({'sampler':sampler,'target':{'node':0,'path':'weights'}})

doc['asset']['generator']='Minsk Metro adult VIP authoring; original rig and licensed face/hair retained'
doc['asset']['extras']={'age_years':27,'adult':True,'heel_height_m':.105,'variant':'vip-blonde',
    'animation_notes':'Original foot timing, individual hip-led walk, rigged bag hold, closed-mouth chewing morph.'}
# Compact only this authored asset: discard superseded source buffers while
# preserving every live accessor, skin matrix, animation channel and image.
live=set()
for p in primitives:
    live.update(p['attributes'].values());live.add(p['indices'])
    for t in p['targets']:live.update(t.values())
for animation in doc['animations']:
    for s in animation['samplers']:live.update([s['input'],s['output']])
live.add(doc['skins'][0]['inverseBindMatrices'])
accessor_map={old:new for new,old in enumerate(sorted(live))}
views=sorted({doc['accessors'][a]['bufferView'] for a in live})
view_map={old:new for new,old in enumerate(views)}
new_binary=bytearray();new_views=[]
for old in views:
    view=copy.deepcopy(doc['bufferViews'][old]);offset=view.get('byteOffset',0)
    while len(new_binary)%4:new_binary.append(0)
    view['byteOffset']=len(new_binary);new_binary.extend(binary[offset:offset+view['byteLength']]);new_views.append(view)
new_accessors=[]
for old in sorted(live):
    a=copy.deepcopy(doc['accessors'][old]);a['bufferView']=view_map[a['bufferView']];new_accessors.append(a)
for p in primitives:
    p['attributes']={k:accessor_map[v] for k,v in p['attributes'].items()};p['indices']=accessor_map[p['indices']]
    for t in p['targets']:
        for key in t:t[key]=accessor_map[t[key]]
for animation in doc['animations']:
    for s in animation['samplers']:
        s['input']=accessor_map[s['input']];s['output']=accessor_map[s['output']]
doc['skins'][0]['inverseBindMatrices']=accessor_map[doc['skins'][0]['inverseBindMatrices']]
doc['accessors']=new_accessors;doc['bufferViews']=new_views;binary=new_binary
doc['buffers']=[{'byteLength':len(binary)}]
js=json.dumps(doc,separators=(',',':')).encode();js+=b' '*((-len(js))%4)
binary.extend(b'\x00'*((-len(binary))%4))
glb=struct.pack('<III',0x46546c67,2,12+8+len(js)+8+len(binary))+struct.pack('<II',len(js),0x4e4f534a)+js+struct.pack('<II',len(binary),0x004e4942)+binary
(OUT/'vip_blonde.glb').write_bytes(glb)
print('Authored VIP source GLB:',len(glb),'bytes; no engine execution or export')
