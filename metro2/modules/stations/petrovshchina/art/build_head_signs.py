"""Outlined bilingual wayfinding from owner photo 9007; offline asset source.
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

body='<rect width="3000" height="350" fill="#e6e8df"/><rect x="12" y="12" width="2976" height="326" fill="#fffdf1"/>'
body+='<rect x="24" y="20" width="2952" height="71" fill="#504390"/><rect x="990" y="20" width="1020" height="71" fill="#29836b"/>'
body+=label('ВЫХАД   ВЫХОД',1500,74,59,870,'#fffef2')
for cx in [1040,1960]:
    body+=f'<path d="M{cx-21} 63L{cx} 38L{cx+21} 63M{cx-13} 57V76H{cx+13}V57" fill="none" stroke="#fff6bb" stroke-width="7"/>'
body+='<rect x="24" y="95" width="2952" height="89" fill="#504390"/>'
body+=label('праспект Дзяржынскага',755,159,61,1430,'#fffdf1')
body+=label('проспект Дзержинского',2245,159,61,1430,'#fffdf1')
columns=[(315,540,'вуліца Сямашкі','улица Семашко'),(855,520,'вуліца Голубева','улица Голубева'),(1600,910,'праспект газеты «Праўда»','проспект газеты «Правда»'),(2505,870,'мікрараён Паўднёвы Захад','микрорайон Юго-Запад')]
for centre,width,be,ru in columns:
    body+=label(be,centre,248,45,width,'#25272a')+label(ru,centre,306,45,width,'#25272a')
(ROOT/'head_exit.svg').write_text(svg(3000,350,body))
body='<rect width="900" height="350" fill="#e7e8e2"/><rect x="12" y="12" width="876" height="326" fill="#44347d"/><rect x="30" y="38" width="120" height="274" fill="#29836b"/>'
body+='<path d="M52 158L90 116L128 158M52 205L90 163L128 205" stroke="#fff2b0" stroke-width="18" fill="none"/>'
body+=label('Ліфт',340,158,105,300,'#fffdf1')+label('Lifts',340,259,71,300,'#fffdf1')
# Lift cabin with up/down arrows and wheelchair pictogram, kept as portable vector shapes.
body+='<g stroke="#fffdf1" stroke-width="11" fill="none"><rect x="536" y="105" width="106" height="151"/><path d="M560 80V43M545 58L560 43L575 58M618 43V80M603 65L618 80L633 65M572 147V219M605 147V219"/><circle cx="573" cy="132" r="10"/><circle cx="605" cy="132" r="10"/><circle cx="735" cy="221" r="43"/><path d="M731 144L735 197H777L801 247M734 170H779"/><circle cx="726" cy="119" r="15"/></g>'
(ROOT/'head_lift.svg').write_text(svg(900,350,body))
source={'authority':'Owner photograph 9007.jpg and close-ups 9000/9001/9006','font':'DejaVu Sans Bold, outlined glyph contours','exit':{'be_title':'праспект Дзяржынскага','ru_title':'проспект Дзержинского','destinations':[{'be':be,'ru':ru} for _,_,be,ru in columns]},'lift':{'primary':'Ліфт','secondary':'Lifts','icons':['forward chevrons','elevator','wheelchair']},'scope':'Negative-Z Malinovka-bound head only; photo-scaled sign dimensions.'}
(ROOT/'head_wayfinding.json').write_text(json.dumps(source,ensure_ascii=False,indent=2)+'\n')
