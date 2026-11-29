"""Gemeinsame Konstanten und Zeichenhilfen für das RMax2Hub-Promo."""
from PIL import ImageFont

CYAN = (90, 230, 255)
PINK = (255, 90, 170)
GREEN = (80, 220, 130)
WHITE = (245, 246, 255)
GRAY = (160, 168, 200)
DIM = (80, 88, 120)

FONT = "/System/Library/Fonts/SFNS.ttf"
MONO = "/System/Library/Fonts/SFNSMono.ttf"
_fcache = {}


def font(size, weight="Bold", path=FONT):
    key = (size, weight, path)
    if key not in _fcache:
        f = ImageFont.truetype(path, size)
        try:
            f.set_variation_by_name(weight)
        except (OSError, ValueError):
            pass
        _fcache[key] = f
    return _fcache[key]


def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def ease(x):
    x = clamp(x)
    return 1 - (1 - x) ** 3


def window(t, t_in, t_out, fade=0.25):
    """Sichtbarkeit 0..1 für ein Element von t_in bis t_out."""
    return clamp((t - t_in) / fade) * clamp((t_out - t) / fade)


def mix(color, a, bg):
    """Farbe mit Deckkraft a über einfarbigem Hintergrund bg (für RGB-Bilder)."""
    a = clamp(a)
    return tuple(int(b + (c - b) * a) for c, b in zip(color, bg))


def wrap(text, f, max_w):
    words, lines, cur = text.split(), [], ""
    for w in words:
        test = (cur + " " + w).strip()
        if f.getlength(test) <= max_w or not cur:
            cur = test
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines
