"""Render v4 installer art from the original outlined wordmark and OFL font.

No font is installed on the host. Body copy uses Windows Segoe UI; the bundled
Barlow Condensed ExtraBold Italic is used only for the major display heading.
"""
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "installer" / "brand"
OUT.mkdir(parents=True, exist_ok=True)
GRAPHITE, SLATE, STEEL, CHALK, RED = "#15181b", "#272d30", "#cbd1ce", "#f4f5f3", "#be1821"
scale = 3
canvas = Image.new("RGB", (164 * scale, 314 * scale), GRAPHITE)
draw = ImageDraw.Draw(canvas)
logo = Image.open(OUT / "wordmark-on-dark.png").convert("RGBA")
logo.thumbnail((132 * scale, 24 * scale), Image.Resampling.LANCZOS)
canvas.paste(logo, (16 * scale, 24 * scale), logo)
# The outer edge carries the match-day dot pattern at wizard scale.
for y in range(86, 316, 9):
    for x in range(5 + ((y-86)//9 % 2)*4, 166, 9):
        strength=max(0, (y-80)/235 - (164-x)/235)
        if strength > .1:
            r=scale*(.45+1.3*strength)
            color=tuple(round(c+29*strength) for c in (21,24,27))
            draw.ellipse((x*scale-r,y*scale-r,x*scale+r,y*scale+r), fill=color)
font = ImageFont.truetype(str(OUT / "BarlowCondensed-ExtraBoldItalic.ttf"), 31 * scale)
draw.text((15*scale,244*scale), 'Connector', font=font, fill=CHALK)
draw.rectangle((16*scale,286*scale,51*scale,289*scale),fill=RED)
canvas.save(OUT / "wizard-life.bmp")
small = Image.new("RGB", (160*scale, 22*scale), CHALK)
logo = Image.open(OUT / "wordmark-on-dark.png").convert("RGBA")
inks = Image.new("RGB", logo.size, GRAPHITE)
ImageDraw.Draw(inks).rectangle((round(logo.width*800/1056.7188),0,logo.width,logo.height),fill=RED)
inks.putalpha(logo.getchannel('A'))
logo = inks
logo.thumbnail((160*scale, 22*scale), Image.Resampling.LANCZOS)
small.paste(logo, ((small.width-logo.width)//2, (small.height-logo.height)//2), logo)
small.save(OUT / "wizard-wordmark.bmp")
print("Created v4 wizard panel and wordmark header.")
