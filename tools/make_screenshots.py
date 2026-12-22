"""Frames iPhone screenshots for the App Store (6.9-inch: 1320 x 2868).

Each output has a caption at the top and the screenshot below it, with
rounded corners, on Lumacue's dark background with an amber glow.

Usage, from the repository root:

    python3 tools/make_screenshots.py screenshots.json [output folder]

screenshots.json lists the images in order:

    [
      {"image": "shots/camera.png", "caption": "Cinematic looks, live"},
      {"image": "shots/looks.png", "caption": "86 looks for photo and video",
       "detail": "Film stocks, night, black and white and more"}
    ]

Image paths are relative to the JSON file. The default output folder is
build/screenshots. Needs Pillow. Uses the first available bold font from a
list of common system fonts; pass --font path/to/font.ttf to choose one.
"""
import argparse
import json
import pathlib

from PIL import Image, ImageDraw, ImageFilter, ImageFont

WIDTH, HEIGHT = 1320, 2868
BACKGROUND = (11, 11, 13)
AMBER = (255, 168, 64)
TEXT = (245, 245, 247)
MUTED = (170, 170, 178)

FONT_CANDIDATES = [
    "C:/Windows/Fonts/segoeuib.ttf",
    "C:/Windows/Fonts/arialbd.ttf",
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    "/Library/Fonts/Arial Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
]
REGULAR_CANDIDATES = [
    "C:/Windows/Fonts/segoeui.ttf",
    "C:/Windows/Fonts/arial.ttf",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/Library/Fonts/Arial.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
]


def find_font(candidates, override=None):
    for path in ([override] if override else []) + candidates:
        if path and pathlib.Path(path).exists():
            return path
    raise SystemExit("No font found. Pass --font path/to/font.ttf")


def wrap(draw, text, font, max_width):
    lines, line = [], ""
    for word in text.split():
        trial = f"{line} {word}".strip()
        if draw.textlength(trial, font=font) <= max_width:
            line = trial
        else:
            if line:
                lines.append(line)
            line = word
    if line:
        lines.append(line)
    return lines


def background():
    img = Image.new("RGB", (WIDTH, HEIGHT), BACKGROUND)
    glow = Image.new("L", (WIDTH, HEIGHT), 0)
    ImageDraw.Draw(glow).ellipse([-300, -500, WIDTH + 300, 1100], fill=120)
    glow = glow.filter(ImageFilter.GaussianBlur(220))
    warm = Image.new("RGB", (WIDTH, HEIGHT), (120, 62, 18))
    return Image.composite(warm, img, glow)


def frame(shot_path, caption, detail, bold_path, regular_path):
    img = background()
    draw = ImageDraw.Draw(img)

    # Caption.
    title_font = ImageFont.truetype(bold_path, 104)
    detail_font = ImageFont.truetype(regular_path, 50)
    y = 200
    for line in wrap(draw, caption, title_font, WIDTH - 180):
        w = draw.textlength(line, font=title_font)
        draw.text(((WIDTH - w) / 2, y), line, font=title_font, fill=TEXT)
        y += 122
    if detail:
        y += 14
        for line in wrap(draw, detail, detail_font, WIDTH - 220):
            w = draw.textlength(line, font=detail_font)
            draw.text(((WIDTH - w) / 2, y), line, font=detail_font, fill=MUTED)
            y += 64
    # A short amber rule under the caption, like the icon's light streak.
    draw.rounded_rectangle([WIDTH / 2 - 70, y + 34, WIDTH / 2 + 70, y + 44], radius=5, fill=AMBER)
    top = y + 110

    # Screenshot, scaled to fit the space left, with rounded corners.
    shot = Image.open(shot_path).convert("RGB")
    max_w, max_h = WIDTH - 200, HEIGHT - top - 120
    scale = min(max_w / shot.width, max_h / shot.height)
    size = (round(shot.width * scale), round(shot.height * scale))
    shot = shot.resize(size, Image.LANCZOS)
    radius = round(size[0] * 0.115)
    mask = Image.new("L", (size[0] * 4, size[1] * 4), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, size[0] * 4 - 1, size[1] * 4 - 1], radius=radius * 4, fill=255)
    mask = mask.resize(size, Image.LANCZOS)
    x = (WIDTH - size[0]) // 2

    # Soft shadow and a thin bezel.
    shadow = Image.new("L", (WIDTH, HEIGHT), 0)
    ImageDraw.Draw(shadow).rounded_rectangle([x, top + 30, x + size[0], top + size[1] + 30], radius=radius, fill=160)
    shadow = shadow.filter(ImageFilter.GaussianBlur(50))
    img = Image.composite(Image.new("RGB", (WIDTH, HEIGHT), (0, 0, 0)), img, shadow)
    draw = ImageDraw.Draw(img)
    draw.rounded_rectangle([x - 14, top - 14, x + size[0] + 14, top + size[1] + 14], radius=radius + 14, fill=(30, 30, 34))
    img.paste(shot, (x, top), mask)
    return img


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("config")
    parser.add_argument("output", nargs="?", default="build/screenshots")
    parser.add_argument("--font", help="bold font for captions")
    parser.add_argument("--detail-font", help="regular font for the smaller line")
    args = parser.parse_args()

    config_path = pathlib.Path(args.config)
    entries = json.loads(config_path.read_text())
    out = pathlib.Path(args.output)
    out.mkdir(parents=True, exist_ok=True)
    bold = find_font(FONT_CANDIDATES, args.font)
    regular = find_font(REGULAR_CANDIDATES, args.detail_font)
    for index, entry in enumerate(entries, start=1):
        shot = config_path.parent / entry["image"]
        image = frame(shot, entry["caption"], entry.get("detail"), bold, regular)
        name = out / f"{index:02d}.png"
        image.save(name)
        print(f"{name}  {image.size[0]}x{image.size[1]}  {entry['caption']}")


if __name__ == "__main__":
    main()
