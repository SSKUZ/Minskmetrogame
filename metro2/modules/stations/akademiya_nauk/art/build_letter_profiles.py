"""Prepare clean native glyph contours from the retained station font, in metres.
No Godot execution, rendering or export. Re-run only when the font/profile changes.
Dependencies: fontTools, shapely, mapbox-earcut, numpy.
"""
from pathlib import Path
import json, math
import numpy as np
import mapbox_earcut as earcut
from fontTools.ttLib import TTFont
from fontTools.pens.basePen import BasePen
from shapely.geometry import Polygon, GeometryCollection
from shapely.geometry.polygon import orient

class OutlinePen(BasePen):
    def __init__(self, glyphs):
        super().__init__(glyphs); self.rings=[]; self.ring=[]
    def _moveTo(self,p):self.ring=[p]
    def _lineTo(self,p):self.ring.append(p)
    def _qCurveToOne(self,c,p):
        a=self._getCurrentPoint()
        for i in range(1,13):
            t=i/12;u=1-t;self.ring.append((u*u*a[0]+2*u*t*c[0]+t*t*p[0],u*u*a[1]+2*u*t*c[1]+t*t*p[1]))
    def _curveToOne(self,c,d,p):
        a=self._getCurrentPoint()
        for i in range(1,17):
            t=i/16;u=1-t;self.ring.append((u**3*a[0]+3*u*u*t*c[0]+3*u*t*t*d[0]+t**3*p[0],u**3*a[1]+3*u*u*t*c[1]+3*u*t*t*d[1]+t**3*p[1]))
    def _closePath(self):
        if len(self.ring)>2:self.rings.append(self.ring)
        self.ring=[]
    def _endPath(self):self._closePath()

def build(root):
    font=TTFont(root/'station_letters.ttf');glyphs=font.getGlyphSet();cmap=font.getBestCmap();scale=72*.0048/font['head'].unitsPerEm
    cap=(font['glyf'][cmap[ord('А')]].yMax)*scale
    data={'schema':1,'units':'metres','font_source':'station_letters.ttf','font_size_px':72,'pixel_size_m':.0048,'spacing_m':.035,'layers':[{'offset_m':.0015,'centre_z_m':0,'depth_m':.045,'material':'dark'},{'offset_m':0,'centre_z_m':.027,'depth_m':.007,'material':'metal'},{'offset_m':-.005,'centre_z_m':.032,'depth_m':.003,'material':'dark'},{'offset_m':-.008,'centre_z_m':.035,'depth_m':.0015,'material':'metal'}],'glyphs':{}}
    for char in sorted(set('АКАДЭМІЯ НАВУКАКАДЕМИЯ НАУК')):
        name=cmap[ord(char)];advance=font['hmtx'][name][0]*scale
        pen=OutlinePen(glyphs);glyphs[name].draw(pen)
        shape=GeometryCollection()
        for ring in pen.rings:
            poly=Polygon([((x*scale)-advance/2,y*scale-cap/2) for x,y in ring]).buffer(0)
            shape=shape.symmetric_difference(poly)
        layers=[]
        for layer in data['layers']:
            clean=shape.buffer(layer['offset_m'],join_style=2).buffer(0).simplify(.00005,preserve_topology=True)
            parts=list(clean.geoms) if hasattr(clean,'geoms') else [clean]
            profiles=[]
            for poly in parts:
                if poly.is_empty or not isinstance(poly,Polygon) or poly.area<1e-8:continue
                poly=orient(poly,sign=1)
                points=[];ends=[]
                for ring in [poly.exterior,*poly.interiors]:
                    points.extend(list(ring.coords)[:-1]);ends.append(len(points))
                indices=earcut.triangulate_float64(np.asarray(points,dtype=np.float64),np.asarray(ends,dtype=np.uint32)).tolist()
                profiles.append({'points':[[round(x,7),round(y,7)] for x,y in points],'ring_ends':ends,'triangles':indices})
            layers.append(profiles)
        data['glyphs'][char]={'advance_m':round(advance,7),'layers':layers}
    (root/'letter_profiles.json').write_text(json.dumps(data,ensure_ascii=False,separators=(',',':'))+'\n')
if __name__=='__main__':build(Path(__file__).parent)
