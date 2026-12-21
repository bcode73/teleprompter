"""Builds Lumacue's downloadable LUT packs and their catalogue.

Every LUT here is original: each one is a small colour grade written below
(white balance, exposure, a film-style tone curve, split toning, fade,
saturation and hue moves), baked into a 33-point .cube table.

Run from the repository root:

    python3 tools/make_lut_packs.py [output folder]

The default output folder is build/luts/v1. It gets:
    catalog.json                the list the app downloads first
    <pack>/<lut>.cube           one file per LUT
    license.txt                 terms for the files

Upload the whole folder to the lumacue-luts R2 bucket under v1/ (see
site/README.md). Needs numpy.
"""
import colorsys
import hashlib
import json
import pathlib
import sys

import numpy as np

SIZE = 33
CATALOG_VERSION = 1
ORIGIN = "Lumacue"


# MARK: Grading maths. Inputs and outputs are sRGB-encoded, 0...1.

def to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def to_srgb(c):
    c = np.clip(c, 0, None)
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def luma(c):
    return c[..., 0] * 0.2126 + c[..., 1] * 0.7152 + c[..., 2] * 0.0722


def hex_rgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)])


def tone_curve(x, contrast, pivot=0.45):
    """A smooth S curve that keeps 0 and 1 in place. contrast 0 is flat."""
    if contrast == 0:
        return x
    k = 1 + contrast * 6
    s = lambda v: 1 / (1 + np.exp(-k * (v - pivot)))
    return (s(x) - s(0)) / (s(1) - s(0))


def rgb_to_hsv(c):
    r, g, b = c[..., 0], c[..., 1], c[..., 2]
    mx = np.max(c, axis=-1)
    mn = np.min(c, axis=-1)
    d = mx - mn
    h = np.zeros_like(mx)
    safe = np.where(d == 0, 1, d)
    h = np.where(mx == r, ((g - b) / safe) % 6, h)
    h = np.where(mx == g, (b - r) / safe + 2, h)
    h = np.where(mx == b, (r - g) / safe + 4, h)
    h = np.where(d == 0, 0, h) / 6
    s = np.where(mx == 0, 0, d / np.where(mx == 0, 1, mx))
    return np.stack([h % 1, s, mx], axis=-1)


def hsv_to_rgb(c):
    h, s, v = c[..., 0] * 6, c[..., 1], c[..., 2]
    i = np.floor(h).astype(int) % 6
    f = h - np.floor(h)
    p, q, t = v * (1 - s), v * (1 - s * f), v * (1 - s * (1 - f))
    choices = [
        np.stack([v, t, p], -1), np.stack([q, v, p], -1), np.stack([p, v, t], -1),
        np.stack([p, q, v], -1), np.stack([t, p, v], -1), np.stack([v, p, q], -1),
    ]
    out = np.zeros_like(c)
    for k in range(6):
        out = np.where((i == k)[..., None], choices[k], out)
    return out


def hue_weight(h, centre, width):
    d = np.abs(((h - centre) + 0.5) % 1 - 0.5)
    return np.exp(-(d / width) ** 2)


