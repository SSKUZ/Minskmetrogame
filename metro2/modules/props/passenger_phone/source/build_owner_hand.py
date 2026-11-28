"""Author a closed glTF hand/phone from the owner's single-view reference. No Godot invocation."""
from pathlib import Path
import json,struct,math,hashlib
import numpy as np
from PIL import Image
ROOT=Path(__file__).resolve().parents[1]
SOURCE=ROOT/'art/owner_reference.jpg'
im=Image.open(SOURCE).convert('RGB');a=np.asarray(im);H,W=a.shape[:2]
MPP=.155/955;ORIGIN=(805,537)
blob=bytearray();views=[];accessors=[]
def aligned():
 while len(blob)%4:blob.append(0)
def buffer(data):
 aligned();start=len(blob);blob.extend(data);views.append({'buffer':0,'byteOffset':start,'byteLength':len(data)});return len(views)-1
def acc(values,components,ctype=5126):
 arr=np.asarray(values,dtype='<f4' if ctype==5126 else '<u4').reshape((-1,components));v=buffer(arr.tobytes());d={'bufferView':v,'componentType':ctype,'count':len(arr),'type':{1:'SCALAR',2:'VEC2',3:'VEC3',4:'VEC4'}[components]}
 if components==3:d.update(min=arr.min(axis=0).tolist(),max=arr.max(axis=0).tolist())
 accessors.append(d);return len(accessors)-1
def primitive(v,n,uv,idx,mat):return {'attributes':{'POSITION':acc(v,3),'NORMAL':acc(n,3),'TEXCOORD_0':acc(uv,2)},'indices':acc(idx,1,5125),'material':mat}
def point(x,y,z):return [(x-ORIGIN[0])*MPP,(ORIGIN[1]-y)*MPP,z]
def is_skin(x,y):
 if not(0<=x<W and 0<=y<H):return False
 if 564<=x<=1045 and 54<=y<=1018:return False
 r,g,b=map(float,a[int(y),int(x)]);return r>g+2 and r>48 and r>b*1.05
# Sample silhouette into shared vertices, retaining exact photographic UVs.
step=4;v=[];uv=[];n=[];ids={};tri=[]
def vertex(x,y):
 key=(x,y)
 if key not in ids:
  if not is_skin(x,y):
   candidates=[(xx,yy) for yy in range(max(0,y-5),min(H,y+6)) for xx in range(max(0,x-5),min(W,x+6)) if is_skin(xx,yy)]
   if candidates:x,y=min(candidates,key=lambda q:(q[0]-x)**2+(q[1]-y)**2)
  # Smooth relief is confined to the visible skin; hidden depth is inferred.
  bulge=.004+.009*math.exp(-((x-435)/210)**2-((y-780)/360)**2)
  ids[key]=len(v);v.append(point(x,y,bulge));uv.append([x/(W-1),y/(H-1)]);n.append([0,0,1])
 return ids[key]
for y in range(0,H-1,step):
 for x in range(0,W-1,step):
  xr=min(W-1,x+step);yb=min(H-1,y+step)
  for coords in [[(x,y),(x,yb),(xr,yb)],[(x,y),(xr,yb),(xr,y)]]:
   cx=sum(q[0] for q in coords)/3;cy=sum(q[1] for q in coords)/3
   if is_skin(cx,cy):tri.extend(vertex(*q) for q in coords)
# Closed back and perimeter. No black-background rectangle is part of the hand.
v=np.asarray(v,dtype=float);n=np.asarray(n,dtype=float);uv=np.asarray(uv,dtype=float);count=len(v)
back=v.copy();back[:,2]=-.025-0.4*v[:,2]
back_tri=np.asarray(tri).reshape((-1,3))[:,::-1].reshape(-1)
edges={}
for aa,bb,cc in np.asarray(tri).reshape((-1,3)):
 for q,r in [(aa,bb),(bb,cc),(cc,aa)]:
  key=tuple(sorted((int(q),int(r))));edges[key]=None if key in edges else (int(q),int(r))
sv=[];sn=[];suv=[];si=[]
for edge in edges.values():
 if edge is None:continue
 q,r=edge;points=np.array([v[q],back[q],back[r],v[r]])
 normal=np.cross(points[1]-points[0],points[2]-points[0]);normal/=max(np.linalg.norm(normal),1e-9)
 start=len(sv);sv.extend(points);sn.extend([normal]*4);suv.extend([uv[q],uv[q],uv[r],uv[r]]);si.extend([start,start+1,start+2,start,start+2,start+3])
hand=[primitive(v,n,uv,tri,0),primitive(back,-n,uv,back_tri,1),primitive(sv,sn,suv,si,1)]
# Long ochre sleeve continues the photographed cuff beyond the image boundary.
av=[];an=[];au=[];ai=[];rings=14;segments=48
for j in range(rings):
 t=j/(rings-1);cy=-.090-t*.25;cx=-.049-t*.008;rx=.049-t*.012;rz=.024+t*.006
 for i in range(segments):
  angle=2*math.pi*i/segments;av.append([cx+rx*math.cos(angle),cy,-.013+rz*math.sin(angle)]);an.append([math.cos(angle),.03,math.sin(angle)]);au.append([i/segments,t])
for j in range(rings-1):
 for i in range(segments):
  q=j*segments+i;r=j*segments+(i+1)%segments;s=r+segments;t=q+segments;ai.extend([q,r,s,q,s,t])
