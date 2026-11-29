"""Gemeinsames Intro für die drei Promovideos (RMax2Hub, Rokid MuMoViewer, RMax2 3D).

Vier Zeilen erscheinen nacheinander, ältere werden dunkler. Zum Schluss stehen
die drei Apps nebeneinander, die App des jeweiligen Videos ist hervorgehoben.

  python intro.py --app mumo > frames.rgb      Rohbilder 1080x1920 RGB, 30 fps
  python intro.py --app mumo --wav intro.wav   Ton zum Intro
  python intro.py --app mumo --frame 8 --png x.png
"""
import argparse
import math
import sys
import wave

import numpy as np
from PIL import Image, ImageDraw, ImageFont

VW, VH, FPS = 1080, 1920, 30
SAFE_L, SAFE_R, SAFE_T, SAFE_B = 60, VW - 140, 150, VH - 350
CX = (SAFE_L + SAFE_R) // 2
DURATION = 9.0
SR = 44100

WHITE = (245, 246, 255)
GRAY = (150, 160, 190)
INK = (8, 10, 20)
FONT = "/System/Library/Fonts/SFNS.ttf"

LINES = [
    (0.3, "Ich habe jetzt die Rokid\u00a0Max\u00a02."),
    (2.1, "Aber mir fehlen Funktionen."),
    (3.9, "Also habe ich drei Apps gebaut."),
    (5.7, "Damit nutze ich die Brille so, wie ich mir das vorgestellt habe."),
]
APPS_AT = 6.9
APPS = [
    ("hub", "RMax2Hub", "iPhone", (90, 230, 255)),
    ("mumo", "MuMoViewer", "Mac", (94, 234, 196)),
    ("3d", "RMax2 3D", "Mac", (255, 90, 170)),
]

_fc = {}


def font(size, weight="Bold"):
    key = (size, weight)
    if key not in _fc:
        f = ImageFont.truetype(FONT, size)
        try:
            f.set_variation_by_name(weight)
        except (OSError, ValueError):
            pass
        _fc[key] = f
    return _fc[key]


def clamp(x, a=0.0, b=1.0):
    return max(a, min(b, x))


def ease(x):
    x = clamp(x)
    return 1 - (1 - x) ** 3


def wrap(text, f, max_w):
    out, cur = [], ""
    for w in text.split(" "):
        t = (cur + " " + w).strip()
        if f.getlength(t) <= max_w:
            cur = t
        else:
            out.append(cur)
            cur = w
    if cur:
        out.append(cur)
    return out


def background():
    y = np.linspace(0, 1, VH)[:, None]
    x = np.linspace(-1, 1, VW)[None, :]
    glow = np.exp(-((x * 0.9) ** 2 + ((y - 0.32) * 2.2) ** 2))
    top, bot = np.array([10, 12, 24]), np.array([18, 16, 52])
    img = top + (bot - top) * y[..., None] + glow[..., None] * np.array([18, 30, 60])
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB")


def glasses(d, cy, a, t):
    """Einfache Brille als Linienzeichnung, die Gläser glimmen leicht."""
    col = WHITE + (int(220 * a),)
    w, h, gap = 250, 170, 60
    pulse = 0.5 + 0.5 * math.sin(t * 2.2)
    for sx in (-1, 1):
        x0 = CX + sx * (gap / 2) - (w if sx < 0 else 0)
        box = [x0, cy - h / 2, x0 + w, cy + h / 2]
        d.rounded_rectangle(box, 70, fill=(90, 230, 255, int((25 + 25 * pulse) * a)),
                            outline=col, width=9)
    d.arc([CX - gap / 2 - 4, cy - 50, CX + gap / 2 + 4, cy + 10], 200, 340, fill=col, width=9)
    d.line([CX - gap / 2 - w, cy - 40, CX - gap / 2 - w - 90, cy - 60], fill=col, width=9)
    d.line([CX + gap / 2 + w, cy - 40, CX + gap / 2 + w + 90, cy - 60], fill=col, width=9)


