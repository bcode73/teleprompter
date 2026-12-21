"""Draws the Lumacue app icon: a cinema lens on near black with an amber
anamorphic flare across it. Writes a 1024x1024 RGB PNG with no alpha.

Usage: python3 tools/make_app_icon.py Teleprompter/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
"""
import numpy as np
from PIL import Image, ImageFilter
import sys

S = 2048  # work size, downsampled to 1024
c = S / 2
y, x = np.mgrid[0:S, 0:S].astype(np.float32)
dx, dy = x - c, y - c
r = np.sqrt(dx**2 + dy**2)
ang = np.arctan2(dy, dx)

def lerp(a, b, t):
    t = np.clip(t, 0, 1)[..., None]
    return a * (1 - t) + b * t

def col(h):
    h = h.lstrip('#')
    return np.array([int(h[i:i+2], 16) / 255 for i in (0, 2, 4)], dtype=np.float32)

def smooth(edge0, edge1, v):
    t = np.clip((v - edge0) / (edge1 - edge0), 0, 1)
    return t * t * (3 - 2 * t)

# Background: near black with a faint warm lift toward the bottom.
img = lerp(col('#141418'), col('#050507'), r / (S * 0.75))
img = lerp(img, col('#1A0F0A'), smooth(S * 0.2, S * 0.75, y) * 0.5)

def put(layer_rgb, alpha):
    global img
    a = np.clip(alpha, 0, 1)[..., None]
    img = img * (1 - a) + layer_rgb * a

R_outer = S * 0.40
R_ring = S * 0.345
R_glass = S * 0.30

# Lens barrel: brushed graphite ring with a light edge at the top.
light = 0.5 + 0.5 * np.cos(ang + np.pi / 2 + 0.5)  # brighter toward top left
barrel = lerp(col('#202027'), col('#5A5A66'), light ** 2)
put(barrel, smooth(R_outer + 2, R_outer - 2, r))
# Fine ridges on the barrel.
ridges = (np.sin(r * 0.9) * 0.5 + 0.5) * 0.10
put(np.zeros(3, np.float32) + 0.0, (smooth(R_outer, R_outer - 3, r) * smooth(R_ring - 3, R_ring, r)) * ridges)
# Bright rim highlights.
rim = np.exp(-((r - R_outer) / 4.0) ** 2) * (0.25 + 0.75 * light ** 3)
put(col('#F2F2F8'), rim)
rim2 = np.exp(-((r - R_ring) / 3.0) ** 2) * (0.3 + 0.7 * (1 - light) ** 2)
put(col('#B0B0C0'), rim2 * 0.7)
# Inner black ring between barrel and glass.
put(col('#030304'), smooth(R_ring + 1, R_ring - 1, r))

# Glass: deep blue-black, with coloured coating reflections.
glass = lerp(col('#0B1020'), col('#02030A'), r / R_glass)
put(glass, smooth(R_glass + 1.5, R_glass - 1.5, r))
inside = smooth(R_glass, R_glass - 6, r)
# Warm arc, upper left.
warm = np.exp(-((r - R_glass * 0.72) / (R_glass * 0.10)) ** 2) * np.exp(-((ang + 2.25) / 0.55) ** 2)
put(col('#FF9A3C'), warm * inside * 0.95)
# Magenta coating, upper left inner.
mag = np.exp(-((r - R_glass * 0.50) / (R_glass * 0.08)) ** 2) * np.exp(-((ang + 2.0) / 0.45) ** 2)
put(col('#D9468F'), mag * inside * 0.55)
# Teal crescent, lower right.
teal = np.exp(-((r - R_glass * 0.80) / (R_glass * 0.08)) ** 2) * np.exp(-((ang - 0.95) / 0.6) ** 2)
put(col('#2FD3C9'), teal * inside * 0.75)
# Iris ring inside the glass.
iris = np.exp(-((r - R_glass * 0.36) / 3.0) ** 2)
put(col('#3A4060'), iris * inside * 0.8)

# Anamorphic flare: the "cue line" across the lens.
fy = dy
core_w = S * 0.010
streak_len = np.exp(-(dx / (S * 0.42)) ** 4)
core = np.exp(-(fy / core_w) ** 2) * streak_len
glow = np.exp(-(fy / (S * 0.040)) ** 2) * np.exp(-(dx / (S * 0.40)) ** 2)
halo = np.exp(-(r / (S * 0.085)) ** 2)
put(col('#FF7A1A'), glow * 0.9)
put(col('#FFC266'), np.clip(core * 1.2, 0, 1))
put(col('#FFF6E6'), np.clip(np.exp(-(fy / (core_w * 0.45)) ** 2) * np.exp(-(dx / (S * 0.30)) ** 2), 0, 1))
put(col('#FFE2B0'), halo * 0.85)
put(col('#FFFFFF'), np.exp(-(r / (S * 0.026)) ** 2))

# Tiny blue ghost reflections along the flare, like a real lens.
for gx, gr, a in [(-0.23, 0.018, 0.35), (0.19, 0.012, 0.3), (0.31, 0.008, 0.25)]:
    gd = np.sqrt((dx - gx * S) ** 2 + dy ** 2)
    put(col('#6FA8FF'), np.exp(-(gd / (gr * S)) ** 2) * a)

out = Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), 'RGB')
out = out.resize((1024, 1024), Image.LANCZOS)
out.save(sys.argv[1])