arm=[primitive(av,an,au,ai,2)]
# Bevelled rounded smartphone body, with the reference on its front face.
bounds=[568,60,1042,1015];radius=70;perimeter=[]
for cx,cy,start in [(bounds[2]-radius,bounds[1]+radius,-90),(bounds[2]-radius,bounds[3]-radius,0),(bounds[0]+radius,bounds[3]-radius,90),(bounds[0]+radius,bounds[1]+radius,180)]:
 for i in range(17):
  theta=math.radians(start+i*90/16);perimeter.append((cx+radius*math.cos(theta),cy+radius*math.sin(theta)))
pv=[point(805,537,.001)]+[point(x,y,.001) for x,y in perimeter];pu=[[805/(W-1),537/(H-1)]]+[[x/(W-1),y/(H-1)] for x,y in perimeter];pn=[[0,0,1]]*len(pv);pi=[]
for i in range(len(perimeter)):pi.extend([0,1+(i+1)%len(perimeter),1+i])
phone=[primitive(pv,pn,pu,pi,0)]
# Three bevel rings expose the case sides during small pose changes.
bv=[];bn=[];bu=[];bi=[]
for z,scale in [(.0005,1),(-.001,1.006),(-.0085,.98)]:
 for x,y in perimeter:
  xx=805+(x-805)*scale;yy=537+(y-537)*scale;bv.append(point(xx,yy,z));normal=np.array([xx-805,537-yy,0.1]);normal/=np.linalg.norm(normal);bn.append(normal);bu.append([x/(W-1),y/(H-1)])
N=len(perimeter)
for row in range(2):
 for i in range(N):
  q=row*N+i;r=row*N+(i+1)%N;s=r+N;t=q+N;bi.extend([q,r,s,q,s,t])
# Flat closed phone rear.
for i in range(1,N-1):bi.extend([2*N,2*N+i,2*N+i+1])
phone.append(primitive(bv,bn,bu,bi,3))
texture_view=buffer(SOURCE.read_bytes())
materials=[{'name':'OwnerPhotograph','pbrMetallicRoughness':{'baseColorTexture':{'index':0},'metallicFactor':0,'roughnessFactor':.64},'doubleSided':True,'extensions':{'KHR_materials_unlit':{}}},{'name':'InferredSkinBack','pbrMetallicRoughness':{'baseColorFactor':[.69,.46,.35,1],'metallicFactor':0,'roughnessFactor':.64},'doubleSided':True},{'name':'OchreSleeveContinuation','pbrMetallicRoughness':{'baseColorFactor':[.43,.28,.15,1],'metallicFactor':0,'roughnessFactor':.92},'doubleSided':True},{'name':'GraphitePhoneCase','pbrMetallicRoughness':{'baseColorFactor':[.045,.048,.055,1],'metallicFactor':.65,'roughnessFactor':.26},'doubleSided':True}]
doc={'asset':{'version':'2.0','generator':'Minsk Metro owner reference native hand authoring'},'extensionsUsed':['KHR_materials_unlit'],'scene':0,'scenes':[{'nodes':[0]}],'nodes':[{'name':'OwnerHandPhoneSource','children':[1,2,3]},{'name':'DetailedLeftHand','mesh':0},{'name':'ForearmSleeve','mesh':1},{'name':'SmartphoneBody','mesh':2}],'meshes':[{'name':'ClosedOwnerHand','primitives':hand},{'name':'ForearmSleeve','primitives':arm},{'name':'RoundedSmartphone','primitives':phone}],'materials':materials,'textures':[{'source':0}],'images':[{'bufferView':texture_view,'mimeType':'image/jpeg'}],'bufferViews':views,'accessors':accessors,'buffers':[{'byteLength':len(blob)}]}
j=json.dumps(doc,separators=(',',':')).encode();j+=b' '*((-len(j))%4);aligned();total=12+8+len(j)+8+len(blob)
(ROOT/'owner_hand_phone.glb').write_bytes(struct.pack('<4sII',b'glTF',2,total)+struct.pack('<I4s',len(j),b'JSON')+j+struct.pack('<I4s',len(blob),b'BIN\x00')+blob)
profile={'source_pixels':[W,H],'metres_per_pixel':MPP,'origin_pixels':list(ORIGIN),'phone_bounds_pixels':bounds,'screen_bounds_pixels':[609,187,1008,943],'phone_height_m':.155,'default_orientation':'portrait','game_viewport_orientation':'landscape','rotation_z_rad':0,'view_distance_m':.36,'phone_target_height_fraction':.70,'phone_target_width_limit':.72,'screen_centre_fraction':[.57,.54],'raise_duration_s':.34,'lower_duration_s':.25,'source_sha256':hashlib.sha256(SOURCE.read_bytes()).hexdigest(),'source':'art/owner_reference.jpg','source_upload_name':'10474.png','source_encoding':'image/jpeg','model':'owner_hand_phone.glb','limitations':['Photograph-aligned closed relief mesh; visible silhouette and skin texture retain the owner reference. Hidden back, depth, sleeve continuation and case thickness inferred from one photograph.','Rigid hand/device pose; no finger animation or skeleton. A full multiview anatomical hand is not claimed.']}
(ROOT/'hand_profile.json').write_text(json.dumps(profile,ensure_ascii=False,indent=2)+'\n')
print('Authored',len(tri)//3,'front triangles;',total,'GLB bytes')
