"""Rendert das TikTok-Promo für RMax2Hub als Rohframes nach stdout.

Aufruf: python render.py [--frame SEK --png DATEI [--guides]] | ffmpeg ...
Alle Bilder entstehen hier per Code, einzige Ausnahme ist das App-Icon.
"""
import argparse
import math
import os
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from common import CYAN, GRAY, PINK, WHITE, clamp, ease, font, window, wrap
from hud import BG, MODES, PH, PW, glasses, phone

VW, VH, FPS = 1080, 1920, 30
DURATION = 26.0
# Sichere Zone (TikTok-UI): oben 150, unten 350, rechts 140 frei
SAFE_L, SAFE_R, SAFE_T, SAFE_B = 60, VW - 140, 150, VH - 350
CX = (SAFE_L + SAFE_R) // 2           # 500
HERE = os.path.dirname(os.path.abspath(__file__))
ICON = os.path.join(HERE, "../../RokidHub/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")

MODE_START, MODE_LEN = 3.0, 3.0
PANEL_Y = 380


def text_block(d, text, y, size, alpha, color=WHITE, weight="Bold",
               max_w=SAFE_R - SAFE_L, cx=CX, x=None, spacing=1.18):
    """Umbrochener Text, zentriert (oder linksbündig ab x). Gibt die Unterkante zurück."""
    if alpha <= 0:
        return y
    f = font(size, weight)
    a = int(255 * clamp(alpha))
    for line in wrap(text, f, max_w):
        lx = x if x is not None else cx - f.getlength(line) / 2
        d.text((lx, y), line, font=f, fill=color + (a,))
        y += int(size * spacing)
    return y


def faded(img, a):
    if a >= 1:
        return img
    img = img.copy()
    img.putalpha(img.getchannel("A").point(lambda v: int(v * a)))
    return img


def make_background():
    y = np.linspace(0, 1, VH)[:, None]
    x = np.linspace(0, 1, VW)[None, :]
    r = 10 + 12 * y + 8 * np.exp(-((x - 0.2) ** 2 + (y - 0.15) ** 2) * 8)
    g = 14 + 14 * y + 10 * np.exp(-((x - 0.2) ** 2 + (y - 0.15) ** 2) * 8)
    b = 34 + 50 * y + 40 * np.exp(-((x - 0.85) ** 2 + (y - 0.8) ** 2) * 6)
    arr = np.dstack([r + 0 * x, g + 0 * x, b + 0 * x]).clip(0, 255).astype(np.uint8)
    img = Image.fromarray(arr, "RGB")
    d = ImageDraw.Draw(img)
    for gy in range(0, VH, 60):
        for gx in range(30, VW, 60):
            d.point((gx, gy), fill=(50, 62, 100))
    return img


def make_icon(kind, s=118):
    img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([0, 0, s - 1, s - 1], 28, fill=(24, 34, 64, 255), outline=CYAN + (255,), width=3)
    c, lw = s / 2, 6
    if kind == "play":
        d.rounded_rectangle([c - 40, c - 28, c + 40, c + 28], 8, outline=WHITE, width=lw)
        d.polygon([(c - 12, c - 15), (c + 16, c), (c - 12, c + 15)], fill=PINK)
    elif kind == "camera":
        d.rounded_rectangle([c - 40, c - 22, c + 40, c + 30], 10, outline=WHITE, width=lw)
        d.rectangle([c - 16, c - 32, c + 16, c - 22], fill=WHITE)
        d.ellipse([c - 16, c - 12, c + 16, c + 20], outline=PINK, width=lw)
    elif kind == "watch":
        d.rectangle([c - 16, c - 44, c + 16, c + 44], fill=(80, 90, 130))
        d.rounded_rectangle([c - 28, c - 30, c + 28, c + 30], 12, fill=(24, 34, 64), outline=WHITE, width=lw)
        d.line([(c, c - 14), (c, c + 2), (c + 12, c + 10)], fill=PINK, width=5)
    elif kind == "info":
        d.ellipse([c - 36, c - 36, c + 36, c + 36], outline=WHITE, width=lw)
        d.line([(c, c - 22), (c, c + 2), (c + 18, c + 12)], fill=PINK, width=lw)
    elif kind == "lock":
        d.arc([c - 22, c - 42, c + 22, c + 4], 180, 360, fill=WHITE, width=lw)
        d.line([(c - 22, c - 20), (c - 22, c - 6)], fill=WHITE, width=lw)
        d.line([(c + 22, c - 20), (c + 22, c - 6)], fill=WHITE, width=lw)
        d.rounded_rectangle([c - 34, c - 8, c + 34, c + 38], 8, fill=WHITE)
        d.ellipse([c - 7, c + 6, c + 7, c + 20], fill=PINK)
    return img


