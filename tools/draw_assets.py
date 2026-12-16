"""Rebuild the self-hosted illustrations. No source images or network required.

Optional tool only. Pillow renders a geometric coast and a symbolic species
atlas from simple primitives. The packaged web and Flutter files are ready to use.
"""
import math
import random
import re
from io import BytesIO
from pathlib import Path

from PIL import Image, ImageColor, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
SCALE = 2


def export(name, image, *, lossless=False):
    data = BytesIO()
    image.save(data, 'WEBP', quality=93, method=5, lossless=lossless)
    for folder in (ROOT / "web", ROOT / "flutter-app/assets"):
        (folder / f"{name}.webp").write_bytes(data.getvalue())


def point(x, y):
    return round(SCALE*x), round(SCALE*y)


def line(d, coords, color, width):
    d.line([point(x, y) for x, y in coords], color, width=max(1, round(width*SCALE)), joint="curve")


def poly(d, coords, color):
    d.polygon([point(x, y) for x, y in coords], color)


def oval(d, x, y, rx, ry, color):
    d.ellipse((*point(x-rx, y-ry), *point(x+rx, y+ry)), color)


def box(d, x, y, w, h, color, corner=0):
    d.rounded_rectangle((*point(x, y), *point(x+w, y+h)), round(corner*SCALE), color)


def star(d, x, y, r, color):
    poly(d, [(x+r*math.sin(i*math.pi/4)*(1 if i % 2 == 0 else .28),
              y+r*math.cos(i*math.pi/4)*(1.35 if i % 2 == 0 else .32))
             for i in range(8)], color)


def blend(a, b, t):
    return tuple(round(x*(1-t)+y*t) for x, y in zip(ImageColor.getrgb(a), ImageColor.getrgb(b)))


