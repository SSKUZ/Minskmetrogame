from pathlib import Path
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
p=Path(__file__).parent
font=TTFont(p/'station_letters.ttf');gs=font.getGlyphSet();cm=font.getBestCmap();em=font['head'].unitsPerEm
navy='#30266a';cream='#f2efdd';ink='#34342e';green='#25776d';red='#bd3152'
def text(s,x,y,size,color=ink,center=False):
    widths=[font['hmtx'][cm[ord(c)]][0]*size/em for c in s]
    if center:x-=sum(widths)/2
    for c,w in zip(s,widths):
        pen=SVGPathPen(gs);gs[cm[ord(c)]].draw(pen)
        if pen.getCommands():svg.append(f'<path d="{pen.getCommands()}" transform="translate({x:.3f} {y:.3f}) scale({size/em:.7f} {-size/em:.7f})" fill="{color}"/>')
        x+=w
def rect(x,y,w,h,c):svg.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{c}"/>')
def start():
    global svg
    svg=['<svg xmlns="http://www.w3.org/2000/svg" width="2400" height="380" viewBox="0 0 2400 380">'];rect(0,0,2400,380,'#aaa99d');rect(10,10,2380,360,navy);rect(20,66,2360,294,cream)
def save(name):(p/name).write_text(''.join(svg)+'</svg>')
def home(x):
    svg.append(f'<path d="M{x-13} 43V25L{x} 14L{x+13} 25V43H{x+3}V30H{x-3}V43Z" fill="#e2c26b" stroke="{cream}" stroke-width="3"/>')
start();text('ВЫХАД    ВЫХОД',1200,49,43,cream,True);home(880);home(1520)
rect(30,77,2265,58,navy);text('плошча Незалежнасці',615,119,38,cream,True);text('площадь Независимости',1710,119,38,cream,True)
columns=[(76,228,['праспект Незалежнасці','проспект Независимости']), (660,181,['Дом Урада','Дом Правительства','','Белдзяржуніверсітэт','Белгосуниверситет']), (1190,181,['Касцёл Святых Сымона і Алены','Костёл Святых Симеона и Елены','','Мінгарвыканкам','Мингорисполком']), (1960,181,['Галоўпаштамт','Главпочтамт','','ГЦ «Сталіца»','ТЦ «Столица»'])]
for x,y,lines in columns:
    for i,line in enumerate(lines):text(line,x,y+i*32,26)
svg.append('<rect x="2307" y="260" width="56" height="64" rx="8" fill="none" stroke="#34342e" stroke-width="4"/><rect x="2316" y="273" width="38" height="25" rx="3" fill="none" stroke="#34342e" stroke-width="4"/><path d="M2316 308H2354M2321 303V318M2349 303V318" stroke="#34342e" stroke-width="5"/>')
save('exit_south_owner.svg')
def platform(north):
    start();text('ВЫХАД    ВЫХОД',1220 if north else 1110,49,38,cream,True)
    left=600 if north else 35;right=2365 if north else 1850;mid=(left+right)/2
    first=['Прывакзальная плошча','Привокзальная площадь'] if north else ['плошча Незалежнасці','площадь Независимости']
    second=['плошча Незалежнасці','площадь Независимости'] if north else ['Прывакзальная плошча','Привокзальная площадь']
    for x0,x1,lines in [(left,mid-6,first),(mid+6,right,second)]:
        rect(x0,78,x1-x0,89,navy)
        for i,s in enumerate(lines):text(s,(x0+x1)/2,114+i*35,29,cream,True)
    rect(mid-2,80,3,259,navy)
    blocks=[['вуліца Бабруйская','улица Бобруйская'],['Чыгуначны вакзал','Железнодорожный','вокзал'],['праспект Незалежнасці','проспект Независимости','','Дом Урада','Дом Правительства'],['ГЦ «Сталіца»','ТЦ «Столица»']]
    if not north:blocks=blocks[2:]+blocks[:2]
    w=(right-left)/4
    for j,lines in enumerate(blocks):
        for i,s in enumerate(lines):text(s,left+18+j*w,205+i*29,23)
    if north:
        # Diagonal route bands, red line 2 badge and yellow current station.
        svg.append('<path d="M20 360V70H220L20 360Z" fill="#f0c855"/><path d="M20 360L220 70H364L164 360Z" fill="#f0efdc"/><path d="M164 360L364 70H460L260 360Z" fill="#30266a"/><path d="M260 360L460 70H583L383 360Z" fill="#e8be43"/>')
        svg.append(f'<circle cx="86" cy="166" r="44" fill="{red}"/>');text('2',86,186,60,cream,True)
        # Rotate text with the route stripes, all glyphs embedded.
        for s,x,y,size,color in [('214  ←  110',274,245,27,cream),('115  ПЛОШЧА ЛЕНІНА',408,234,25,ink),('ПЛОЩАДЬ ЛЕНИНА',437,255,22,ink)]:
            svg.append(f'<g transform="rotate(-55 {x} {y})">');text(s,x,y,size,color,True);svg.append('</g>')
    else:
        rect(1880,20,500,340,green)
        svg.append('<path d="M1928 58L1952 82L1928 106H1946L1970 82L1946 58Z M1964 58L1988 82L1964 106H1982L2006 82L1982 58Z" fill="#e9cf74"/>')
        svg.append(f'<circle cx="2145" cy="82" r="32" fill="none" stroke="{cream}" stroke-width="4"/>');text('3',2145,101,47,cream,True)
        rect(1904,139,450,125,cream);text('314',1922,173,27,green)
        text('ВАКЗАЛЬНАЯ',2160,189,33,ink,True);text('ВОКЗАЛЬНАЯ',2160,236,33,ink,True)
        text('пераход на Зеленалужскую лінію',2130,299,20,cream,True);text('переход на Зеленолужскую линию',2130,330,20,cream,True)
    save('platform_north_owner.svg' if north else 'platform_south_owner.svg')
platform(True);platform(False)
