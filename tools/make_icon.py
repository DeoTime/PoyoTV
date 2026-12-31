"""Draws the app icon, a pink television with a star. Usage: python tools/make_icon.py OUT.png (needs Pillow)"""
import math
import sys

from PIL import Image, ImageDraw, ImageFilter

S = 2048  # drawn at twice the size and made smaller, for smooth edges
OUTLINE, PINK, LIGHT, SCREEN, GOLD = (74, 22, 48), (255, 146, 178), (255, 190, 208), (44, 30, 66), (255, 211, 64)


def star(x, y, r, turn=-90, inner=0.52):
    return [(x + (r if i % 2 == 0 else r * inner) * math.cos(math.radians(turn + i * 36)),
             y + (r if i % 2 == 0 else r * inner) * math.sin(math.radians(turn + i * 36))) for i in range(10)]


def draw_star(draw, x, y, r, turn=-90, edge=26):
    draw.polygon(star(x, y, r, turn), fill=GOLD)
    points = star(x, y, r, turn)
    draw.line(points + points[:2], fill=OUTLINE, width=edge, joint='curve')


image = Image.new('RGB', (S, S))
draw = ImageDraw.Draw(image)
for y in range(S):  # an evening sky
    t = y / S
    draw.line((0, y, S, y), fill=tuple(round(a + (b - a) * t) for a, b in zip((62, 44, 116), (244, 128, 168))))
glow = Image.new('L', (S, S))
ImageDraw.Draw(glow).ellipse((300, 420, 1748, 1868), fill=120)
image.paste((255, 206, 222), mask=glow.filter(ImageFilter.GaussianBlur(170)))
draw = ImageDraw.Draw(image)

for x, y in ((700, 330), (1348, 330)):  # aerials
    draw.line((1024, 640, x, y), fill=OUTLINE, width=58)
    draw.ellipse((x - 74, y - 74, x + 74, y + 74), fill=GOLD, outline=OUTLINE, width=28)
for x in (610, 1438):  # feet
    draw.ellipse((x - 190, 1530, x + 190, 1780), fill=(226, 58, 96), outline=OUTLINE, width=34)
draw.rounded_rectangle((300, 570, 1748, 1680), 330, fill=PINK, outline=OUTLINE, width=40)
draw.arc((400, 650, 900, 1150), 190, 262, fill=LIGHT, width=44)
draw.rounded_rectangle((470, 740, 1578, 1390), 210, fill=SCREEN, outline=OUTLINE, width=34)
draw_star(draw, 1024, 1078, 268)
for x in (560, 1488):  # cheeks
    draw.ellipse((x - 96, 1470, x + 96, 1560), fill=(255, 104, 146))
draw.arc((944, 1420, 1104, 1580), 20, 160, fill=OUTLINE, width=30)
image.resize((1024, 1024), Image.LANCZOS).save(sys.argv[1], optimize=True)
