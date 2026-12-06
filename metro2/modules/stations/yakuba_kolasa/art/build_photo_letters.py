"""Photo-derived geometric bronze glyphs in metres; no Godot execution/export.
Reference: owner photo 11449.jpg. Dimensions inferred from adjacent 4.8m route board.
"""
from pathlib import Path
import json,math
import numpy as np
import mapbox_earcut as earcut
from shapely.geometry import Polygon, Point
from shapely.ops import unary_union
from shapely.geometry.polygon import orient

def poly(p):return Polygon(p)
def rect(x0,y0,x1,y1):return poly([(x0,y0),(x1,y0),(x1,y1),(x0,y1)])
def stroke(points,w):
 from shapely.geometry import LineString
 return LineString(points).buffer(w/2,cap_style=2,join_style=2)
def glyphs():
 A=poly([(0,0),(.5,1),(1,0),(.7,0),(.6,.24),(.4,.24),(.3,0)]).difference(poly([(.45,.40),(.55,.40),(.5,.53)]))
 L=poly([(0,0),(.5,1),(1,0),(.67,0),(.5,.43),(.33,0)])
 O=Point(.5,.5).buffer(.5,resolution=24).difference(Point(.5,.5).buffer(.16,resolution=24))
 K=unary_union([rect(0,0,.28,1),poly([(.28,.50),(.64,1),(1,1),(.62,.50),(1,0),(.64,0)])])
 C=O.difference(poly([(.52,.5),(1.2,.83),(1.2,.17)]))
 B=unary_union([rect(0,0,.28,1),rect(0,.73,.86,1),Point(.48,.33).buffer(.40,resolution=16)]).intersection(rect(0,0,1,1)).difference(Point(.48,.30).buffer(.10,resolution=12))
 YA=unary_union([rect(.7,0,1,1),rect(.3,.72,.92,1),rect(.3,.42,.90,.65),poly([(.0,0),(.34,0),(.78,.51),(.46,.51)]),poly([(0,.60),(.3,.44),(.3,1),(0,.84)])])
 U=unary_union([poly([(0,1),(.32,1),(.60,.54),(.43,.29)]),poly([(.72,1),(1.04,1),(.43,0),(.1,0)])])
 P=unary_union([rect(0,0,.28,1),rect(.72,0,1,1),rect(0,.74,1,1)])
 SH=unary_union([rect(0,0,.24,1),rect(.4,0,.64,1),rect(.8,0,1.04,1),rect(0,0,1.04,.26)])
 CH=unary_union([rect(.72,0,1,1),stroke([(.10,1),(.10,.52),(.75,.52)],.27)])
 D=unary_union([L,rect(0,0,1,.20),rect(-.10,-.13,.18,.12),rect(.82,-.13,1.10,.12)])
 SOFT=unary_union([rect(0,0,.28,1),Point(.48,.32).buffer(.39,resolution=16)]).intersection(rect(0,0,1,1)).difference(Point(.48,.30).buffer(.10,resolution=12))
 return {'А':A,'Л':L,'О':O,'К':K,'С':C,'Б':B,'Я':YA,'У':U,'П':P,'Ш':SH,'Ч':CH,'Д':D,'Ь':SOFT,'Щ':unary_union([SH,rect(.82,-.13,1.14,.20)])}
def parts(shape):return list(shape.geoms) if hasattr(shape,'geoms') else [shape]
def triangles(shape):
 for pp in parts(shape):
  if pp.is_empty or not isinstance(pp,Polygon) or pp.area<1e-10:continue
  pp=orient(pp,sign=1);pts=[];ends=[]
  for ring in [pp.exterior,*pp.interiors]:pts.extend(list(ring.coords)[:-1]);ends.append(len(pts))
  ids=earcut.triangulate_float64(np.asarray(pts,dtype=np.float64),np.asarray(ends,dtype=np.uint32))
  for i in range(0,len(ids),3):
   face=[pts[int(k)] for k in ids[i:i+3]]
   a,b,c=face
   if (b[0]-a[0])*(c[1]-a[1])-(b[1]-a[1])*(c[0]-a[0])<0:face=[a,c,b]
   yield face
def depth(d):
 if d<.008:return .028+.027*d/.008
 return .055-.034*min(1,(d-.008)/.019)
def build(root):
 from shapely import affinity
 data={'schema':1,'height_m':.24,'horizontal_scale_m':.29,'spacing_m':.048,'reference':'11449.jpg','measurement_status':'Photo-derived proportions; exact dimensions not surveyed','glyphs':{}}
 for ch,shape in glyphs().items():
  shape=affinity.scale(shape,.29,.24,origin=(0,0)).buffer(0)
  minx,miny,maxx,maxy=shape.bounds;w=maxx-minx
  shape=affinity.translate(shape,xoff=-(minx+maxx)/2,yoff=-.12)
  vertices=[]
  def tri(a,b,c):vertices.extend([[round(x,7),round(y,7),round(z,7)] for x,y,z in [a,b,c]])
  boundary=shape.boundary
  for low,high in [(0,.008),(.008,.027),(.027,None)]:
   outer=shape if low==0 else shape.buffer(-low,join_style=2)
   inner=shape.buffer(-high,join_style=2) if high else None
   band=outer.difference(inner) if inner is not None else outer
   for face in triangles(band):
    centre=(sum(v[0] for v in face)/3,sum(v[1] for v in face)/3)
    samples=[(x,y,depth(boundary.distance(Point(x,y)))) for x,y in face]
    mid=(centre[0],centre[1],depth(boundary.distance(Point(*centre))))
    for i in range(3):tri(samples[i],samples[(i+1)%3],mid)
  for face in triangles(shape):tri(*[(x,y,0) for x,y in reversed(face)])
  for pp in parts(shape):
   pp=orient(pp,sign=1)
   for ring in [pp.exterior,*pp.interiors]:
    pts=list(ring.coords)
    for a,b in zip(pts,pts[1:]):
     aa=(*a,0);bb=(*b,0);cc=(*b,.028);dd=(*a,.028);tri(aa,bb,cc);tri(aa,cc,dd)
  unique=[];lookup={};indices=[]
  for v in vertices:
   key=tuple(v)
   if key not in lookup:lookup[key]=len(unique);unique.append(v)
   indices.append(lookup[key])
  data['glyphs'][ch]={'advance_m':round(w,7),'vertices':unique,'indices':indices}
 data['glyphs'][' ']={'advance_m':.12,'vertices':[],'indices':[]}
 (root/'photo_letter_meshes.json').write_text(json.dumps(data,ensure_ascii=False,separators=(',',':'))+'\n')
if __name__=='__main__':build(Path(__file__).parent)
