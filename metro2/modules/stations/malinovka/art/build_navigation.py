"""Outlined bilingual wayfinding from owner photos 9016/9017/9024; offline asset source.
Uses DejaVu Sans Bold glyphs; generated SVGs contain paths, no runtime SVG text/fonts.
"""
from pathlib import Path
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from html import escape
import json

ROOT=Path(__file__).parent
FONT=Path('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf')
font=TTFont(FONT)
glyphs=font.getGlyphSet();cmap=font.getBestCmap();units=font['head'].unitsPerEm

def label(text,cx,baseline,size,max_width,colour):
    advance=sum(font['hmtx'][cmap[ord(c)]][0] for c in text)
    scale=min(size/units,max_width/advance)
    x=cx-advance*scale/2
    result=[f'<g fill="{colour}" aria-label="{escape(text,quote=True)}">']
    for char in text:
        name=cmap[ord(char)];pen=SVGPathPen(glyphs);glyphs[name].draw(pen)
        if pen.getCommands():result.append(f'<path d="{pen.getCommands()}" transform="matrix({scale:.6f} 0 0 {-scale:.6f} {x:.3f} {baseline})"/>')
        x+=font['hmtx'][name][0]*scale
    return ''.join(result)+'</g>'

def svg(width,height,body):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" viewBox="0 0 {width} {height}">'+body+'</svg>\n'


import math
STATIONS=[(110,'МАЛІНАЎКА','МАЛИНОВКА'),(111,'ПЯТРОЎШЧЫНА','ПЕТРОВЩИНА'),(112,'МІХАЛОВА','МИХАЛОВО'),(113,'ГРУШАЎКА','ГРУШЕВКА'),(114,'ІНСТЫТУТ КУЛЬТУРЫ','ИНСТИТУТ КУЛЬТУРЫ'),(115,'ПЛОШЧА ЛЕНІНА','ПЛОЩАДЬ ЛЕНИНА'),(116,'КАСТРЫЧНІЦКАЯ','ОКТЯБРЬСКАЯ'),(117,'ПЛОШЧА ПЕРАМОГІ','ПЛОЩАДЬ ПОБЕДЫ'),(118,'ПЛОШЧА ЯКУБА КОЛАСА','ПЛОЩАДЬ ЯКУБА КОЛАСА'),(119,'АКАДЭМІЯ НАВУК','АКАДЕМИЯ НАУК'),(120,'ПАРК ЧАЛЮСКІНЦАЎ','ПАРК ЧЕЛЮСКИНЦЕВ'),(121,'МАСКОЎСКАЯ','МОСКОВСКАЯ'),(122,'УСХОД','ВОСТОК'),(123,'БАРЫСАЎСКІ ТРАКТ','БОРИСОВСКИЙ ТРАКТ'),(124,'УРУЧЧА','УРУЧЬЕ')]
def route(path,fascia=False):
    stations=list(reversed(STATIONS)) if path==1 else STATIONS
    if fascia:stations=[s for s in stations if (s[0]>=110 if path==1 else s[0]<=110)]
    count=len(stations)
    start=390 if fascia else 50
    pitch=155 if not(fascia and path==2) else 360
    shift=280 if not fascia else 195
    y0,y1=(70,500) if not fascia else (32,325)
    width=start+count*pitch+shift+60
    height=650 if not fascia else 430
    body=''
    if fascia:
        body+=f'<rect width="{width}" height="{height}" fill="#f8f6df"/>'
        body+=label('пуць / путь',150,66,34,270,'#34305f')
        body+='<circle cx="150" cy="168" r="58" fill="#51467d"/>'+label(str(path),150,201,87,100,'#ffffff')
        body+=label('да станцый',225,284,28,270,'#38334b')+label('к станциям',225,320,28,270,'#38334b')
        body+='<path d="M200 205H284V185L321 221L284 257V237H200Z" fill="#f0c854" transform="translate(400 0) scale(-1 1)"/>'
    theta=-math.degrees(math.atan2(y1-y0,shift))
    for i,(code,be,ru) in enumerate(stations):
        x=start+i*pitch
        current=code==110
        future=(code>110 if path==1 else code<110)
        fill='#f1c44d' if current else ('#51467d' if (future or fascia) else '#a7a4ac')
        ink='#2b2940' if current else '#fffef5'
        points=f'{x},{y1} {x+shift},{y0} {x+shift+pitch},{y0} {x+pitch},{y1}'
        body+=f'<defs><clipPath id="c{i}"><polygon points="{points}"/></clipPath></defs><polygon points="{points}" fill="{fill}" stroke="#faf8e9" stroke-width="5"/>'
        margin=52 if not fascia else 42
        yy=y1-35 if not fascia else y1-28
        maxlen=450 if not fascia else 302
        font_size=30 if not fascia else 23
        if fascia and path==2:font_size=41
        body+=f'<g clip-path="url(#c{i})"><g transform="translate({x+margin} {yy}) rotate({theta})">'
        body+=label(be,maxlen/2,0,font_size,maxlen,ink)+label(ru,maxlen/2,34 if not fascia else 27,font_size,maxlen,ink)+'</g></g>'
        cx=x+pitch*.50
        if i<count-1:body+=f'<path d="M{cx} {y1+12}H{cx+pitch}" stroke="#51467d" stroke-width="10"/>'
        body+=f'<circle cx="{cx}" cy="{y1+12}" r="19" fill="#51467d" stroke="#f9f8ee" stroke-width="2"/>'+label(str(code),cx,y1+19,17,34,'#ffffff')
        if not fascia and code in [115,116]:
            number=3 if code==115 else 2;colour='#218b88' if number==3 else '#cb2b53'
            body+=f'<path d="M{cx} {y1+32}V{y1+58}" stroke="{colour}" stroke-width="7"/><circle cx="{cx}" cy="{y1+84}" r="22" fill="{colour}"/>'
            body+=label(str(number),cx,y1+93,28,35,'#ffffff')
            be2,ru2=('ВАКЗАЛЬНАЯ','ВОКЗАЛЬНАЯ') if number==3 else ('КУПАЛАЎСКАЯ','КУПАЛОВСКАЯ')
            dx=-85 if number==3 else 85
            body+=label(be2,cx+dx,y1+121,15,155,colour)+label(ru2,cx+dx,y1+141,15,155,colour)
    return svg(width,height,body)
