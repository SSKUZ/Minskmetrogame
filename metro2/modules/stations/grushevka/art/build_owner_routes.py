"""Outlined bilingual route signs, photos 11608/11606. Native SVG assets, no runtime fonts."""
from pathlib import Path
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
import math
p=Path(__file__).parent
font_path=p/'station_route_sans.ttf'
font=TTFont(font_path);gs=font.getGlyphSet();cm=font.getBestCmap();em=font['head'].unitsPerEm
rows=[(110,'МАЛІНАЎКА','МАЛИНОВКА'),(111,'ПЯТРОЎШЧЫНА','ПЕТРОВЩИНА'),(112,'МІХАЛОВА','МИХАЛОВО'),(113,'ГРУШАЎКА','ГРУШЕВКА'),(114,'ІНСТЫТУТ КУЛЬТУРЫ','ИНСТИТУТ КУЛЬТУРЫ'),(115,'ПЛОШЧА ЛЕНІНА','ПЛОЩАДЬ ЛЕНИНА'),(116,'КАСТРЫЧНІЦКАЯ','ОКТЯБРЬСКАЯ'),(117,'ПЛОШЧА ПЕРАМОГІ','ПЛОЩАДЬ ПОБЕДЫ'),(118,'ПЛОШЧА ЯКУБА КОЛАСА','ПЛОЩАДЬ ЯКУБА КОЛАСА'),(119,'АКАДЭМІЯ НАВУК','АКАДЕМИЯ НАУК'),(120,'ПАРК ЧАЛЮСКІНЦАЎ','ПАРК ЧЕЛЮСКИНЦЕВ'),(121,'МАСКОЎСКАЯ','МОСКОВСКАЯ'),(122,'УСХОД','ВОСТОК'),(123,'БАРЫСАЎСКІ ТРАКТ','БОРИСОВСКИЙ ТРАКТ'),(124,'УРУЧЧА','УРУЧЬЕ')]
blue='#29256b';gray='#99939b';yellow='#e5c34a';white='#f3f0df';ink='#30312d'
def width(s,size):return sum(font['hmtx'][cm[ord(c)]][0] for c in s)*size/em
def text(s,x,y,size,fill,center=True):
 if center:x-=width(s,size)/2
 for c in s:
  pen=SVGPathPen(gs);gs[cm[ord(c)]].draw(pen)
  if pen.getCommands():svg.append(f'<path d="{pen.getCommands()}" transform="translate({x:.3f} {y:.3f}) scale({size/em:.7f} {-size/em:.7f})" fill="{fill}"/>')
  x+=font['hmtx'][cm[ord(c)]][0]*size/em
for track in [1,2]:
 data=rows if track==1 else rows[::-1]
 current=next(i for i,row in enumerate(data) if row[0]==113)
 svg=['<svg xmlns="http://www.w3.org/2000/svg" width="2400" height="420" viewBox="0 0 2400 420">']
 # One parallelogram frame follows the sign contour; no rectangular wall photograph.
 svg.append('<path d="M20 360L268 20H2385L2135 360Z" fill="#9a9d94"/><path d="M32 350L273 30H2367L2127 350Z" fill="#eeecdf"/>')
 for i,(code,be,ru) in enumerate(data):
  x=38+i*139
  fill=yellow if code==113 else blue if i<current else gray
  svg.append(f'<path d="M{x} 344H{x+139}L{x+379} 34H{x+240}Z" fill="{fill}" stroke="{white}" stroke-width="3"/>')
  cx=x+69.5+120;cy=189
  angle=-math.degrees(math.atan2(310,240))
  size=min(26,352/max(width(be,1),width(ru,1)))
  svg.append(f'<g transform="translate({cx:.3f} {cy}) rotate({angle:.6f})">')
  text(be,0,-5,size,ink if code==113 else white);text(ru,0,25,size,ink if code==113 else white);svg.append('</g>')
  svg.append(f'<ellipse cx="{x+56}" cy="343" rx="33" ry="17" fill="{blue}"/>');text(str(code),x+56,350,18,white)
  if code in [115,116]:
   bx=x+69.5
   n=3 if code==115 else 2;transfer='#287e69' if code==115 else '#b93554'
   svg.append(f'<path d="M{bx} 361V380" stroke="{transfer}" stroke-width="5"/><circle cx="{bx}" cy="395" r="21" fill="{transfer}"/>');text(str(n),bx,403,26,white)
   label='ВАКЗАЛЬНАЯ' if n==3 else 'КУПАЛАЎСКАЯ'
   label2='ВОКЗАЛЬНАЯ' if n==3 else 'КУПАЛОВСКАЯ'
   # The two interchange labels sit on opposite sides of their badges.
   label_right=(n==3)==(track==2)
   tx=bx+30 if label_right else bx-30
   svg.append(f'<g transform="translate({tx} 385)">')
   for off,value in [(0,label),(19,label2)]:
    start=0 if label_right else -width(value,15)
    text(value,start,off,15,transfer,False)
   svg.append('</g>')
 svg.append('</svg>')
 (p/('wall_route_malinovka.svg' if track==1 else 'wall_route_uruchye.svg')).write_text(''.join(svg))
print('Prepared two route assets with embedded glyph outlines.')
