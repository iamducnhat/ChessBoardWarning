#!/usr/bin/env python3
"""Render original, deterministic chess training boards and regression fixtures.

Requires Pillow. All piece outlines are defined below in a 100-unit square.
No image, font, network, screenshot, or external artwork is read.
"""
from __future__ import annotations
import argparse
from pathlib import Path
from PIL import Image, ImageDraw

# Coordinates are in a 100 x 100 cell, with the origin at the top left.
# Each command is a line, quadratic curve, or cubic curve.
def path_points(commands, scale):
    points = []
    x = y = 0.0
    for command in commands:
        op, *v = command
        if op in ("M", "L"):
            x, y = v
            points.append((x * scale, y * scale))
        elif op == "Q":
            ax, ay, bx, by = v
            sx, sy = x, y
            for i in range(1, 17):
                t = i / 16
                points.append((((1-t)**2*sx + 2*(1-t)*t*ax + t*t*bx)*scale,
                               ((1-t)**2*sy + 2*(1-t)*t*ay + t*t*by)*scale))
            x, y = bx, by
        elif op == "C":
            ax, ay, bx, by, cx, cy = v
            sx, sy = x, y
            for i in range(1, 21):
                t = i / 20
                points.append((((1-t)**3*sx + 3*(1-t)**2*t*ax + 3*(1-t)*t*t*bx + t**3*cx)*scale,
                               ((1-t)**3*sy + 3*(1-t)**2*t*ay + 3*(1-t)*t*t*by + t**3*cy)*scale))
            x, y = cx, cy
        else:
            raise ValueError(op)
    return points

# Original shapes and accents. The alternate set changes its proportions and details.
PAWN = [
    ("M",32,82),("L",34,75),("Q",39,72,40,67),("L",43,55),
    ("Q",34,51,34,42),("Q",34,34,42,30),("Q",41,23,50,20),
    ("Q",59,23,58,30),("Q",66,34,66,42),("Q",66,51,57,55),
    ("L",60,67),("Q",61,72,66,75),("L",68,82)]
ROOK = [
    ("M",27,82),("L",29,73),("L",35,69),("L",37,42),("L",29,38),
    ("L",28,22),("L",38,22),("L",39,29),("L",45,29),("L",46,22),
    ("L",55,22),("L",56,29),("L",62,29),("L",63,22),("L",72,22),
    ("L",71,38),("L",63,42),("L",65,69),("L",71,73),("L",73,82)]
KNIGHT = [
    ("M",27,82),("L",29,74),("Q",32,71,37,68),
    ("Q",44,60,45,51),("L",38,54),("L",31,51),("L",23,53),
    ("L",20,47),("L",26,39),("L",35,34),("Q",39,25,45,24),
    ("L",48,15),("L",54,23),("L",61,19),("L",62,27),
    ("Q",77,34,76,50),("Q",74,60,66,70),("L",72,74),("L",74,82)]
BISHOP = [
    ("M",30,82),("L",32,75),("Q",40,71,42,62),("L",44,54),
    ("Q",33,48,35,40),("Q",36,33,44,27),("L",50,18),
    ("L",56,27),("Q",65,33,65,41),("Q",66,49,56,54),
    ("L",58,62),("Q",60,71,68,75),("L",70,82)]
QUEEN = [
    ("M",26,82),("L",29,74),("L",35,69),("L",29,44),("L",22,29),
    ("L",34,38),("L",40,29),("L",46,37),("L",50,21),
    ("L",55,37),("L",62,29),("L",67,38),("L",79,29),
    ("L",71,44),("L",65,69),("L",71,74),("L",74,82)]
KING = [
    ("M",28,82),("L",30,74),("L",37,69),("L",40,58),
    ("Q",31,55,31,47),("Q",31,36,43,34),("L",46,34),
    ("L",46,28),("L",40,28),("L",40,23),("L",46,23),
    ("L",46,17),("L",54,17),("L",54,23),("L",60,23),
    ("L",60,28),("L",54,28),("L",54,34),("L",57,34),
    ("Q",69,36,69,47),("Q",69,55,60,58),("L",63,69),
    ("L",70,74),("L",72,82)]
OUTLINES = dict(p=PAWN, r=ROOK, n=KNIGHT, b=BISHOP, q=QUEEN, k=KING)

