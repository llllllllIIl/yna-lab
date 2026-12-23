"""Draws the app's icon: the Y of the sign, one lit tube on the night. Needs Pillow; writes the three PNGs of AppIcon."""
import json
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIDE, K = 1024, 2  # drawn at twice the size
OUT = os.path.join(os.path.dirname(__file__), "..", "YNALab", "Resources", "Assets.xcassets", "AppIcon.appiconset")
ARMS = [((262, 236), (512, 560)), ((762, 236), (512, 560)), ((512, 560), (512, 800))]


def strokes(width):
    """The Y with round ends and a round joint."""
    mask = Image.new("L", (SIDE * K, SIDE * K))
    draw = ImageDraw.Draw(mask)
    for a, b in ARMS:
        draw.line([c * K for c in (*a, *b)], fill=255, width=round(width * K))
        for x, y in (a, b):
            r = width / 2
            draw.ellipse([(x - r) * K, (y - r) * K, (x + r) * K, (y + r) * K], fill=255)
    return mask.resize((SIDE, SIDE), Image.LANCZOS)


def blur(mask, radius, strength):
    return mask.filter(ImageFilter.GaussianBlur(radius)).point(lambda v: min(255, round(v * strength)))


def night(top, middle, bottom):
    ramp = Image.new("RGB", (1, SIDE))
    for y in range(SIDE):
        t = y / (SIDE - 1)
        a, b, u = (top, middle, t / 0.5) if t < 0.5 else (middle, bottom, (t - 0.5) / 0.5)
        ramp.putpixel((0, y), tuple(round(p + (q - p) * u) for p, q in zip(a, b)))
    return ramp.resize((SIDE, SIDE))


def light(image, mask, color):
    """Adds light, as a lamp does: it never covers what is behind."""
    return ImageChops.screen(image, Image.composite(Image.new("RGB", image.size, color), Image.new("RGB", image.size), mask))


def sign(ground, wide, near, body, core):
    tube = strokes(74)
    image = light(ground, blur(tube, 120, 1.5), wide)
    image = light(image, blur(tube, 46, 1.15), near)
    image = light(image, blur(tube, 16, 0.9), near)
    image.paste(Image.new("RGB", image.size, body), mask=tube)
    # The gas is brighter in the middle of the glass.
    image.paste(Image.new("RGB", image.size, core), mask=blur(strokes(34), 9, 1.25))
    return image


def main():
    sign(night((12, 46, 130), (5, 20, 66), (2, 6, 20)), (10, 82, 255), (18, 120, 255), (52, 184, 255), (240, 250, 255)).save(os.path.join(OUT, "icon.png"))
    sign(night((7, 26, 73), (4, 14, 42), (2, 5, 16)), (8, 66, 220), (18, 110, 245), (40, 174, 255), (234, 248, 255)).save(os.path.join(OUT, "icon-dark.png"))
    # iOS colours this one by itself: only light and shade.
    sign(Image.new("RGB", (SIDE, SIDE)), (70, 70, 70), (120, 120, 120), (205, 205, 205), (255, 255, 255)).convert("L").save(os.path.join(OUT, "icon-tinted.png"))
    size = {"idiom": "universal", "platform": "ios", "size": "1024x1024"}
    look = lambda name: {"appearances": [{"appearance": "luminosity", "value": name}]}
    images = [{"filename": "icon.png", **size}, {**look("dark"), "filename": "icon-dark.png", **size}, {**look("tinted"), "filename": "icon-tinted.png", **size}]
    with open(os.path.join(OUT, "Contents.json"), "w", newline="\n") as f:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, f, indent=2)
        f.write("\n")


if __name__ == "__main__":
    main()