def text_lines(d, t):
    f = font(58, "Bold")
    y = 560
    shown = [(t0, s) for t0, s in LINES if t >= t0]
    for i, (t0, s) in enumerate(shown):
        a = ease((t - t0) / 0.45)
        newest = i == len(shown) - 1
        # Ältere Zeilen treten zurück, sobald die nächste kommt.
        nxt = LINES[i + 1][0] if i + 1 < len(LINES) else 99
        dim = 1 - 0.55 * ease((t - nxt) / 0.4)
        col = tuple(int(c * dim + g * (1 - dim)) for c, g in zip(WHITE, GRAY))
        rise = int((1 - a) * 30)
        for ln in wrap(s, f, SAFE_R - SAFE_L - 40):
            w = f.getlength(ln)
            d.text((CX - w / 2 + 3, y + rise + 4), ln, font=f, fill=INK + (int(200 * a),))
            d.text((CX - w / 2, y + rise), ln, font=f, fill=col + (int(255 * a),))
            y += 70
        y += 34 if not newest else 0


def app_chips(d, t, app):
    if t < APPS_AT:
        return
    cw, ch, gap = 270, 150, 25
    x0 = CX - (3 * cw + 2 * gap) / 2
    y = 1150
    for i, (key, name, dev, col) in enumerate(APPS):
        a = ease((t - APPS_AT - i * 0.18) / 0.4)
        if a <= 0:
            continue
        me = key == app
        x = x0 + i * (cw + gap)
        yy = y + (1 - a) * 40
        fill = col + (int((235 if me else 40) * a),)
        d.rounded_rectangle([x, yy, x + cw, yy + ch], 28, fill=fill,
                            outline=col + (int(255 * a),), width=4)
        tc = INK if me else WHITE
        fn, fd = font(40, "Bold"), font(32, "Medium")
        d.text((x + cw / 2 - fn.getlength(name) / 2, yy + 32), name, font=fn, fill=tc + (int(255 * a),))
        d.text((x + cw / 2 - fd.getlength(dev) / 2, yy + 88), dev, font=fd,
               fill=(INK if me else GRAY) + (int(255 * a),))


def frame(t, app, bg):
    fr = bg.copy().convert("RGBA")
    ov = Image.new("RGBA", fr.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    glasses(d, 380, ease(t / 0.6), t)
    text_lines(d, t)
    app_chips(d, t, app)
    out = DURATION - t
    fr.alpha_composite(ov)
    if out < 0.35:  # kurze Abblende in das Hauptvideo
        k = clamp(out / 0.35)
        fr = Image.blend(Image.new("RGBA", fr.size, (0, 0, 0, 255)), fr, k)
    return fr.convert("RGB")


def write_wav(path):
    """Ruhiger Flächenklang (Dm9) mit einem leisen Klick pro Textzeile."""
    n = int(DURATION * SR)
    tt = np.arange(n) / SR
    sig = np.zeros(n)
    for f0 in (146.83, 220.0, 261.63, 329.63, 440.0):
        sig += np.sin(2 * np.pi * f0 * tt + 0.3 * np.sin(2 * np.pi * 0.2 * tt)) / 5
    env = np.minimum(1, tt / 1.2) * np.minimum(1, (DURATION - tt) / 0.5)
    sig *= 0.18 * env
    for t0, _ in LINES + [(APPS_AT, "")]:
        i = int(t0 * SR)
        k = np.arange(int(0.25 * SR))
        blip = np.sin(2 * np.pi * 880 * k / SR) * np.exp(-k / (0.04 * SR)) * 0.12
        sig[i:i + len(k)] += blip[: n - i]
    st = np.stack([sig, sig], 1)
    pcm = (np.clip(st, -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--app", required=True, choices=[a[0] for a in APPS])
    ap.add_argument("--frame", type=float)
    ap.add_argument("--png")
    ap.add_argument("--wav")
    args = ap.parse_args()
    if args.wav:
        write_wav(args.wav)
        return
    bg = background()
    if args.frame is not None:
        frame(args.frame, args.app, bg).save(args.png)
        return
    out = sys.stdout.buffer
    for i in range(int(DURATION * FPS)):
        out.write(frame(i / FPS, args.app, bg).tobytes())


if __name__ == "__main__":
    main()