def grade(c, g):
    # White balance and exposure, in linear light.
    lin = to_linear(c)
    temp, tint = g.get("temperature", 0), g.get("tint", 0)
    gains = np.array([1 + 0.18 * temp - 0.04 * tint, 1 + 0.10 * tint, 1 - 0.22 * temp - 0.04 * tint])
    lin = lin * gains * 2 ** g.get("exposure", 0)
    # Soft highlight roll off so warm gains don't clip.
    lin = lin / (1 + g.get("rolloff", 0.12) * lin)
    lin = lin * (1 + g.get("rolloff", 0.12))
    c = to_srgb(lin)

    # Film-style tone curve on luminance, then per channel for bite.
    y = luma(c)[..., None]
    curved = tone_curve(np.clip(y, 0, 1), g.get("contrast", 0))
    c = c * np.where(y > 1e-4, curved / np.maximum(y, 1e-4), 1)
    c = c * (1 - g.get("channel_contrast", 0)) + tone_curve(np.clip(c, 0, 1), g.get("contrast", 0)) * g.get("channel_contrast", 0)

    # Hue moves and saturation.
    hsv = rgb_to_hsv(np.clip(c, 0, 1))
    h, s, v = hsv[..., 0], hsv[..., 1], hsv[..., 2]
    for centre, width, shift, sat in g.get("hues", []):
        w = hue_weight(h, centre, width)
        h = (h + w * shift) % 1
        s = s * (1 + w * sat)
    skin = hue_weight(h, 0.07, 0.05)
    sat = g.get("saturation", 1.0)
    # Skin keeps most of its natural saturation whatever the global move.
    s = s * (sat + (1 - sat) * skin * g.get("protect_skin", 0.6))
    # Vibrance lifts muted colours more than strong ones.
    vib = g.get("vibrance", 0)
    s = s + vib * s * (1 - s)
    c = hsv_to_rgb(np.stack([h, np.clip(s, 0, 1), v], -1))

    # Split toning: shadows and highlights pushed towards two colours,
    # luminance kept.
    y = luma(c)[..., None]
    for key, weight in (("shadows", (1 - y) ** 2), ("highlights", y ** 2)):
        if key in g:
            colour, amount = g[key]
            t = hex_rgb(colour)
            t = t - luma(t)
            c = c + t * weight * amount

    # Black and white.
    mono = g.get("mono", 0)
    if mono:
        mix = np.array(g.get("mono_mix", (0.3, 0.59, 0.11)))
        grey = (c * mix).sum(-1, keepdims=True) / mix.sum()
        c = c * (1 - mono) + grey * mono

    # Fade: lifted blacks, softened whites.
    fade, matte = g.get("fade", 0), g.get("matte_white", 0)
    c = fade + c * (1 - fade - matte)
    return np.clip(c, 0, 1)


# MARK: The packs. Hues are 0...1: red 0, orange 0.08, yellow 0.16, green
# 0.33, teal 0.45, blue 0.6, purple 0.75, magenta 0.85.

PACKS = [
    {
        "id": "night-street",
        "name": "Night Street",
        "summary": "City lights after dark: deep blacks, glowing signs and cool shadows.",
        "luts": [
            ("sodium-glow", "Sodium Glow", {
                "temperature": 0.35, "contrast": 0.55, "saturation": 1.05,
                "hues": [(0.08, 0.06, -0.01, 0.25), (0.6, 0.08, -0.04, -0.2)],
                "shadows": ("#1a3a4a", 0.35), "highlights": ("#ffb347", 0.25), "fade": 0.02}),
            ("cyan-rain", "Cyan Rain", {
                "temperature": -0.3, "contrast": 0.5, "saturation": 0.9,
                "hues": [(0.6, 0.1, -0.07, 0.2), (0.33, 0.08, 0.1, -0.3), (0.0, 0.05, 0.02, 0.1)],
                "shadows": ("#0d3b47", 0.45), "highlights": ("#d6f2ff", 0.15), "fade": 0.03}),
            ("neon-magenta", "Neon Magenta", {
                "tint": 0.25, "contrast": 0.6, "saturation": 1.15, "vibrance": 0.2,
                "hues": [(0.75, 0.08, 0.06, 0.3), (0.6, 0.08, 0.04, 0.15), (0.33, 0.1, 0.12, -0.4)],
                "shadows": ("#2a1446", 0.45), "highlights": ("#ff9ad5", 0.2)}),
            ("blue-hour", "Blue Hour", {
                "temperature": -0.45, "exposure": 0.1, "contrast": 0.35, "saturation": 0.95,
                "hues": [(0.08, 0.06, 0.0, 0.25)],
                "shadows": ("#1b2a5c", 0.4), "highlights": ("#ffd9a8", 0.18), "fade": 0.04}),
            ("midnight-teal", "Midnight Teal", {
                "temperature": -0.1, "exposure": -0.15, "contrast": 0.65, "saturation": 0.85,
                "hues": [(0.33, 0.1, 0.12, -0.2), (0.6, 0.1, -0.1, 0.0), (0.08, 0.06, 0.0, 0.2)],
                "shadows": ("#0b4040", 0.55), "highlights": ("#ffc58a", 0.22), "fade": 0.02}),
            ("tungsten-dusk", "Tungsten Dusk", {
                "temperature": 0.55, "tint": 0.05, "exposure": -0.05, "contrast": 0.45, "saturation": 0.9,
                "hues": [(0.6, 0.1, -0.05, -0.35), (0.33, 0.1, -0.05, -0.4)],
                "shadows": ("#3a2418", 0.3), "highlights": ("#ffcf8f", 0.2), "fade": 0.05}),
        ],
    },
    {
        "id": "warm-portrait",
        "name": "Warm Portrait",
        "summary": "Flattering skin and soft warmth for faces, interviews and vlogs.",
        "luts": [
            ("honey-skin", "Honey Skin", {
                "temperature": 0.14, "exposure": 0.08, "contrast": 0.25, "saturation": 0.92, "protect_skin": 0.9,
                "hues": [(0.07, 0.05, 0.005, 0.08), (0.33, 0.1, 0.03, -0.35)],
                "shadows": ("#4a3020", 0.18), "highlights": ("#ffe2b8", 0.15), "fade": 0.03}),
            ("soft-peach", "Soft Peach", {
                "temperature": 0.12, "tint": 0.12, "exposure": 0.15, "contrast": 0.1, "saturation": 0.85,
                "hues": [(0.0, 0.05, 0.02, 0.05), (0.33, 0.1, 0.06, -0.4)],
                "shadows": ("#5a3a44", 0.15), "highlights": ("#ffd8c8", 0.2), "fade": 0.07, "matte_white": 0.02}),
            ("golden-window", "Golden Window", {
                "temperature": 0.45, "contrast": 0.35, "saturation": 1.0, "rolloff": 0.25,
                "hues": [(0.6, 0.1, -0.05, -0.3), (0.16, 0.06, -0.02, 0.15)],
                "shadows": ("#3a2a1c", 0.25), "highlights": ("#ffc979", 0.3), "fade": 0.02}),
            ("clean-ivory", "Clean Ivory", {
                "temperature": 0.05, "exposure": 0.2, "contrast": 0.2, "saturation": 0.8, "protect_skin": 0.9,
                "hues": [(0.33, 0.1, 0.03, -0.3), (0.6, 0.1, 0.0, -0.2)],
                "highlights": ("#fff3e0", 0.12), "fade": 0.04, "matte_white": 0.01}),
            ("rose-film", "Rose Film", {
                "tint": 0.18, "temperature": 0.08, "contrast": 0.3, "saturation": 0.9,
                "hues": [(0.0, 0.05, -0.01, 0.15), (0.33, 0.1, 0.08, -0.35), (0.6, 0.1, 0.03, -0.1)],
                "shadows": ("#3d2236", 0.25), "highlights": ("#ffd0d6", 0.18), "fade": 0.05}),
            ("amber-matte", "Amber Matte", {
                "temperature": 0.35, "exposure": -0.05, "contrast": 0.4, "saturation": 0.75, "protect_skin": 0.7,
                "hues": [(0.33, 0.1, -0.03, -0.45), (0.6, 0.1, -0.06, -0.3)],
                "shadows": ("#2e2219", 0.3), "highlights": ("#f6c88a", 0.25), "fade": 0.1, "matte_white": 0.03}),
        ],
    },
    {
        "id": "faded-summer",
        "name": "Faded Summer",
        "summary": "Sun-washed colour with lifted blacks, like prints left in the sun.",
        "luts": [
            ("sun-bleached", "Sun Bleached", {
                "temperature": 0.15, "exposure": 0.25, "contrast": 0.05, "saturation": 0.7,
                "hues": [(0.6, 0.1, -0.03, -0.2), (0.33, 0.1, -0.04, -0.3)],
                "shadows": ("#5a6a6a", 0.2), "highlights": ("#fff0cc", 0.25), "fade": 0.12, "matte_white": 0.03}),
            ("pool-day", "Pool Day", {
                "temperature": -0.1, "exposure": 0.15, "contrast": 0.2, "saturation": 1.05, "vibrance": 0.2,
                "hues": [(0.55, 0.08, -0.06, 0.35), (0.33, 0.1, 0.08, -0.1), (0.08, 0.05, 0.0, 0.1)],
                "shadows": ("#1f4a55", 0.25), "highlights": ("#fff6d8", 0.15), "fade": 0.08}),
            ("dusty-road", "Dusty Road", {
                "temperature": 0.3, "contrast": 0.3, "saturation": 0.65,
                "hues": [(0.6, 0.12, -0.1, -0.35), (0.33, 0.12, -0.06, -0.4), (0.08, 0.06, 0.01, 0.1)],
                "shadows": ("#3b3328", 0.3), "highlights": ("#f2d6a2", 0.25), "fade": 0.1}),
            ("instant-afternoon", "Instant Afternoon", {
                "temperature": 0.1, "tint": -0.08, "exposure": 0.1, "contrast": 0.25, "saturation": 0.85,
                "hues": [(0.33, 0.1, 0.06, -0.1), (0.6, 0.1, -0.04, -0.1), (0.0, 0.05, 0.02, 0.1)],
                "shadows": ("#2c4a4a", 0.35), "highlights": ("#ffe6b0", 0.25), "fade": 0.14, "matte_white": 0.05}),
            ("lemon-haze", "Lemon Haze", {
                "temperature": 0.2, "tint": -0.12, "exposure": 0.2, "contrast": 0.1, "saturation": 0.8,
                "hues": [(0.16, 0.08, 0.0, 0.25), (0.33, 0.1, -0.05, 0.1), (0.6, 0.1, 0.03, -0.25)],
                "shadows": ("#4a5a3a", 0.2), "highlights": ("#fff5b0", 0.3), "fade": 0.1, "matte_white": 0.03}),
            ("coastal-fade", "Coastal Fade", {
                "temperature": -0.2, "exposure": 0.12, "contrast": 0.15, "saturation": 0.75,
                "hues": [(0.6, 0.1, -0.03, 0.1), (0.08, 0.06, 0.0, 0.05), (0.33, 0.1, 0.1, -0.3)],
                "shadows": ("#355266", 0.3), "highlights": ("#f4f1e6", 0.15), "fade": 0.12, "matte_white": 0.04}),
        ],
    },
]


# MARK: Output

def identity(size):
    r = np.linspace(0, 1, size)
    # .cube order: red changes fastest, then green, then blue.
    b, g, rr = np.meshgrid(r, r, r, indexing="ij")
    return np.stack([rr, g, b], -1).reshape(-1, 3)


def cube_text(title, table):
    lines = [
        f'TITLE "{title}"',
        f"# {ORIGIN} LUT pack. Made by Samsec Studio. See license.txt.",
        f"LUT_3D_SIZE {SIZE}",
        "DOMAIN_MIN 0.0 0.0 0.0",
        "DOMAIN_MAX 1.0 1.0 1.0",
    ]
    lines += [f"{r:.5f} {g:.5f} {b:.5f}" for r, g, b in table]
    return "\n".join(lines) + "\n"


SWATCH_INPUTS = ["#2b2f36", "#c98d6b", "#6f9fd8"]  # shadow, skin, sky


def swatch(g):
    out = grade(np.array([hex_rgb(h) for h in SWATCH_INPUTS]), g)
    return ["#%02x%02x%02x" % tuple(int(round(v * 255)) for v in c) for c in out]


LICENSE = """Lumacue LUT packs
Copyright (c) 2026 Samsec Studio. All rights reserved.

These LUT files are provided for use inside the Lumacue app. You may use
photos and videos graded with them for any purpose, including commercial
work. You may not sell, share or redistribute the LUT files themselves.
"""


def main():
    out = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "build/luts/v1")
    out.mkdir(parents=True, exist_ok=True)
    base = identity(SIZE)
    catalog = {"version": CATALOG_VERSION, "packs": []}
    for pack in PACKS:
        entry = {"id": pack["id"], "name": pack["name"], "summary": pack["summary"], "luts": []}
        (out / pack["id"]).mkdir(exist_ok=True)
        for lut_id, name, g in pack["luts"]:
            data = cube_text(name, grade(base, g)).encode()
            rel = f'{pack["id"]}/{lut_id}.cube'
            (out / rel).write_bytes(data)
            entry["luts"].append({
                "id": f'{pack["id"]}/{lut_id}',
                "name": name,
                "file": rel,
                "bytes": len(data),
                "sha256": hashlib.sha256(data).hexdigest(),
                "swatch": swatch(g),
            })
        catalog["packs"].append(entry)
    (out / "catalog.json").write_text(json.dumps(catalog, indent=2) + "\n")
    (out / "license.txt").write_text(LICENSE)
    total = sum(len(p["luts"]) for p in catalog["packs"])
    print(f"{total} LUTs in {len(catalog['packs'])} packs written to {out}")


if __name__ == "__main__":
    main()
