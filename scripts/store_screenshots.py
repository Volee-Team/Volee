"""Compose App Store screenshots (6.9", 1320x2868) from raw simulator captures."""
import math, os
from PIL import Image, ImageDraw, ImageFilter, ImageFont

import sys
S = sys.argv[1] if len(sys.argv) > 1 else "store_raw"   # folder of raw captures from StoreScreenshotCapture
OUT = os.path.expanduser("~/Desktop/Volee App Store/screenshots")
os.makedirs(OUT, exist_ok=True)

W, H = 1320, 2868
TOP, BOTTOM = (0x8A, 0x5E, 0x74), (0x34, 0x1D, 0x2A)
BALL = (0xDC, 0xE3, 0x4A)
WHITE = (255, 255, 255)
SF = "/System/Library/Fonts/SFNS.ttf"


def font(size, weight):
    f = ImageFont.truetype(SF, size)
    f.set_variation_by_name(weight)
    return f


def gradient():
    img = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(img)
    for y in range(H):
        t = y / H
        d.line([(0, y), (W, y)], fill=tuple(int(TOP[i] + (BOTTOM[i] - TOP[i]) * t) for i in range(3)))
    return img


def court_lines(img):
    """Faint court markings for a tennis feel."""
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    a = (255, 255, 255, 22)
    d.line([(0, 1500), (W, 1180)], fill=a, width=6)
    d.line([(0, 2350), (W, 1900)], fill=a, width=6)
    d.line([(420, H), (980, 900)], fill=a, width=6)
    return Image.alpha_composite(img.convert("RGBA"), layer)


def ball(img, cx, cy, r, streak=True):
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    if streak:
        for i in range(10):
            off = (i + 1) * r * 0.33
            alpha = int(60 * (1 - i / 10))
            d.ellipse([cx - r + off, cy - r - off * 0.35, cx + r + off, cy + r - off * 0.35],
                      fill=(*BALL, alpha))
    glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([cx - r * 1.5, cy - r * 1.5, cx + r * 1.5, cy + r * 1.5], fill=(*BALL, 70))
    layer = Image.alpha_composite(layer, glow.filter(ImageFilter.GaussianBlur(r * 0.6)))
    d = ImageDraw.Draw(layer)
    d.ellipse([cx - r, cy - r, cx + r, cy + r], fill=(*BALL, 255))
    seam = (255, 255, 255, 230)
    d.arc([cx - r * 1.55, cy - r * 0.9, cx - r * 0.05, cy + r * 0.9], -60, 60, fill=seam, width=max(4, r // 14))
    d.arc([cx + r * 0.05, cy - r * 0.9, cx + r * 1.55, cy + r * 0.9], 120, 240, fill=seam, width=max(4, r // 14))
    return Image.alpha_composite(img, layer)


def rounded(im, radius):
    mask = Image.new("L", im.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, im.size[0], im.size[1]], radius, fill=255)
    out = im.convert("RGBA")
    out.putalpha(mask)
    return out


def phone(img, shot_path, top):
    shot = Image.open(shot_path).convert("RGB")
    sw = 1000
    sh = int(shot.height * sw / shot.width)
    shot = rounded(shot.resize((sw, sh), Image.LANCZOS), 92)
    bezel = 22
    frame = Image.new("RGBA", (sw + bezel * 2, sh + bezel * 2), (0, 0, 0, 0))
    ImageDraw.Draw(frame).rounded_rectangle([0, 0, frame.width, frame.height], 92 + bezel, fill=(22, 14, 18, 255))
    frame.alpha_composite(shot, (bezel, bezel))
    x = (W - frame.width) // 2
    shadow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    ImageDraw.Draw(shadow).rounded_rectangle([x + 10, top + 40, x + frame.width - 10, top + frame.height + 40],
                                             110, fill=(0, 0, 0, 150))
    img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(45)))
    img.alpha_composite(frame, (x, top))
    return img


def caption(img, eyebrow, lines):
    d = ImageDraw.Draw(img)
    x, y = 110, 215
    eb = font(46, "Bold")
    d.text((x, y), eyebrow.upper(), font=eb, fill=(*BALL, 255))
    y += 84
    for line in lines:
        size = 150
        while size > 90:
            f = font(size, "Black")
            if d.textlength(line, font=f) <= W - 2 * x - 20:
                break
            size -= 4
        d.text((x, y), line, font=f, fill=WHITE)
        y += int(size * 1.08)
    return img


SLIDES = [
    ("01", "02-ladder.png", "Singles", ["Your city's", "tennis ladder"], (1215, 125, 112)),
    ("02", "03-challenge.png", "Challenge", ["Play anyone", "at your level"], (1235, 105, 100)),
    ("03", "04-doubles.png", "New · Doubles", ["Doubles", "is here"], (1200, 135, 118)),
    ("04", "06-flex.png", "Flex play", ["Casual matches,", "any partner"], (1235, 105, 100)),
    ("05", "01-home.png", "Your season", ["Every win", "moves you up"], (1215, 125, 112)),
    ("06", "07-flex-post.png", "Flex play", ["Post a match", "in seconds"], (1235, 105, 100)),
]

for num, raw, eyebrow, lines, (bx, by, br) in SLIDES:
    img = court_lines(gradient())
    img = ball(img, bx, by, br)
    img = caption(img, eyebrow, lines)
    img = phone(img, os.path.join(S, raw), 720)
    path = os.path.join(OUT, f"{num}.png")
    img.convert("RGB").save(path, optimize=True)
    print(path, img.size)
