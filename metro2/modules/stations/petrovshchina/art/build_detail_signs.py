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
NORTH=[('вуліца Сямашкі','улица Семашко'),('вуліца Голубева','улица Голубева'),('праспект газеты «Праўда»','проспект газеты «Правда»'),('мікрараён Паўднёвы Захад','микрорайон Юго-Запад')]
SOUTH=[('вуліца Чыгуначная','улица Железнодорожная'),('вуліца Пятроўшчына','улица Петровщина'),('ААБ «Беларусбанк»','АСБ «Беларусбанк»')]

def exit_sign(destinations,arrow=None):
    body='<rect width="3000" height="350" fill="#e6e8df"/><rect x="12" y="12" width="2976" height="326" fill="#fffdf1"/><rect x="24" y="20" width="2952" height="71" fill="#504390"/><rect x="990" y="20" width="1020" height="71" fill="#29836b"/>'
    body+=label('ВЫХАД   ВЫХОД',1500,74,59,870,'#fffef2')
    body+='<rect x="24" y="95" width="2952" height="89" fill="#504390"/>'
    body+=label('праспект Дзяржынскага',755,159,61,1430,'#fffdf1')+label('проспект Дзержинского',2245,159,61,1430,'#fffdf1')
    w=2800/len(destinations)
    for i,(be,ru) in enumerate(destinations):
        x=100+w*(i+.5)
        body+=label(be,x,245,44,w-40,'#27253c')+label(ru,x,300,44,w-40,'#27253c')
    for cx in [100,2900]:
        if arrow:
            sign=1 if arrow=='right' else -1
            body+=f'<path d="M{cx-sign*30} 44H{cx+sign*16}L{cx+sign*2} 31M{cx+sign*16} 44L{cx+sign*2} 58" fill="none" stroke="#fff0ad" stroke-width="12"/>'
        else:body+=f'<path d="M{cx-21} 63L{cx} 38L{cx+21} 63M{cx-13} 57V76H{cx+13}V57" fill="none" stroke="#fff6bb" stroke-width="7"/>'
    for cx in [2880,2940]:
        body+=f'<g stroke="#363548" stroke-width="5" fill="none"><rect x="{cx-18}" y="220" width="36" height="50" rx="6"/><path d="M{cx-14} 240H{cx+14}M{cx-12} 272V280M{cx+12} 272V280"/><circle cx="{cx-10}" cy="260" r="3"/><circle cx="{cx+10}" cy="260" r="3"/></g>'
    return svg(3000,350,body)

(ROOT/'tail_exit.svg').write_text(exit_sign(SOUTH))
for end,dests in [('north',NORTH),('south',SOUTH)]:
    for arrow in ['left','right']:(ROOT/f'street_{end}_{arrow}.svg').write_text(exit_sign(dests,arrow))

def route(path,fascia=False):
    stations=list(reversed(STATIONS)) if path==1 else STATIONS
    if fascia:stations=[s for s in stations if (s[0]>=111 if path==1 else s[0]<=111)]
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
        current=code==111
        future=(code>111 if path==1 else code<111)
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
for path,name in [(1,'uruchye'),(2,'malinovka')]:
    (ROOT/f'wall_{name}.svg').write_text(route(path))
    (ROOT/f'fascia_{name}.svg').write_text(route(path,True))
(ROOT/'detail_wayfinding.json').write_text(json.dumps({'authority':'Owner photos 9016/9017/9024; original archive station lettering','current_station_code':111,'physical_tracks':{'+X':{'passenger_path':2,'destination':'Малиновка','axis':'-Z'},'-X':{'passenger_path':1,'destination':'Уручье','axis':'+Z'}},'stations':[{'code':c,'be':b,'ru':r} for c,b,r in STATIONS],'north_exit':NORTH,'south_exit':SOUTH,'layout':'Route fascia above each station name; street fascia between them. Each side uses its own path/destination. Current yellow, future purple, passed grey; fascia lists forward stations only.'},ensure_ascii=False,indent=2)+'\n')
