#!/usr/bin/env python3
"""AAM icon v26 (Marko, 13.12.2026: "Speaker is orange, there is a circle and the background is black ... everything is
outlined, there is no fill. Zero Fill"). v27 (Marko: "Remove this circle around it. A speaker is enough."): black macOS
rounded square, an orange OUTLINE speaker (body + cone as one closed outline) and two outline sound waves, larger. Strokes only. The same geometry as icon/aam.svg and
as the menu-bar icon (app/Detach.swift menuIcon). Renders icon/AppIcon.iconset (16 ... 1024) with PIL, no compiling.
Small sizes keep strokes at least ~1.3 px, drop the outer wave at 32 px and both at 16 px so the mark stays readable.
usage: python3 icon/make_icon.py"""
import os, math
from PIL import Image, ImageDraw, ImageFilter

ORANGE = (247, 60, 105, 255)           # v36: pink-red #f73c69 (the name ORANGE stayed); the tile is charcoal #1f2123 to #0f1014 with a soft pink-red glow at the foot
HERE = os.path.dirname(os.path.abspath(__file__))

# geometry on a 1024 canvas
BG_INSET, BG_RADIUS = 100, 185          # macOS icon grid: 824 square, continuous-ish corner
STROKE = 40
# v27: the v26 speaker scaled up 1.6x around (512, 512) and moved so its visual mass (body + cone weigh more than the thin
# waves) sits a little left of the middle of the whole mark, which puts it at the optical centre of the square
SC, OX = 1.6, -14
def T(x, y): return (512 + (x - 512) * SC + OX, 512 + (y - 512) * SC)
SPEAKER = [T(x, y) for x, y in [(360, 462), (426, 462), (520, 386), (520, 638), (426, 562), (360, 562)]]
WAVES = [(78 * SC, 40), (150 * SC, 40)]  # radius from the cone mouth, half angle in degrees
MOUTH = T(532, 512)


def render(px: int) -> Image.Image:
    ss = 8 if px <= 64 else 4
    S = px * ss
    k = S / 1024
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    box = [BG_INSET * k, BG_INSET * k, (1024 - BG_INSET) * k, (1024 - BG_INSET) * k]
    # charcoal gradient top #1f2123 -> bottom #0f1014, a pink-red glow at the foot, all cut to the rounded square
    tile = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    td = ImageDraw.Draw(tile)
    y0, y1 = int(box[1]), int(box[3])
    for y in range(y0, y1):
        t = (y - y0) / max(1, y1 - y0)
        td.line([(0, y), (S, y)], fill=(int(31 + (15 - 31) * t), int(33 + (16 - 33) * t), int(35 + (20 - 35) * t), 255))
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([S * 0.15, S * 0.70, S * 0.85, S * 1.05], fill=(247, 60, 105, 90))
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.07))
    tile = Image.alpha_composite(tile, glow)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=BG_RADIUS * k, fill=255)
    img.paste(tile, (0, 0), mask)
    # stroke: 40/1024 of the icon, but never thinner than ~1.3 px of the final size
    w = max(STROKE * k, 1.3 * ss) if px <= 64 else STROKE * k
    w = int(round(w))
    waves = [] if px <= 16 else (WAVES[:1] if px <= 32 else WAVES)
    DX = {0: 95, 1: 45}.get(len(waves), 0)              # fewer waves: the speaker moves right to stay centred
    pts = [((x + DX) * k, y * k) for x, y in SPEAKER]
    d.line(pts + [pts[0], pts[1]], fill=ORANGE, width=w, joint="curve")
    mx, my = (MOUTH[0] + DX) * k, MOUTH[1] * k
    for rad, half in waves:
        rr = rad * k
        ro = rr + w / 2                                   # PIL draws an arc's width inward from its box
        d.arc([mx - ro, my - ro, mx + ro, my + ro], -half, half, fill=ORANGE, width=w)
        for a in (-half, half):                         # round ends
            ex, ey = mx + rr * math.cos(math.radians(a)), my + rr * math.sin(math.radians(a))
            d.ellipse([ex - w / 2, ey - w / 2, ex + w / 2, ey + w / 2], fill=ORANGE)
    return img.resize((px, px), Image.LANCZOS)


if __name__ == "__main__":
    out = os.path.join(HERE, "AppIcon.iconset")
    os.makedirs(out, exist_ok=True)
    for s in (16, 32, 128, 256, 512):
        render(s).save(os.path.join(out, f"icon_{s}x{s}.png"))
        render(s * 2).save(os.path.join(out, f"icon_{s}x{s}@2x.png"))
    render(1024).save(os.path.join(HERE, "aam_1024.png"))
    print("rendered", out)
