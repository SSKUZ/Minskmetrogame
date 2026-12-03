"""Offline artwork authoring only. No Godot execution, export or scene preview.
Input: wayfinding_source.json. Text becomes native SVG glyph paths, not SVG text.
"""
from pathlib import Path
from html import escape
import json, os, math
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

ROOT=Path(__file__).parent
FONT=Path(os.environ.get('MIHALOVO_SIGN_FONT','/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'))
BOLD=FONT.with_name('DejaVuSans-Bold.ttf')
fonts={False:TTFont(FONT),True:TTFont(BOLD if BOLD.exists() else FONT)}
BLUE='#242961'; GREY='#89838c'; YELLOW='#e4bd43'; WHITE='#f7f6ec'; GREEN='#147c72'; RED='#c51d4a'

def text(label,x,y,size,fill=WHITE,angle=0,anchor='start',bold=True,max_width=None,condense=False):
    font=fonts[bold]; gs=font.getGlyphSet(); cmap=font.getBestCmap(); upm=font['head'].unitsPerEm
    advance=sum(font['hmtx'][cmap[ord(c)]][0] for c in label)
    scale=size/upm
    x_scale=scale
    if max_width and advance*x_scale>max_width:x_scale=max_width/advance
    y_scale=scale if condense else x_scale
    width=advance*x_scale
    cursor=0 if anchor=='start' else -width/2 if anchor=='middle' else -width
    pen=SVGPathPen(gs,ntos=lambda n:format(n,'.2f').rstrip('0').rstrip('.') if n else '0')
    for c in label:
        name=cmap[ord(c)];gs[name].draw(TransformPen(pen,(x_scale,0,0,-y_scale,cursor,0)))
        cursor+=font['hmtx'][name][0]*x_scale
    return f'<g transform="translate({x:.2f} {y:.2f}) rotate({angle})"><path fill="{fill}" d="{pen.getCommands()}"/></g>'

def svg(w,h,parts,title):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="0 0 {w} {h}"><title>{escape(title)}</title>'+''.join(parts)+'</svg>\n'

def arrow(x,y,right,scale=1):
    # Two nested chevrons, white outer edge and yellow inner arrow; no font glyph dependency.
    sign=1 if right else -1
    return f'<g transform="translate({x} {y}) scale({sign*scale} {scale})"><path d="M-32 -28L0 0L-32 28H-12L20 0L-12 -28Z" fill="{WHITE}"/><path d="M-12 -23L14 0L-12 23H8L34 0L8 -23Z" fill="{YELLOW}"/></g>'

def badge(x,y,number,color,r=24):
    return f'<circle cx="{x}" cy="{y}" r="{r}" fill="{color}" stroke="{WHITE}" stroke-width="3"/>'+text(str(number),x,y+r*.36,r*1.15,anchor='middle')