def coast(night=False):
    rng = random.Random(528 if night else 29)
    w, h = 1650, 648
    image = Image.new("RGB", point(w, h))
    d = ImageDraw.Draw(image)
    sky, horizon, sea, deep = (
        ("#15265a", "#ab9fdd", "#7388c8", "#142e64") if night else
        ("#75cdeb", "#fff6cb", "#91dccb", "#3095aa"))
    for y in range(h):
        color = blend(sky, horizon, y/382) if y < 382 else blend(sea, deep, (y-382)/(h-382))
        box(d, 0, y, w, 1, color)
    glow=Image.new("RGBA",image.size)
    glow_d=ImageDraw.Draw(glow)
    for r in range(185, 66, -1):
        oval(glow_d, 1084, 161, r, r, (255,232,145,round(142*(1-r/186)**1.5)))
    if night:
        poly(glow_d, [(1285,194),(742,254),(742,384),(1285,209)], (255,221,134,80))
        poly(glow_d, [(1285,200),(748,296),(748,346)], (255,228,150,127))
    image.paste(glow,mask=glow)
    oval(d, 1084, 161, 69, 69, "#fff1bc" if night else "#fff9cf")
    if night:
        oval(d, 1106, 137, 60, 60, "#645d9d")
        for _ in range(250):
            x, y = rng.randint(0, w), rng.randint(0, 330)
            if (x-1084)**2+(y-161)**2 > 84**2:
                star(d, x, y, rng.choices([1.2, 2, 4, 8], [60, 28, 8, 4])[0], rng.choice(["#ffe49d", "#f7f7eb", "#b4e5ff"]))
        for x, y in [(728, 98), (882, 188), (1500, 156)]:
            line(d, [(x, y), (x+91, y-37)], "#b6e5ff", 1.5)
            star(d, x, y, 5, "#fff5bd")
    cloud = "#aaa1d7" if night else "#fff9e3"
    for x, y, k in [(916, 176, .6), (1430, 240, 1), (510, 169, .91), (719, 235, 1.25), (1565, 106, .55)]:
        for dx, dy, rx, ry in [(0, 0, 116, 8), (-50,-9,34,16), (-15,-22,42,27), (38,-10,32,15)]:
            oval(d, x+dx*k, y+dy*k, rx*k, ry*k, cloud)
        oval(d, x+21, y+14, 53*k, 1.4, cloud)
    for y, a, color in [(302, 47, "#827ec0" if night else "#b3dbb6"),
                        (339, 39, "#576ea9" if night else "#7fc3a1"),
                        (363, 28, "#334f91" if night else "#5aab97")]:
        poly(d, [(0, 384)]+[(x, y+a*math.sin(x/95+y)*.66+a*math.sin(x/54)*.45)
             for x in range(0, w+8, 6)]+[(w, 384)], color)
    for i in range(150):
        x, y = rng.randrange(w), rng.randrange(385, h)
        oval(d, x, y, rng.randrange(3, 54), rng.choice([.6, 1, 1.6]), blend(sea, "#efffea", rng.random()*.52))
    for i in range(44):
        y = 385+i*4
        oval(d, 1080+rng.uniform(-36,36), y, rng.uniform(9,64)*(1-i/52), 1.7, "#ffe6a1" if night else "#fffcd5")
    for x,y,r in [(853,250,10),(915,263,6),(884,230,8),(1168,117,7)]:
        line(d,[(x-r,y-r*.4),(x-r*.4,y-r*.27),(x,y+2),(x+r*.35,y-r*.4),(x+r,y-r*.7)],"#fcf3d9" if night else "#387986",2.4)

    # A beacon on a small island, opposite the chart values in the hero.
    green = "#224876" if night else "#46895d"
    leaf = "#397295" if night else "#98c957"
    shadow = "#17345d" if night else "#347858"
    roof = "#a44f68" if night else "#d65240"
    wall = "#ede2cf" if night else "#fffbdd"
    rock = "#314875" if night else "#627479"
    lamp = "#ffd36c" if night else "#ffd95c"
    oval(d, 1343, 456, 259, 12, "#a6bce0" if night else "#d2edd4")
    poly(d,[(1097,450),(1149,427),(1198,415),(1255,395),(1508,391),(1607,452)],rock)
    for x, y, k in [(1416,347,77), (1475,325,99), (1534,361,78), (1210,386,30), (1399,324,61)]:
        box(d, x-4, y, 9, k, rock)
        for dx,dy,sz in [(0,-12,.63),(-22,15,.45),(21,18,.46),(0,29,.34)]:
            oval(d,x+dx,y+dy,sz*k*.72,sz*k,green)
            oval(d,x+dx-9,y+dy-7,sz*k*.51,sz*k*.79,leaf)
    oval(d,1340,413,199,21,shadow)
    oval(d,1340,407,186,18,leaf)
    # House, tiles, shutters, chimney.
    box(d,1328,328,93,72,wall)
    box(d,1396,291,14,45,roof)
    poly(d,[(1318,333),(1344,291),(1399,291),(1435,333)],roof)
    poly(d,[(1394,295),(1431,334),(1394,334)],"#f38654")
    for x in [1343,1372,1402]:
        box(d,x,351,13,21,rock,3)
        box(d,x+2,353,9,15,lamp,2)
    line(d,[(1327,336),(1426,336)],"#ab4954",6)
    poly(d,[(1252,239),(1324,239),(1346,404),(1230,404)],wall)
    poly(d,[(1312,241),(1324,241),(1346,404),(1311,404)],"#c9bccc" if night else "#f3cb99")
    for offset in [0,67]:
        y=263+offset
        poly(d,[(1288-(36+(y-239)/7.5),y),(1288+(36+(y-239)/7.5),y),
                (1288+(40+(y-239)/7.5),y+32),(1288-(40+(y-239)/7.5),y+32)],roof)
    box(d,1274,366,27,39,shadow,7)
    for y in (248,305):
        box(d,1278,y,15,17,rock,6)
        box(d,1281,y+3,8,11,lamp,4)
    box(d,1235,225,106,14,rock,6)
    for x in range(1240,1340,16):
        line(d,[(x,212),(x,228)],rock,3)
    line(d,[(1236,212),(1340,212)],rock,3)
    box(d,1254,178,68,48,rock,5)
    for x in [1259,1280,1301]:
        box(d,x,182,16,36,"#ffec97",2)
    poly(d,[(1243,177),(1288,139),(1333,177)],roof)
    box(d,1242,174,92,7,rock,3)
    line(d,[(1288,144),(1288,100)],rock,4)
    poly(d,[(1289,102),(1322,108),(1289,120)],"#ffc43f")
    star(d,1288,96,9,"#ffde83")
    # Little sailboat and its reflection.
    poly(d,[(824,455),(942,455),(920,480),(849,480)],"#84415a")
    poly(d,[(833,460),(931,460),(925,466),(839,466)],"#ffba61")
    line(d,[(879,331),(879,455)],rock,4)
    poly(d,[(874,343),(874,444),(813,444)],"#fffbec")
    poly(d,[(884,372),(941,445),(884,445)],"#ffc754")
    poly(d,[(880,332),(912,340),(880,348)],roof)
    oval(d,881,484,70,2,wall)
    oval(d,890,493,32,1.5,wall)
    for x,y in [(1117,390),(1049,441),(974,478),(1293,507),(876,546),(1514,470)]:
        star(d,x,y,7,"#fff5c2")
    for x,y,r in [(1561,541,169),(1634,436,155),(672,594,96),(733,638,93)]:
        oval(d,x,y,r,r*.67,green)
        for _ in range(14):
            a=rng.uniform(-math.pi,0)
            cx,cy=x+r*math.cos(a),y+r*.65*math.sin(a)
            oval(d,cx,cy,r*.26,r*.19,leaf)
            oval(d,cx+7,cy+13,r*.25,r*.17,green)
    for x,y,r in [(1548,654,212),(1648,543,204),(1321,689,144),(644,688,162)]:
        oval(d,x,y,r,r*.69,shadow)
        for _ in range(9):
            a=rng.uniform(-math.pi,0)
            cx,cy=x+r*math.cos(a),y+r*.58*math.sin(a)
            for j in range(5):
                oval(d,cx+5*math.cos(j*1.257),cy+5*math.sin(j*1.257),3.7,3.7,"#ffe380" if night else "#fff5dc")
            oval(d,cx,cy,2.8,2.8,"#f9933f")
    return image.resize((w,h), Image.Resampling.LANCZOS)