def piece_sprite(symbol, theme, size):
    # Supersample each square for clean edges at every board resolution.
    ss = 4
    n = size * ss
    scale = n / 100
    im = Image.new("RGBA", (n, n))
    d = ImageDraw.Draw(im)
    white = symbol.isupper()
    kind = symbol.lower()
    outline = (34,34,34,255) if white else (15,15,15,255)
    body = (248,248,248,255) if white else (42,42,42,255)
    detail = (74,74,74,255) if white else (156,156,156,255)
    width = max(1, round((3.8 if theme == "classic" else 4.2) * scale))
    if kind == "p" and white:
        width = max(1,round(2.0 * scale))
    def transform(points):
        # Walnut has a wider base and slightly shorter, rounded crowns.
        if kind == "p":
            points = [((x-n/2)*.90+n/2, (y-n*.86)*.86+n*.86) for x,y in points]
        if theme == "classic":
            return points
        return [((x-n/2)*1.055+n/2, (y-n*.82)*.94+n*.82) for x,y in points]
    def draw_path(cmd, fill=None, stroke=None, line=width, closed=False):
        pts = transform(path_points(cmd, scale))
        if fill is not None:
            d.polygon(pts, fill=fill)
        if stroke is not None:
            if closed:
                pts = pts + [pts[0]]
            d.line(pts, fill=stroke, width=line, joint="curve")
    def ellipse(box, fill, stroke=None, line=width):
        x0,y0,x1,y1=box
        pts=transform([(x0*scale,y0*scale),(x1*scale,y1*scale)])
        d.ellipse((*pts[0],*pts[1]), fill=fill, outline=stroke, width=line)
    draw_path(OUTLINES[kind], body, outline, closed=True)
    # The foot is shared by the set and provides a stable visual baseline.
    draw_path([("M",28,79),("Q",50,76,72,79),("L",75,86),("L",25,86)],
              body, outline, closed=True)
    draw_path([("M",30,75),("Q",50,72,70,75)], stroke=detail, line=max(1,width//2))
    if kind == "p":
        draw_path([("M",39,49),("Q",50,53,61,49)],stroke=detail,line=max(1,width//2))
    elif kind == "r":
        draw_path([("M",35,37),("L",65,37)],stroke=detail,line=max(1,width//2))
        draw_path([("M",40,47),("L",60,47)],stroke=detail,line=max(1,width//2))
    elif kind == "n":
        ellipse((34,35,40,41),detail)
        draw_path([("M",57,31),("Q",71,40,66,53),("Q",64,61,57,67)],
                  stroke=detail,line=max(1,width//2))
        draw_path([("M",25,47),("L",31,46)],stroke=detail,line=max(1,width//2))
    elif kind == "b":
        draw_path([("M",43,44),("L",56,32)],stroke=detail,line=max(1,width*2//3))
        draw_path([("M",40,55),("Q",50,58,60,55)],stroke=detail,line=max(1,width//2))
    elif kind == "q":
        for x,y in ((22,27),(40,27),(50,19),(62,27),(79,27)):
            ellipse((x-3,y-3,x+3,y+3),body,outline,max(1,width//2))
        draw_path([("M",35,55),("Q",50,58,65,55)],stroke=detail,line=max(1,width//2))
    elif kind == "k":
        draw_path([("M",36,49),("Q",50,53,64,49)],stroke=detail,line=max(1,width//2))
    return im.resize((size,size),Image.Resampling.LANCZOS)

START = "rnbqkbnrpppppppp................................PPPPPPPPRNBQKBNR"
WALNUT = "rnbqkb.rpppp.ppp............p......Pn........P..PPP...PPRNBQKBNR"
MOVE17 = "1n2kb1r/p4ppp/4q3/4p1B1/4P3/8/PPP2PPP/2KR4"
# Tactical placements are indexed a8 through h1.
# FREE_QUEEN is White to move. Nf3-e5 permits ...Bxf2+, while Nf3-h4
# does not leave the queen immediately capturable.
# MATE_ONE is Black to move. Qd8-f6 permits Re1#, while Qd8-h4
# permits no immediate mate. MOVE17 is White to move and includes Rd8#.
FREE_QUEEN = "4k2r/5Rp1/p4p1p/1N6/2p3bb/5N1P/P1P2Q2/4KB1R"
MATE_ONE = "1nbq3r/ppp2pp1/8/1N2kr2/1B4K1/2N5/PP1P1PPP/1R6"

def placement(value):
    if "/" not in value:
        assert len(value) == 64
        return value
    result = ""
    for c in value:
        if c == "/":
            continue
        result += "." * int(c) if c.isdigit() else c
    assert len(result) == 64
    return result

def index(square):
    return (8 - int(square[1])) * 8 + ord(square[0]) - ord("a")

def moved(position, src, dst):
    p = list(placement(position))
    a,b = index(src),index(dst)
    assert p[a] != ".", (src,dst)
    p[b],p[a] = p[a],"."
    return "".join(p)

PALETTES = {
    "classic": ((240,212,170),(165,112,76)),
    "walnut": ((234,197,153),(147,94,63)),
}

def mix(a,b,alpha):
    return tuple(round(x*(1-alpha)+y*alpha) for x,y in zip(a,b))

def render(position, theme, pixels, white_at_bottom=True, selected=None, last=(), dots=(), hover=None):
    p = placement(position)
    assert pixels % 8 == 0
    tile = pixels // 8
    # Render at a higher resolution than the training image, then downsample.
    work_tile = max(140,tile*2)
    image = Image.new("RGB",(work_tile*8,work_tile*8))
    sprites = {s:piece_sprite(s,theme,work_tile) for s in "pnbrqkPNBRQK"}
    for row in range(8):
        for col in range(8):
            screen = row*8+col
            i = screen if white_at_bottom else 63-screen
            square = chr(97+i%8) + str(8-i//8)
            color = PALETTES[theme][(row+col)%2]
            if square in last:
                color = mix(color,(242,195,64),.48)
            if square == hover:
                color = mix(color,(255,255,255),.10)
            if square == selected:
                if theme == "classic":
                    color = tuple((c+d)//2 for c,d in zip(color,(20,85,30)))
                else:
                    color = mix(color,(246,194,71),.52)
            x,y = col*work_tile,row*work_tile
            d=ImageDraw.Draw(image)
            d.rectangle((x,y,x+work_tile-1,y+work_tile-1),fill=color)
            if p[i] != ".":
                sprite = sprites[p[i]]
                if square == selected and theme == "classic":
                    # The selection tint covers the piece as well as the square.
                    # A luminance-only tint keeps the monochrome silhouette readable.
                    from PIL import ImageEnhance
                    sprite = ImageEnhance.Brightness(sprite).enhance(.72)
                image.paste(sprite,(x,y),sprite)
            elif square in dots:
                radius = work_tile * .115
                cx,cy=x+work_tile/2,y+work_tile/2
                d.ellipse((cx-radius,cy-radius,cx+radius,cy+radius),fill=mix(color,(30,44,27),.57))
    return image.resize((pixels,pixels),Image.Resampling.LANCZOS)

def save(root, rel, *args, **kwargs):
    path = root / rel
    path.parent.mkdir(parents=True,exist_ok=True)
    render(*args,**kwargs).save(path,format="PNG",optimize=True)

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--output",type=Path,required=True,help="Directory containing Sources and Tests")
    args=parser.parse_args()
    root=args.output
    resources="Sources/BoardVision/Resources/"
    fixtures="Tests/Fixtures/"
    save(root,resources+"ClassicStart.png",START,"classic",320)
    save(root,resources+"WalnutBoard.png",WALNUT,"walnut",320,
         selected="f3",last=("e7","e5"),dots=("f4",))
    save(root,fixtures+"Walnut/selected-f3.png",WALNUT,"walnut",560,
         selected="f3",last=("e7","e5"),dots=("f4",))
    save(root,fixtures+"Walnut/last-move-only.png",WALNUT,"walnut",560,last=("e7","e5"))
    e4=moved(START,"e2","e4")
    e5=moved(e4,"e7","e5")
    qh5=moved(e5,"d1","h5")
    nc6=moved(qh5,"b8","c6")
    frames=[
      ("00-start",START,{}),
      ("01-e2-hover-e4",START,{"selected":"e2","dots":("e3","e4")}),
      ("02-deselected",START,{}),
      ("03-after-e4",e4,{"last":("e2","e4")}),
      ("04-after-e5",e5,{"last":("e7","e5")}),
      ("05-after-qh5",qh5,{"last":("d1","h5")}),
      ("06-after-nc6",nc6,{"last":("b8","c6")}),
      ("07-h5-hover-e5",nc6,{"selected":"h5","last":("b8","c6"),"dots":("e5","h4","h6","g5","f7"),"hover":"e5"}),
      ("08-h5-hover-f3",nc6,{"selected":"h5","last":("b8","c6"),"dots":("e5","h4","h6","g5","f7"),"hover":"f3"}),
      ("09-deselected",nc6,{"last":("b8","c6")}),
    ]
    for name,pos,options in frames:
        save(root,fixtures+"Classic/"+name+".png",pos,"classic",560,**options)
    for name,pos,white in (("free-queen",FREE_QUEEN,True),("mate-in-one",MATE_ONE,False),("move-17",MOVE17,True)):
        save(root,fixtures+"Midgame/"+name+".png",pos,"classic",560,white_at_bottom=white)

if __name__ == "__main__":
    main()