import random
(ROOT/'wall_arrival.svg').write_text(route(2))
(ROOT/'wall_departure.svg').write_text(route(1))
(ROOT/'departure_clear.svg').write_text(route(1,True))
body='<rect width="1700" height="430" fill="#faf8e9"/><path d="M0 0H330L0 330Z" fill="#efd15c"/><circle cx="145" cy="200" r="68" fill="#353862"/>'
body+=label('пуць / путь',145,80,40,265,'#35314f')+label('2',145,239,112,120,'#ffffff')
body+=label('пасадкі няма',660,186,75,900,'#272636')+label('нет посадки',660,282,75,900,'#272636')
body+='<polygon points="1130,410 1390,20 1690,20 1430,410" fill="#efc94e"/>'
body+='<g transform="translate(1190 360) rotate(-56)">'+label('МАЛІНАЎКА',150,0,45,300,'#313048')+label('МАЛИНОВКА',150,51,45,300,'#313048')+'</g>'
(ROOT/'no_boarding_clear.svg').write_text(svg(1700,430,body))
body='<rect width="900" height="350" fill="#e6e8df"/><rect x="12" y="12" width="876" height="326" fill="#453979"/>'
body+=label('Ліфт',270,151,108,390,'#fffdf3')+label('Lift',270,265,80,390,'#fffdf3')
body+='<g fill="none" stroke="#fffdf1" stroke-width="12"><rect x="500" y="95" width="90" height="160"/><circle cx="545" cy="130" r="11"/><path d="M545 148V225M516 116V72M504 84L516 72L528 84"/><circle cx="664" cy="220" r="42"/><circle cx="655" cy="119" r="15"/><path d="M659 143L664 194H707L731 245M664 169H702"/></g><rect x="756" y="55" width="115" height="238" fill="#29836b"/><path d="M778 153L813 115L848 153M778 203L813 165L848 203" fill="none" stroke="#fff1b1" stroke-width="17"/>'
(ROOT/'lift_clear.svg').write_text(svg(900,350,body))

for variant in range(3):
    rng=random.Random(8707+variant)
    body=''
    for i in range(5):
        x=110+i*305+rng.uniform(-25,25);bottom=835;top=rng.uniform(80,240)
        bend=rng.uniform(-80,80)
        body+=f'<path d="M{x} {bottom} Q{x+bend} 480 {x+bend*.55} {top}" stroke="#375d35" stroke-width="4" fill="none"/>'
        for branch in range(5):
            yy=top+80+branch*(bottom-top-120)/5
            side=-1 if (branch+i+variant)%2 else 1
            xx=x+bend*.45;tipx=xx+side*rng.uniform(65,118);tipy=yy-rng.uniform(30,75)
            body+=f'<path d="M{xx} {yy+24} Q{xx+side*25} {yy-2} {tipx} {tipy}" stroke="#375d35" stroke-width="3" fill="none"/>'
            # Lanceolate leaves, pale veins, and small maroon raspberry drupe clusters.
            if branch%2:
                body+=f'<path d="M{xx+side*15} {yy+8} Q{tipx-side*12} {tipy-49} {tipx} {tipy} Q{tipx-side*8} {tipy+31} {xx+side*15} {yy+8}Z" fill="#285234"/>'
                body+=f'<path d="M{xx+side*19} {yy+7}L{tipx-side*5} {tipy+1}" stroke="#bac49d" stroke-width="1.7"/>'
            else:
                for row in range(5):
                    for col in range(5-row//2):
                        cx=tipx+(col-(4-row//2)*.5)*9;cy=tipy+row*8
                        body+=f'<circle cx="{cx}" cy="{cy}" r="3.6" fill="#533133"/>'
                for sign in [-1,1]:
                    body+=f'<path d="M{xx+side*20} {yy+9} Q{xx+sign*64} {yy-24} {xx+sign*52} {yy-39} Q{xx+sign*20} {yy-44} {xx+side*20} {yy+9}Z" fill="#315d39"/>'
    (ROOT/f'berry_{variant}.svg').write_text(svg(1600,850,body))
(ROOT/'navigation_source.json').write_text(json.dumps({'current_station':{'code':110,'be':'МАЛІНАЎКА','ru':'МАЛИНОВКА'},'tracks':{'+X':{'internal_track':1,'passenger_path':2,'boarding':False,'axis':'-Z','wall_file':'wall_arrival.svg','overhead_file':'no_boarding_clear.svg','other_stations':'grey'},'-X':{'internal_track':2,'passenger_path':1,'boarding':True,'axis':'+Z','destination':'Уручье','wall_file':'wall_departure.svg','overhead_file':'departure_clear.svg','other_stations':'blue/purple'}},'stations':[{'code':c,'be':b,'ru':r} for c,b,r in STATIONS],'references':['8684.jpg','8686.jpg','8668.jpg','8662.jpg'],'lift':'One entrance by arrival head/no-boarding path 2; no lift at opposite end.'},ensure_ascii=False,indent=2)+'\n')
