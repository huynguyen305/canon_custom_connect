"""Generates the original app icon (1024x1024) for CanonConnect.
Design: dark rounded field, a lens ring and a six-blade aperture in Canon-style red,
with a small cable plug mark below the aperture (wired tethering)."""
import math, sys
from PIL import Image, ImageDraw, ImageFilter

S = 1024
SS = 4  # supersample
W = S * SS

def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(len(a)))

img = Image.new("RGB", (W, W))
d = ImageDraw.Draw(img)
top, bot = (28, 32, 40), (10, 11, 14)
for y in range(W):
    d.line([(0, y), (W, y)], fill=lerp(top, bot, y / W))

cx, cy = W // 2, int(W * 0.47)
R = int(W * 0.34)
# outer ring
d.ellipse([cx - R, cy - R, cx + R, cy + R], fill=(48, 52, 60))
r2 = int(R * 0.92)
d.ellipse([cx - r2, cy - r2, cx + r2, cy + r2], fill=(18, 20, 24))
# accent thin ring
r3 = int(R * 0.86)
d.ellipse([cx - r3, cy - r3, cx + r3, cy + r3], outline=(230, 30, 36), width=int(W * 0.012))
# aperture blades
rb = int(R * 0.80)
hole = rb * 0.36
blades = Image.new("RGB", (W, W), (18, 20, 24))
bd = ImageDraw.Draw(blades)
rx = rb * 1.25  # draw past the circle, then clip to it
n = 6
amber1, amber2 = (238, 40, 44), (150, 0, 8)
for i in range(n):
    a0 = 2 * math.pi * i / n
    a1 = 2 * math.pi * (i + 1) / n
    p_out0 = (cx + rx * math.cos(a0), cy + rx * math.sin(a0))
    p_out1 = (cx + rx * math.cos(a1), cy + rx * math.sin(a1))
    ah = a0 + math.pi / n * 0.35
    p_in0 = (cx + hole * math.cos(ah), cy + hole * math.sin(ah))
    p_in1 = (cx + hole * math.cos(ah + 2 * math.pi / n), cy + hole * math.sin(ah + 2 * math.pi / n))
    col = lerp(amber1, amber2, i / (n - 1))
    bd.polygon([p_out0, p_out1, p_in1, p_in0], fill=col)
    bd.line([p_out0, p_in0], fill=(18, 20, 24), width=int(W * 0.010))
mask = Image.new("L", (W, W), 0)
ImageDraw.Draw(mask).ellipse([cx - rb, cy - rb, cx + rb, cy + rb], fill=255)
img.paste(blades, (0, 0), mask)
d = ImageDraw.Draw(img)
# centre hole with a soft glint
h = int(hole * 0.98)
d.ellipse([cx - h, cy - h, cx + h, cy + h], fill=(12, 14, 18))
g = int(h * 0.35)
d.ellipse([cx - h * 0.45 - g / 2, cy - h * 0.45 - g / 2, cx - h * 0.45 + g / 2, cy - h * 0.45 + g / 2], fill=(255, 235, 235))
# cable plug mark below
py = int(W * 0.86)
pw, ph = int(W * 0.13), int(W * 0.05)
d.rounded_rectangle([cx - pw // 2, py - ph // 2, cx + pw // 2, py + ph // 2], radius=ph // 2, fill=(230, 232, 236))
d.rounded_rectangle([cx - pw // 2 + int(W*0.02), py - ph // 6, cx + pw // 2 - int(W*0.02), py + ph // 6], radius=ph // 6, fill=(40, 44, 52))
d.line([(cx, cy + R), (cx, py - ph // 2)], fill=(230, 232, 236), width=int(W * 0.018))

out = img.resize((S, S), Image.LANCZOS)
out.save(sys.argv[1] if len(sys.argv) > 1 else "AppIcon-1024.png")