FEATURES = [
    ("play", "Videos, auch in 3D", "Spatial Videos werden Side-by-Side"),
    ("camera", "Kamera und Lupe", "Filter, Standbild, Text übersetzen"),
    ("watch", "Schritt für Schritt", "Weiter per Sprache oder Apple Watch"),
    ("info", "Infos am Rand", "Uhrzeit, Wetter, Termin, Akku"),
    ("lock", "Kein Konto, kein Tracking", "Spracherkennung bleibt auf dem iPhone"),
]


def bezier(p0, p1, p2, p3, n=80):
    pts = []
    for i in range(n + 1):
        u = i / n
        pts.append(tuple((1 - u) ** 3 * a + 3 * (1 - u) ** 2 * u * b + 3 * (1 - u) * u ** 2 * c + u ** 3 * e
                         for a, b, c, e in zip(p0, p1, p2, p3)))
    return pts


class Video:
    def __init__(self):
        self.bg = make_background()
        self.icons = {k: make_icon(k) for k, _, _ in FEATURES}
        icon = Image.open(ICON).convert("RGBA").resize((250, 250), Image.LANCZOS)
        mask = Image.new("L", icon.size, 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, 249, 249], 56, fill=255)
        icon.putalpha(mask)
        self.icon = icon
        self.panel_bg = Image.new("RGB", (PW, PH), BG)
        self.frame_img = self._panel_frame()

    def _panel_frame(self):
        img = Image.new("RGBA", (PW + 80, PH + 80), (0, 0, 0, 0))
        g = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(g).rounded_rectangle([30, 30, PW + 50, PH + 50], 30, fill=CYAN + (60,))
        img.alpha_composite(g.filter(ImageFilter.GaussianBlur(22)))
        d = ImageDraw.Draw(img)
        x0, y0, x1, y1, k = 26, 26, PW + 54, PH + 54, 60
        for (ax, ay), (sx, sy) in [((x0, y0), (1, 1)), ((x1, y0), (-1, 1)), ((x0, y1), (1, -1)), ((x1, y1), (-1, -1))]:
            d.line([(ax, ay + sy * k), (ax, ay), (ax + sx * k, ay)], fill=CYAN + (255,), width=5)
        return img

    # ---------- Szenen ----------

    def hook(self, fr, d, t):
        h = window(t, 0.0, 3.0, 0.2)
        pop = 0.85 + 0.15 * ease(t / 0.3)
        text_block(d, "Das iPhone steuert.", 230, int(92 * pop), h, weight="Heavy")
        a2 = window(t, 0.45, 3.0, 0.2)
        text_block(d, "Die Brille zeigt.", 350, int(92 * pop), a2, color=CYAN, weight="Heavy")
        gl = glasses(620, glow=clamp((t - 1.0) / 0.4),
                     lens_text="Wo ist der nächste Bahnhof?" if t > 1.3 else None)
        gx, gy = CX - gl.width // 2, 560
        fr.alpha_composite(faded(gl, h), (gx, gy + int((1 - ease(t / 0.4)) * 60)))
        ph = phone(None, t, w=230)
        px, py = CX - ph.width // 2, 930
        fr.alpha_composite(faded(ph, h * ease((t - 0.3) / 0.4)), (px, py + int((1 - ease((t - 0.3) / 0.4)) * 80)))
        # USB-C-Kabel vom iPhone zum Bügel der Brille
        p = ease((t - 0.6) / 0.7)
        if p > 0:
            pts = bezier((CX, py + 40 + 471), (CX, py + 600), (40, 1420), (gx + 62, gy + 70))
            pts = pts[: max(2, int(len(pts) * p))]
            d.line(pts, fill=(150, 156, 190, int(255 * h)), width=10, joint="curve")
        text_block(d, "Ein Kabel, USB-C", 1460, 40, window(t, 1.2, 3.0), color=GRAY, weight="Semibold")

    def modes(self, fr, d, t):
        a_all = window(t, MODE_START, MODE_START + len(MODES) * MODE_LEN, 0.3)
        k = min(len(MODES) - 1, int((t - MODE_START) // MODE_LEN))
        lt = t - MODE_START - k * MODE_LEN
        fn, tab, head, detail = MODES[k]
        am = window(lt, 0.0, MODE_LEN, 0.22)
        # Brillen-Ansicht
        content = Image.blend(self.panel_bg, fn(lt), am).convert("RGBA")
        fr.alpha_composite(faded(self.frame_img, a_all), (CX - PW // 2 - 40, PANEL_Y - 40))
        fr.alpha_composite(faded(content, a_all), (CX - PW // 2, PANEL_Y))
        text_block(d, head, 175, 60, am * a_all)
        d.text((SAFE_L, PANEL_Y + PH + 22), "In der Brille", font=font(32, "Semibold"),
               fill=GRAY + (int(255 * a_all),))
        # iPhone links, Erklärung rechts
        ph = phone(k, lt, w=280)
        fr.alpha_composite(faded(ph, a_all), (SAFE_L - 40, 950))
        tx = SAFE_L + 330
        d.text((tx, 1060), "Auf dem iPhone", font=font(32, "Semibold"), fill=GRAY + (int(255 * a_all),))
        text_block(d, detail, 1120, 50, am * a_all, x=tx + (1 - ease(lt / 0.4)) * 40, max_w=SAFE_R - tx)

    def features(self, ov, t):
        for i, (icon, title, sub) in enumerate(FEATURES):
            t_in = 14.95 + i * 0.9
            a = window(t, t_in, 21.4, 0.3)
            if a <= 0:
                continue
            slide = (1 - ease((t - t_in) / 0.4)) * 120
            card = Image.new("RGBA", (SAFE_R - SAFE_L, 210), (0, 0, 0, 0))
            cd = ImageDraw.Draw(card)
            cd.rounded_rectangle([0, 0, card.width - 1, 209], 30, fill=(255, 255, 255, 18),
                                 outline=(255, 255, 255, 40), width=2)
            card.alpha_composite(self.icons[icon], (30, 46))
            cd.text((175, 44), title, font=font(50, "Bold"), fill=WHITE)
            cd.text((175, 112), sub, font=font(36, "Medium"), fill=CYAN)
            ov.alpha_composite(faded(card, a), (int(SAFE_L + slide), 230 + i * 250))

    def cta(self, fr, d, t):
        a = window(t, 21.25, DURATION + 1, 0.4)
        if a <= 0:
            return
        s = 0.9 + 0.1 * ease((t - 21.25) / 0.5)
        ic = self.icon.resize((int(250 * s), int(250 * s)), Image.LANCZOS)
        fr.alpha_composite(faded(ic, a), (CX - ic.width // 2, 200 + (250 - ic.height) // 2))
        y = text_block(d, "RMax2Hub", 490, 100, a, weight="Heavy")
        y = text_block(d, "Dein iPhone in der XR-Brille", y + 10, 58, a, color=CYAN)
        gl = glasses(720, glow=0.6 + 0.4 * math.sin((t - 21.25) * 2.5) ** 2,
                     lens_text="Untertitel, Prompter, Navi, 3D-Video")
        fr.alpha_composite(faded(gl, a), (CX - gl.width // 2, y + 70))
        y = text_block(d, "Für iOS 27. Getestet mit der Rokid Max 2, andere USB-C-Brillen sollten auch gehen.",
                       y + 450, 40, a, color=GRAY, weight="Medium", max_w=780)
        # Hinweis auf die Beta: Der Einladungslink wird nachgereicht.
        fp = font(50, "Bold")
        label = "Beta über TestFlight"
        w = fp.getlength(label)
        py = y + 30
        d.rounded_rectangle([CX - w / 2 - 40, py, CX + w / 2 + 40, py + 100], 50,
                            fill=(255, 255, 255, int(235 * a)))
        d.text((CX - w / 2, py + 22), label, font=fp, fill=(20, 20, 40, int(255 * a)))
        text_block(d, "Einladungslink folgt", py + 125, 40, a, color=CYAN, weight="Semibold")
        text_block(d, "Keine offizielle App von Rokid.", 1510, 32, a, color=GRAY, weight="Regular")

    def frame(self, t):
        fr = self.bg.convert("RGBA")
        ov = Image.new("RGBA", fr.size, (0, 0, 0, 0))
        d = ImageDraw.Draw(ov)
        if t < 3.1:
            self.hook(fr, d, t)
        if MODE_START - 0.1 < t < MODE_START + len(MODES) * MODE_LEN + 0.1:
            self.modes(fr, d, t)
        self.features(ov, t)
        self.cta(fr, d, t)
        fr.alpha_composite(ov)
        return fr.convert("RGB")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--frame", type=float, help="nur einen Zeitpunkt (Sekunden) rendern")
    ap.add_argument("--png", help="Ziel-PNG für --frame")
    ap.add_argument("--guides", action="store_true", help="Safe-Zones einzeichnen")
    args = ap.parse_args()
    v = Video()
    if args.frame is not None:
        img = v.frame(args.frame)
        if args.guides:
            g = ImageDraw.Draw(img)
            g.rectangle([0, 0, VW, SAFE_T], outline=(255, 0, 0), width=3)
            g.rectangle([0, SAFE_B, VW, VH], outline=(255, 0, 0), width=3)
            g.rectangle([SAFE_R, 0, VW, VH], outline=(255, 0, 0), width=3)
        img.save(args.png)
        return
    out = sys.stdout.buffer
    n = int(DURATION * FPS)
    for i in range(n):
        out.write(v.frame(i / FPS).tobytes())
        if i % 60 == 0:
            print(f"Frame {i}/{n}", file=sys.stderr)


if __name__ == "__main__":
    main()
