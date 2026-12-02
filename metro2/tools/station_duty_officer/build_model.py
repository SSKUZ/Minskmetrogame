"""Build the TZ68 derivative asset; no Godot scene, render or export is run.
Source geometry/rig/mocap: existing MakeHuman/CMU woman-skirt.glb (CC0/MIT).
The source Outfit surface is replaced, never layered with a second costume.
"""
from pathlib import Path
import copy, json, struct, hashlib
import numpy as np
ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT/'assets/passengers/woman-skirt.glb'
OUT = ROOT/'assets/passengers/station_duty_officer'
b = SOURCE.read_bytes(); n = struct.unpack_from('<I', b, 12)[0]
g = json.loads(b[20:20+n]); data = bytearray(b[28+n:])
TYPES = {'SCALAR':1,'VEC2':2,'VEC3':3,'VEC4':4,'MAT4':16}
DTYPES = {5126:'<f4',5123:'<u2',5125:'<u4',5121:'u1'}
def read(i):
    a=g['accessors'][i]; v=g['bufferViews'][a['bufferView']]
    return np.frombuffer(data,dtype=DTYPES[a['componentType']],count=a['count']*TYPES[a['type']],offset=v.get('byteOffset',0)+a.get('byteOffset',0)).reshape(a['count'],-1).copy()
def add(a,kind,component=5126):
    a=np.asarray(a,dtype=DTYPES[component]); data.extend(b'\0'*(-len(data)%4))
    view=len(g['bufferViews']); g['bufferViews'].append({'buffer':0,'byteOffset':len(data),'byteLength':a.nbytes});data.extend(a.tobytes())
    acc={'bufferView':view,'componentType':component,'count':len(a),'type':kind}
    if kind=='VEC3': acc.update(min=a.min(0).tolist(),max=a.max(0).tolist())
    g['accessors'].append(acc);return len(g['accessors'])-1
original=copy.deepcopy(g['meshes'][0]['primitives']); attrs=original[0]['attributes']
positions=read(attrs['POSITION']); joints=read(attrs['JOINTS_0']); weights=read(attrs['WEIGHTS_0'])
def material(name,color,roughness=.8,metal=0):
    g['materials'].append({'name':name,'pbrMetallicRoughness':{'baseColorFactor':color,'metallicFactor':metal,'roughnessFactor':roughness},'doubleSided':True});return len(g['materials'])-1
navy=material('Uniform navy wool',[.018,.027,.075,1],.86)
white=material('White shirt cotton',[.91,.92,.89,1],.9)
red=material('Red piping and pilotka',[.57,.013,.028,1],.76)
gold=material('Brass buttons and insignia',[.63,.40,.075,1],.3,.72)
black=material('Black leather pumps',[.012,.013,.017,1],.48)
disc_white=material('Signal disc enamel',[.96,.955,.92,1],.36)
disc_dark=material('Signal disc dark centre',[.01,.012,.016,1],.5)
primitives=[]
for p in original:
    name=g['materials'][p['material']]['name']
    if name=='Outfit':
        # Reuse the fitted elegant suit's exact shape, skin and thin silhouette.
        idx=read(p['indices']).reshape(-1,3); centers=positions[idx].mean(1)
        shirt=(centers[:,1]>1.22)&(centers[:,1]<1.365)&(np.abs(centers[:,0])<(.035+(centers[:,1]-1.22)*.28))&(centers[:,2]>.065)
        for mask,mat in [(~shirt,navy),(shirt,white)]:
            if mask.any():
                q=copy.deepcopy(p);q['indices']=add(idx[mask].reshape(-1,1),'SCALAR',5125);q['material']=mat;primitives.append(q)
    elif name=='Shoes':
        # Lower the ankle opening of the derivative shoe, retain its foot fit.
        idx=read(p['indices']).reshape(-1,3);centers=positions[idx].mean(1)
        keep=centers[:,1]<.095
        q=copy.deepcopy(p);q['indices']=add(idx[keep].reshape(-1,1),'SCALAR',5125);q['material']=black;primitives.append(q)
    else: primitives.append(p)
# Existing cloth's panel normal detail is retained on its replacement material.
old_outfit=next(m for m in g['materials'] if m['name']=='Outfit')
if 'normalTexture' in old_outfit:g['materials'][navy]['normalTexture']=copy.deepcopy(old_outfit['normalTexture'])
# Rest transforms allow accessories to follow their actual joint, including the hand.
def rotation(q):
    x,y,z,w=q
    return np.array([[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],[2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],[2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]])
world={}
def visit(i,parent=np.eye(4)):
    node=g['nodes'][i];m=np.eye(4);m[:3,:3]=rotation(node.get('rotation',[0,0,0,1]));m[:3,3]=node.get('translation',[0,0,0]);world[i]=parent@m
    for child in node.get('children',[]):visit(child,world[i])
for i in g['scenes'][g.get('scene',0)]['nodes']:visit(i)
skin=g['skins'][0]['joints']; bones={g['nodes'][i]['name']:skin.index(i) for i in skin}
def mesh(points,faces,mat,bone=None):
    p=np.asarray(points,float);f=np.asarray(faces,int).reshape(-1,3);norm=np.zeros_like(p)
    for tri in f:
        a,c,d=p[tri];normal=np.cross(c-a,d-a)
        for v in tri:norm[v]+=normal
    norm/=np.maximum(np.linalg.norm(norm,axis=1)[:,None],1e-8)
    if bone:
        j=np.zeros((len(p),4),dtype=np.uint16);j[:,0]=bones[bone];w=np.zeros((len(p),4));w[:,0]=1
    else:
        near=np.array([np.argmin(np.sum((positions-point)**2,axis=1)) for point in p]);j=joints[near];w=weights[near]
    a={'POSITION':add(p,'VEC3'),'NORMAL':add(norm,'VEC3'),'JOINTS_0':add(j,'VEC4',5123),'WEIGHTS_0':add(w,'VEC4')}
    primitives.append({'attributes':a,'indices':add(f.reshape(-1,1),'SCALAR',5125),'material':mat})
def tube(path,radius,mat,bone=None):
    p=[];f=[]
    for i,point in enumerate(path):
        axis=np.asarray(path[min(i+1,len(path)-1)])-np.asarray(path[max(0,i-1)])
        axis/=max(np.linalg.norm(axis),1e-9);normal=np.cross(axis,[0,0,1])
        if np.linalg.norm(normal)<.01:normal=np.cross(axis,[0,1,0])
        normal/=np.linalg.norm(normal);other=np.cross(axis,normal)
        for k in range(8):p.append(np.asarray(point)+radius*(np.cos(k*np.pi/4)*normal+np.sin(k*np.pi/4)*other))
    for i in range(len(path)-1):
        for k in range(8):a=i*8+k;c=i*8+(k+1)%8;f.extend([(a,c,c+8),(a,c+8,a+8)])
    mesh(p,f,mat,bone)
def ellipse(center,rx,ry,depth,mat,bone=None,transform=None):
    p=[];f=[]
    for z in [-depth/2,depth/2]:
        p.append(np.asarray(center)+[0,0,z])
        for k in range(48):p.append(np.asarray(center)+[rx*np.cos(k*np.pi/24),ry*np.sin(k*np.pi/24),z])
    for k in range(48):
        a=1+k;c=1+(k+1)%48;f.extend([(0,c,a),(49,a+49,c+49),(a,c,c+49),(a,c+49,a+49)])
    if transform is not None:p=[(transform@np.r_[x,1])[:3] for x in p]
    mesh(p,f,mat,bone)
# Front details are fitted to the actual derivative garment, not guessed torso volume.
cloth=positions[np.unique(read(next(p for p in original if g['materials'][p['material']]['name']=='Outfit')['indices']))]
def front(x,y,lift=.002):
    near=cloth[(abs(cloth[:,1]-y)<.022)&(abs(cloth[:,0]-x)<.025)]
    z=float(near[:,2].max()) if len(near) else .14
    return [x,y,z+lift]
for y in [1.18,1.08,.98,.89]:ellipse(front(.017,y,.004),.006,.006,.003,gold)
for side in [-1,1]:
    tube([front(side*.10,1.19),front(side*.068,1.13),front(side*.035,1.215),front(side*.064,1.32)],.0015,navy)
    tube([front(side*.075,.97),front(side*.135,.99)],.0015,red)
    # Flat shoulder boards and thin brass edging, weighted to the source skin.
    a=front(side*.105,1.345,.003);c=front(side*.178,1.325,.003)
    tube([a,c],.004,navy);tube([np.asarray(a)+[0,.003,0],np.asarray(c)+[0,.003,0]],.0012,gold)
# Shirt collar and narrow tie; thin surfaces, with the original garment removed.
mesh([front(-.035,1.34,.005),front(0,1.30,.007),front(-.025,1.285,.007),front(.035,1.34,.005),front(.025,1.285,.007)],[(0,1,2),(3,4,1)],white)
mesh([front(0,1.315,.01),front(-.013,1.29,.01),front(-.01,1.225,.01),front(0,1.211,.01),front(.01,1.225,.01),front(.013,1.29,.01)],[(0,1,5),(1,2,4),(1,4,5),(2,3,4)],navy)
# Pilotka: oval base, folded/tapered crown; head-bound, not an oversized sphere.
rings=[(1.565,.074,.102),(1.602,.073,.098),(1.654,.035,.080),(1.665,.008,.070)]
p=[];f=[]
for y,rx,rz in rings:
    for k in range(64):
        a=k*np.pi/32;p.append([rx*np.cos(a),y+.008*np.sin(a),.002+rz*np.sin(a)])
for row in range(len(rings)-1):
    for k in range(64):a=row*64+k;c=row*64+(k+1)%64;f.extend([(a,c,c+64),(a,c+64,a+64)])
f.extend([(192,192+k,192+k+1) for k in range(1,63)])
mesh(p,f,red,'Head')
for y,rx,rz in [rings[1],rings[-1]]:
    path=[[rx*np.cos(a),y+.008*np.sin(a)+.002,.002+rz*np.sin(a)] for a in np.linspace(0,2*np.pi,81)];tube(path,.0013,gold,'Head')