def route(stations,destination=None,platform=False,reverse=False,left_track=None,right_track=None):
    ordered=list(reversed(stations)) if reverse else list(stations)
    pitch=178
    if platform:
        base=260;skew=185;top=30;bottom=340;h=458;w=base+len(ordered)*pitch+skew+245
    else:
        base=50;skew=345;top=30;bottom=470;h=650;w=base+len(ordered)*pitch+skew+30
    parts=[]
    if platform:
        parts += [f'<rect x="4" y="4" width="{w-8}" height="{h-8}" rx="10" fill="#aab0ad"/>',f'<rect x="15" y="15" width="{w-30}" height="{h-30}" fill="{WHITE}"/>']
    else:
        parts += [f'<path d="M{base-28} {bottom+38}L{base+skew-18} 12H{w-8}L{w-skew-8} {bottom+38}Z" fill="{WHITE}" stroke="#a9afae" stroke-width="10"/>']
    # Baselines follow the actual section edge, which differs between wall and terminal diagrams.
    rise=bottom-top
    diagonal=math.hypot(skew,rise)
    angle=-math.degrees(math.atan2(rise,skew))
    ux,uy=skew/diagonal,-rise/diagonal
    nx,ny=-uy,ux
    lead=38 if platform else 44
    available=diagonal-(100 if platform else 110)
    font=fonts[True];cmap=font.getBestCmap();units=font['head'].unitsPerEm
    longest=max(sum(font['hmtx'][cmap[ord(c)]][0] for c in st[lang].upper()) for st in ordered for lang in ['by','ru'])
    size=min(26 if platform else 32,available*units/longest)
    centers={}
    for i,station in enumerate(ordered):
        x=base+i*pitch
        current=station['id']=='mihalovo'
        future=platform or (station['index']>12 if destination=='malinovka' else station['index']<12)
        color=YELLOW if current else BLUE if future else GREY
        parts.append(f'<path d="M{x} {bottom}L{x+skew} {top}H{x+skew+pitch-2}L{x+pitch-2} {bottom}Z" fill="{color}" stroke="{WHITE}" stroke-width="3"/>')
        label_color='#202337' if current else WHITE
        # An inset parallelogram is a final containment boundary for each station's TWO labels.
        margin=12
        bx=x+skew*10/rise+margin
        tx=x+skew*(1-10/rise)+margin
        inner=pitch-2-2*margin
        clip_id=f'station-label-{i}'
        parts.append(f'<defs><clipPath id="{clip_id}" clipPathUnits="userSpaceOnUse"><path d="M{bx:.2f} {bottom-10}L{tx:.2f} {top+10}H{tx+inner:.2f}L{bx+inner:.2f} {bottom-10}Z"/></clipPath></defs>')
        parts.append(f'<g clip-path="url(#{clip_id})">')
        rows=[('by',-14,34),('ru',21,32)] if platform else [('by',-14,size),('ru',21,max(12,size-2))]
        for lang,offset,letter_size in rows:
            px=x+(pitch-2)*0.5+ux*lead+nx*offset
            py=bottom+uy*lead+ny*offset
            parts.append(text(station[lang].upper(),px,py,letter_size,label_color,angle,max_width=available,condense=platform))
        parts.append('</g>')
        centers[station['id']]=x+pitch*.47
    # Route line and all fifteen actual station codes, including current 112.
    line_y=bottom+8
    parts.append(f'<path d="M{base+15} {line_y}H{base+(len(ordered)-1)*pitch+pitch*.47}" fill="none" stroke="{BLUE}" stroke-width="8"/>')
    for station in ordered:
        x=centers[station['id']]
        parts.append(f'<circle cx="{x}" cy="{line_y}" r="22" fill="{BLUE}" stroke="{WHITE}" stroke-width="2"/>')
        parts.append(text(str(station['code']),x,line_y+7,17,anchor='middle'))
    # Transfer branches retain colours and line numbers, independently of grey/blue direction bands.
    transfers=[('ploshchad_lenina',3,GREEN,'ВАКЗАЛЬНАЯ','ВОКЗАЛЬНАЯ','314'),('oktyabrskaya',2,RED,'КУПАЛАЎСКАЯ','КУПАЛОВСКАЯ','216')]
    for ident,number,color,by,ru,code in transfers:
        x=centers[ident];y=410 if platform else 586
        parts.append(f'<path d="M{x} {line_y+20}V{y-23}" fill="none" stroke="{color}" stroke-width="6"/>')
        parts.append(badge(x,y,number,color,21 if platform else 25))
        if not platform:
            other=centers['oktyabrskaya' if number==3 else 'ploshchad_lenina']
            on_left=x<other
            label_x=x-38 if on_left else x+38
            anchor='end' if on_left else 'start'
            parts.append(text(by,label_x,y-3,23,color,anchor=anchor))
            parts.append(text(ru,label_x,y+25,22,color,anchor=anchor))
            parts.append(text(code,x,y-39,18,color,anchor='middle'))
    if platform:
        for x,track,right in [(118,left_track,False),(w-118,right_track,True)]:
            parts.append(text('ПУЦЬ / ПУТЬ',x,66,24,BLUE,anchor='middle',max_width=210))
            parts.append(badge(x,184,track['number'],BLUE,48))
            parts.append(arrow(x,270,right,1.15))
            parts.append(text(track['destination_ru'].upper(),x,348,25,BLUE,anchor='middle',max_width=210))
    return svg(w,h,parts,'Міхалова — схема платформы' if platform else 'Міхалова — направление '+destination)

def exit_board(right):
    parts=['<rect x="3" y="3" width="1494" height="474" rx="12" fill="#aeb6b4"/>','<rect x="20" y="20" width="1460" height="440" fill="#f3f3e9"/>',f'<path d="M20 20H1480V252H20Z" fill="{BLUE}"/>',f'<rect x="38" y="36" width="170" height="75" fill="{GREEN}"/>',f'<rect x="1292" y="36" width="170" height="75" fill="{GREEN}"/>']
    parts += [arrow(120,74,right,1.05),arrow(1375,74,right,1.05)]
    # Stair pictogram is constructed from lines; the text stays readable on both physical faces.
    parts += [f'<path d="M235 103V88H251V71H267V54H283" fill="none" stroke="{WHITE}" stroke-width="6"/>']
    for label,x,y,size,color in [('ВЫХАД   ВЫХОД',760,94,54,WHITE),('праспект Дзяржынскага',750,173,48,WHITE),('проспект Дзержинского',750,231,48,WHITE),('вуліца Гурскага',385,326,44,BLUE),('улица Гурского',385,389,44,BLUE),('вуліца Уманская',1105,326,44,BLUE),('улица Уманская',1105,389,44,BLUE)]:
        parts.append(text(label,x,y,size,color,anchor='middle',max_width=1050 if y<252 else 660))
    return svg(1500,480,parts,'Выход — Гурского, Уманская — '+('вправо' if right else 'влево'))

if __name__=='__main__':
    source=json.loads((ROOT/'wayfinding_source.json').read_text())
    stations=source['stations'];tracks=source['tracks'];outputs={
      'wall_to_malinovka.svg':route(stations,'malinovka',reverse=True),
      'wall_to_uruchye.svg':route(stations,'uruchye'),
      'platform_north.svg':route(stations,platform=True,left_track=tracks['1'],right_track=tracks['2']),
      'platform_south.svg':route(stations,platform=True,reverse=True,left_track=tracks['2'],right_track=tracks['1']),
      'exit_left.svg':exit_board(False),'exit_right.svg':exit_board(True)}
    for name,data in outputs.items():(ROOT/name).write_text(data)
    print('Prepared six vector sign assets; glyphs stored as paths; no game execution.')