def symbol(name, index):
    """A stylized glyph, not a biological identification or rarity indicator."""
    size=112
    image=Image.new("RGBA",point(size,size))
    d=ImageDraw.Draw(image)
    ink="#193656"
    light="#fff4d7"
    gold="#ffc24c"
    if index==0:
        oval(d,56,69,40,23,ink)
        oval(d,56,64,37,22,"#f17549")
        oval(d,56,54,40,14,light)
        oval(d,56,54,34,10,gold)
        for x in [43,56,69]:
            line(d,[(x,36),(x-4,29),(x+1,22)],"#57bec7",4)
    elif index in (1,3):
        line(d,[(15,92),(50,42),(70,24),(93,25)],ink,8)
        line(d,[(15,92),(50,42),(70,24),(93,25)],gold if index==3 else "#fc8654",4)
        line(d,[(94,25),(94,63)],ink,2)
        oval(d,94,70,8,10,"#f3674c")
        oval(d,40,70,13,13,ink)
        oval(d,40,70,8,8,gold)
        star(d,40,70,5,light)
    elif index in (2,4):
        oval(d,56,56,35,35,ink)
        oval(d,56,56,32,32,gold if index==2 else "#53bfd2")
        oval(d,56,56,26,26,"#e59030" if index==2 else "#337fa6")
        star(d,56,56,19,light)
    else:
        palette=["#ffb245","#72c3be","#8dd4ed","#f38464","#369eb4","#efb8c2","#76a3d6","#ae92d9"]
        color=palette[(index*5+index//6)%len(palette)]
        if "金" in name or "黄" in name:
            color="#ffce52"
        elif "红" in name or "赤" in name:
            color="#f67a4c"
        elif "银" in name or "白" in name:
            color="#c6e3e7"
        elif "草鱼" in name or "黑" in name:
            color="#244c5c"
        elif "蓝" in name:
            color="#4480de"
        fin=blend(color,ink,.24)
        y=55
        ry=15+index%5*3
        if "鲀" in name: ry=30
        if "鳗" in name or "鳅" in name: ry=12
        tail=24 if index%2 else 18
        poly(d,[(68,y),(100,y-tail),(96,y),(100,y+tail)],ink)
        poly(d,[(73,y),(97,y-tail+5),(92,y),(97,y+tail-5)],fin)
        poly(d,[(31,y-ry+6),(47,y-ry-9),(66,y-ry-6),(73,y-ry+12)],ink)
        poly(d,[(36,y-ry+6),(49,y-ry-6),(64,y-ry-3),(68,y-ry+11)],fin)
        oval(d,45,y,37,ry,ink)
        oval(d,45,y,34,ry-3,color)
        if index%3==0:
            for x in [46,56,66]:
                line(d,[(x-4,y-ry*.52),(x+3,y+ry*.42)],fin,4)
        elif index%3==1:
            for x,dy in [(43,-4),(54,-9),(65,-1),(53,4)]:
                oval(d,x,y+dy,2.5,2.5,light)
        else:
            line(d,[(42,y-2),(62,y-2),(73,y+1)],gold,3)
        poly(d,[(41,y+4),(59,y+9),(49,y+ry-2)],fin)
        oval(d,26,51,7,7,light)
        oval(d,25,51,4.8,4.8,ink)
        oval(d,24,49,1.8,1.8,"#ffffff")
        if name=="草鱼":
            oval(d,46,55,26,10,"#224458")
            oval(d,26,51,6,6,light)
            oval(d,25,51,4,4,ink)
            line(d,[(41,56),(70,54)],"#408377",2.5)
        if index%7==0:star(d,79,25,6,gold)
    return image.resize((size,size),Image.Resampling.LANCZOS)


def main():
    daylight=coast()
    dusk=coast(night=True)
    export("meadow",daylight)
    export("starry",dusk)
    export("planet",dusk.crop((812,0,1460,648)))
    export("rod",symbol("钓竿",1),lossless=True)
    guide=(ROOT/"flutter-app/lib/guide.dart").read_text(encoding="utf-8")
    names=re.findall(r"^  '([^']+)',",guide,re.MULTILINE)
    assert len(names)==144
    atlas=Image.new("RGBA",(112*12,112*12))
    for i,name in enumerate(names):
        atlas.paste(symbol(name,i),((i%12)*112,(i//12)*112))
    export("field-guide",atlas,lossless=True)


if __name__=="__main__":
    main()