ellipse([0,1.607,.101],.016,.008,.002,gold,'Head')
# White enamel signal disc, dark central circle, handle in the right hand.
hand=world[skin[bones['RightHand']]]
ellipse([0,.233,-.016],.105,.105,.006,disc_white,'RightHand',hand)
ellipse([0,.233,-.020],.039,.039,.001,disc_dark,'RightHand',hand)
ellipse([0,.233,-.012],.039,.039,.001,disc_dark,'RightHand',hand)
path=[(hand@np.r_[p,1])[:3] for p in [[0,.045,-.016],[0,.14,-.016]]];tube(path,.009,disc_dark,'RightHand')
# Measure the existing mocap stance displacement. This reads animation data only;
# no game, scene, renderer or physics simulation is executed.
def walk_profile():
    clip=next(a for a in g['animations'] if a['name']=='Walk')
    duration=max(float(read(s['input'])[-1,0]) for s in clip['samplers'])
    tracks=[]
    for channel in clip['channels']:
        sampler=clip['samplers'][channel['sampler']]
        tracks.append((channel['target']['node'],channel['target']['path'],read(sampler['input'])[:,0],read(sampler['output'])))
    samples={'left':[],'right':[]}
    for time in np.linspace(0,duration,129):
        overrides={}
        for node,path,times,values in tracks:
            index=min(max(int(np.searchsorted(times,time,side='right'))-1,0),len(times)-2)
            alpha=float(np.clip((time-times[index])/max(float(times[index+1]-times[index]),1e-8),0,1))
            a=values[index].copy();b=values[index+1].copy()
            if path=='rotation' and np.dot(a,b)<0:b=-b
            value=a*(1-alpha)+b*alpha
            if path=='rotation':value/=np.linalg.norm(value)
            overrides[(node,path)]=value
        posed={}
        def pose(i,parent=np.eye(4)):
            node=g['nodes'][i];m=np.eye(4)
            m[:3,:3]=rotation(overrides.get((i,'rotation'),node.get('rotation',[0,0,0,1])))
            m[:3,3]=overrides.get((i,'translation'),node.get('translation',[0,0,0]))
            posed[i]=parent@m
            for child in node.get('children',[]):pose(child,posed[i])
        for root in g['scenes'][g.get('scene',0)]['nodes']:pose(root)
        hip=posed[skin[bones['Hips']]][:3,3]
        for side in ['left','right']:
            foot=posed[skin[bones[side.capitalize()+'Foot']]][:3,3].copy()
            # Runtime suppresses source pelvis X/Z drift in the same way.
            foot[[0,2]]-=hip[[0,2]]-world[skin[bones['Hips']]][[0,2],3]
            samples[side].append(foot)
    speeds=[];contacts={}
    for side,values in samples.items():
        points=np.asarray(values);velocity=np.gradient(points[:,2],duration/128)
        mask=(points[:,1]<points[:,1].min()+.035)&(velocity<-.12)
        speeds.extend((-velocity[mask]).tolist())
        contacts[side]=mask[:-1].tolist()
    stride=float(np.median(speeds)*duration) if speeds else 1.10
    return {'cycle_seconds':duration,'stride_m':stride,'stance_masks_128':contacts}
profile=walk_profile()
g['meshes'][0]['primitives']=primitives;g['meshes'][0]['name']='StationDutyOfficer';g['nodes'][0]['name']='StationDutyOfficer'
for image in g.get('images',[]):
    if 'uri' in image:image['uri']='../'+image['uri']
g['asset']['generator']='Minsk metro TZ68 derivative builder'
g['buffers'][0]['byteLength']=len(data)
encoded=json.dumps(g,separators=(',',':')).encode();encoded+=b' '*(-len(encoded)%4);data.extend(b'\0'*(-len(data)%4))
result=struct.pack('<III',0x46546c67,2,12+8+len(encoded)+8+len(data))+struct.pack('<II',len(encoded),0x4e4f534a)+encoded+struct.pack('<II',len(data),0x004e4942)+data
OUT.mkdir(parents=True,exist_ok=True);(OUT/'station_duty_officer.glb').write_bytes(result)
metadata={'source':'res://assets/passengers/woman-skirt.glb','source_sha256':hashlib.sha256(b).hexdigest(),'model_sha256':hashlib.sha256(result).hexdigest(),'height_m':1.665,'uniform':'Replacement of source Outfit surface; shared body skin/rig, original unchanged. Fitted source garment, split cotton insert, new tie/collar, brass, pilotka and right-hand signal disc.','animations':['Idle','Walk','Talk'],'reference':'uniform_reference.jpg','walk_cycle_seconds':profile['cycle_seconds'],'stride_m':profile['stride_m'],'stance_masks_128':profile['stance_masks_128'],'stride_note':'Measured from planted-foot backward velocity in the source mocap. Runtime stance locking and two-bone foot correction; final fit requires owner observation.','roblox_export':False,'visual_validation':'Not performed (ZERO TESTING).'}
(OUT/'model.json').write_text(json.dumps(metadata,ensure_ascii=False,indent=2)+'\n')
print('Created derivative GLB:',len(result),'bytes')
