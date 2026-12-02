"""Derivative worker assets: original clothes + 4 mm fitted, skinned vest.
No Godot scene/render/export. Original passenger resources remain untouched.
"""
from pathlib import Path
import struct,json,hashlib
import numpy as np
from PIL import Image,ImageDraw
ROOT=Path(__file__).resolve().parents[2]
OUT=ROOT/'assets/passengers/workers';OUT.mkdir(parents=True,exist_ok=True)
# A flat woven-cloth albedo, with markings in the same surface (no raised boxes).
im=Image.new('RGB',(256,512),(244,105,14));draw=ImageDraw.Draw(im)
for y in [329,420]:draw.rectangle((0,y-15,255,y+15),fill=(209,220,207))
for x in [65,190]:draw.rectangle((x-9,0,x+9,511),fill=(209,220,207))
im.save(OUT/'vest_visibility.png')
profiles=[]
for source_name in ['man-casual-low','man-shirt-low']:
 source=ROOT/'assets/passengers'/f'{source_name}.glb';raw=source.read_bytes();n=struct.unpack_from('<I',raw,12)[0]
 g=json.loads(raw[20:20+n]);data=bytearray(raw[28+n:])
 sizes={'SCALAR':1,'VEC2':2,'VEC3':3,'VEC4':4,'MAT4':16};types={5126:'<f4',5123:'<u2',5125:'<u4',5121:'u1'}
 def read(i):
  a=g['accessors'][i];v=g['bufferViews'][a['bufferView']]
  return np.frombuffer(data,dtype=types[a['componentType']],count=a['count']*sizes[a['type']],offset=v.get('byteOffset',0)+a.get('byteOffset',0)).reshape(a['count'],-1).copy()
 def add(a,kind,component=5126):
  a=np.asarray(a,dtype=types[component]);data.extend(b'\0'*(-len(data)%4));view=len(g['bufferViews']);g['bufferViews'].append({'buffer':0,'byteOffset':len(data),'byteLength':a.nbytes});data.extend(a.tobytes())
  ac={'bufferView':view,'componentType':component,'count':len(a),'type':kind}
  if kind=='VEC3':ac.update(min=a.min(0).tolist(),max=a.max(0).tolist())
  g['accessors'].append(ac);return len(g['accessors'])-1
 skin=g['skins'][0];joint_count=len(skin['joints']);inv=read(skin['inverseBindMatrices']).reshape(-1,4,4).transpose(0,2,1)
 bind={g['nodes'][j]['name']:np.linalg.inv(inv[i])[:3,3] for i,j in enumerate(skin['joints'])}
 low=float(bind['Hips'][1]+.025);top=float(bind['Neck'][1]-.014);midz=float(bind['Spine2'][2])
 shoulder=float(abs(bind['LeftArm'][0])+.024)
 cloth_primitives=[p for m in g['meshes'] for p in m['primitives'] if g['materials'][p['material']].get('name')=='Outfit']
 vertices=[];normals=[];joints=[];weights=[];uv=[];indices=[]
 def clipped(poly,field):
  out=[]
  for a,b in zip(poly,poly[1:]+poly[:1]):
   fa=float(field(a));fb=float(field(b));ina=fa>=0;inb=fb>=0
   if ina:out.append(a)
   if ina!=inb:out.append(a+(b-a)*fa/(fa-fb))
  return out
 for prim in cloth_primitives:
  a=prim['attributes'];p=read(a['POSITION']);normal=read(a['NORMAL']);js=read(a['JOINTS_0']);ws=read(a['WEIGHTS_0']);tri=read(prim['indices']).reshape(-1,3)
  dense=np.zeros((len(p),joint_count))
  for j in range(4):dense[np.arange(len(p)),js[:,j].astype(int)]+=ws[:,j]
  for ids in tri:
   poly=[np.r_[p[i],normal[i],dense[i]] for i in ids]
   # Waist/neck and curved armholes follow this model's actual bind dimensions.
   def width(v):return shoulder-.025*np.clip((top-.09-v[1])/.14,0,1)
   for field in [lambda v:v[1]-low,lambda v:top-v[1],lambda v:width(v)-abs(v[0]),lambda v:max(abs(v[0])-.012,midz-v[2])]:
    poly=clipped(poly,field)
    if len(poly)<3:break
   if len(poly)<3:continue
   for k in range(1,len(poly)-1):
    for v in [poly[0],poly[k],poly[k+1]]:
     no=v[3:6];no=no/max(np.linalg.norm(no),1e-8)
     pos=v[:3]+no*.004
     skin_weights=v[6:];best=np.argsort(skin_weights)[-4:][::-1];w=skin_weights[best];w/=max(w.sum(),1e-8)
     indices.append(len(vertices));vertices.append(pos);normals.append(no);joints.append(best);weights.append(w)
     uv.append([np.clip(.5+v[0]/(shoulder*2),0,1),1-(v[1]-low)/(top-low)])
 # All original mesh primitives are kept; the only additional surface is cloth.
 for image in g.get('images',[]):
  if 'uri'in image:image['uri']='../'+image['uri']
 img=len(g.setdefault('images',[]));g['images'].append({'uri':'vest_visibility.png'})
 samp=len(g.setdefault('samplers',[]));g['samplers'].append({'magFilter':9729,'minFilter':9987,'wrapS':33071,'wrapT':33071})
 tex=len(g.setdefault('textures',[]));g['textures'].append({'source':img,'sampler':samp})
 mat=len(g['materials']);g['materials'].append({'name':'Thin fitted safety vest, 4mm stand-off','doubleSided':True,'pbrMetallicRoughness':{'baseColorTexture':{'index':tex},'metallicFactor':.025,'roughnessFactor':.87}})
 attrs={'POSITION':add(vertices,'VEC3'),'NORMAL':add(normals,'VEC3'),'TEXCOORD_0':add(uv,'VEC2'),'JOINTS_0':add(joints,'VEC4',5123),'WEIGHTS_0':add(weights,'VEC4')}
 g['meshes'][0]['primitives'].append({'attributes':attrs,'indices':add(np.asarray(indices).reshape(-1,1),'SCALAR',5125),'material':mat})
 g['asset']['generator']='Minsk metro fitted worker derivative; original rig and clips retained'
 g['buffers'][0]['byteLength']=len(data);encoded=json.dumps(g,separators=(',',':')).encode();encoded+=b' '*(-len(encoded)%4);data.extend(b'\0'*(-len(data)%4))
 result=struct.pack('<III',0x46546c67,2,28+len(encoded)+len(data))+struct.pack('<II',len(encoded),0x4e4f534a)+encoded+struct.pack('<II',len(data),0x004e4942)+data
 filename=source_name.replace('-low','-worker')+'.glb';(OUT/filename).write_bytes(result)
 # Measure foot stance displacement from the retained Walk clip for its tempo.
 def rotation(q):
  x,y,z,w=q;return np.array([[1-2*(y*y+z*z),2*(x*y-z*w),2*(x*z+y*w)],[2*(x*y+z*w),1-2*(x*x+z*z),2*(y*z-x*w)],[2*(x*z-y*w),2*(y*z+x*w),1-2*(x*x+y*y)]])
 clip=next(a for a in g['animations'] if a['name']=='Walk');duration=max(float(read(s['input'])[-1,0]) for s in clip['samplers']);tracks=[]
 for channel in clip['channels']:
  sampler=clip['samplers'][channel['sampler']];tracks.append((channel['target']['node'],channel['target']['path'],read(sampler['input'])[:,0],read(sampler['output'])))
 feet={'LeftFoot':[],'RightFoot':[]}
 for time in np.linspace(0,duration,129):
  overrides={}
  for node,path,times,values in tracks:
   i=min(max(int(np.searchsorted(times,time,side='right'))-1,0),len(times)-2);alpha=float(np.clip((time-times[i])/max(float(times[i+1]-times[i]),1e-8),0,1));a=values[i].copy();b=values[i+1].copy()
   if path=='rotation'and np.dot(a,b)<0:b=-b
   value=a*(1-alpha)+b*alpha
   if path=='rotation':value/=np.linalg.norm(value)
   overrides[node,path]=value
  posed={}
  def pose(i,parent=np.eye(4)):
   node=g['nodes'][i];m=np.eye(4);m[:3,:3]=rotation(overrides.get((i,'rotation'),node.get('rotation',[0,0,0,1])));m[:3,3]=overrides.get((i,'translation'),node.get('translation',[0,0,0]));posed[i]=parent@m
   for child in node.get('children',[]):pose(child,posed[i])
  for root in g['scenes'][g.get('scene',0)]['nodes']:pose(root)
  names={g['nodes'][j]['name']:j for j in skin['joints']};hip=posed[names['Hips']][:3,3]
  for foot in feet:
   point=posed[names[foot]][:3,3].copy();point[[0,2]]-=hip[[0,2]];feet[foot].append(point)
 speeds=[]
 for foot,points in feet.items():
  points=np.asarray(points);vel=np.gradient(points[:,2],duration/128);mask=(points[:,1]<points[:,1].min()+.035)&(vel<-.12);speeds.extend((-vel[mask]).tolist())
 stride=float(np.median(speeds)*duration)
 profiles.append({'file':'res://assets/passengers/workers/'+filename,'source':'res://assets/passengers/'+source_name+'.glb','source_sha256':hashlib.sha256(raw).hexdigest(),'sha256':hashlib.sha256(result).hexdigest(),'vest_offset_m':.004,'vest_vertices':len(vertices),'walk_cycle_seconds':duration,'stride_m':stride,'shoulder_half_width_m':shoulder,'hem_y_m':low,'neck_y_m':top})
 print(filename,len(result),'bytes;',len(vertices)//3,'vest triangles')
(OUT/'fitting.json').write_text(json.dumps({'schema':1,'units':'metres','models':profiles,'method':'Clipped original garment triangles, interpolated original four-joint weights and normals. Shoulder panels retained, front opening and armholes cut. No box overlays, limb shells or forced arm poses.','validation':'No scene or visual checks (ZERO TESTING).'},indent=2)+'\n')
