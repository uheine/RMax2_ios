"""Karten für das Sammelvideo "3 Apps für die Rokid Max 2".

Nutzt Hintergrund, Schrift und Farben aus ../tiktok/intro.py, damit Intro,
Kapitelkarten und Abschluss wie ein Video aussehen.

  python guide.py --part intro   > frames.rgb   Intro, alle drei Apps hervorgehoben
  python guide.py --part k1      > frames.rgb   Kapitelkarte 1 (k2, k3 entsprechend)
  python guide.py --part outro   > frames.rgb   Abschluss mit Bezugsquellen
  python guide.py --part k1 --wav k1.wav        Ton zur Karte
  python guide.py --part outro --frame 3 --png x.png
"""
import argparse
import math
import os
import sys
import wave

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "../tiktok"))
import intro  # noqa: E402
from intro import CX, FPS, GRAY, INK, SR, VH, VW, WHITE, clamp, ease, font, wrap  # noqa: E402

WS = os.path.expanduser("~/XCode_Workspace")
ICONS = {
    "hub": os.path.join(HERE, "../../RokidHub/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"),
    "mumo": os.path.join(WS, "RMax2MoMoViewer/RokidScreen/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png"),
    "3d": os.path.join(WS, "RMax2-3D/RokidSBS3DViewer/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png"),
}
COLORS = {key: col for key, _, _, col in intro.APPS}

CHAPTERS = {
    "k1": ("hub", "1 von 3", "RMax2Hub", "iPhone",
           "Untertitel, Teleprompter, Assistent und Navigation in der Brille."),
    "k2": ("mumo", "2 von 3", "MuMoViewer", "Mac",
           "Bis zu zwei Mac-Monitore, die im Raum stehen bleiben."),
    "k3": ("3d", "3 von 3", "RMax2 3D", "Mac",
           "Mac-Spiele als 3D-Bild für die Brille."),
}
OUTRO = [
    ("hub", "RMax2Hub", "Beta über TestFlight, Link folgt"),
    ("mumo", "MuMoViewer", "github.com/uheine/rokid-mumoviewer"),
    ("3d", "RMax2 3D", "github.com/uheine/RMax2-3D"),
]
DURATIONS = {"intro": intro.DURATION, "k1": 3.5, "k2": 3.5, "k3": 3.5, "outro": 6.0}
FADE = 0.35


def _chips_all(d, t, app):
    """Wie intro.app_chips, aber im Sammelvideo sind alle drei Apps hervorgehoben."""
    # app_chips hebt die Karte mit key == app hervor; alle Schlüssel auf "all" setzen.
    saved = intro.APPS
    intro.APPS = [("all",) + e[1:] for e in saved]
    try:
        _orig_chips(d, t, "all")
    finally:
        intro.APPS = saved


_orig_chips = intro.app_chips
intro.app_chips = lambda d, t, app: _chips_all(d, t, app) if app == "all" else _orig_chips(d, t, app)

_icon_cache = {}


def icon(key, size):
    k = (key, size)
    if k not in _icon_cache:
        im = Image.open(ICONS[key]).convert("RGBA").resize((size, size), Image.LANCZOS)
        mask = Image.new("L", (size, size), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, size - 1, size - 1], int(size * 0.22), fill=255)
        im.putalpha(Image.composite(im.getchannel("A"), mask, mask))
        _icon_cache[k] = im
    return _icon_cache[k]


def centered(d, text, y, f, col, a, max_w=820, spacing=1.2):
    size = f.size
    for ln in wrap(text, f, max_w):
        w = f.getlength(ln)
        d.text((CX - w / 2 + 3, y + 4), ln, font=f, fill=INK + (int(200 * a),))
        d.text((CX - w / 2, y), ln, font=f, fill=col + (int(255 * a),))
        y += int(size * spacing)
    return y


def fade_edges(fr, t, dur):
    k = clamp(min(t, dur - t) / FADE)
    if k >= 1:
        return fr
    return Image.blend(Image.new("RGBA", fr.size, (0, 0, 0, 255)), fr, k)


def chapter(t, part, bg):
    key, num, name, dev, line = CHAPTERS[part]
    col = COLORS[key]
    dur = DURATIONS[part]
    fr = bg.copy().convert("RGBA")
    ov = Image.new("RGBA", fr.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    a0, a1, a2, a3 = (ease((t - s) / 0.45) for s in (0.1, 0.3, 0.55, 0.9))
    centered(d, num, 430 + (1 - a0) * 30, font(46, "Semibold"), GRAY, a0)
    ic = icon(key, 300)
    glow = 0.5 + 0.5 * math.sin(t * 2.4)
    y_ic = int(540 + (1 - a1) * 40)
    d.rounded_rectangle([CX - 175, y_ic - 25, CX + 175, y_ic + 325], 90,
                        fill=col + (int((30 + 30 * glow) * a1),))
    fr.alpha_composite(ov)
    ov = Image.new("RGBA", fr.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    ic_a = ic.copy()
    ic_a.putalpha(ic.getchannel("A").point(lambda v: int(v * a1)))
    fr.alpha_composite(ic_a, (CX - 150, y_ic))
    centered(d, name, 920 + (1 - a2) * 30, font(96, "Heavy"), WHITE, a2)
    fd = font(40, "Bold")
    cw = fd.getlength(dev) + 70
    yy = 1050 + (1 - a2) * 30
    d.rounded_rectangle([CX - cw / 2, yy, CX + cw / 2, yy + 70], 35, fill=col + (int(235 * a2),))
    d.text((CX - fd.getlength(dev) / 2, yy + 12), dev, font=fd, fill=INK + (int(255 * a2),))
    centered(d, line, 1190 + (1 - a3) * 30, font(54, "Semibold"), WHITE, a3, max_w=800)
    fr.alpha_composite(ov)
    return fade_edges(fr, t, dur).convert("RGB")


def outro(t, bg):
    dur = DURATIONS["outro"]
    fr = bg.copy().convert("RGBA")
    ov = Image.new("RGBA", fr.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov)
    a = ease((t - 0.1) / 0.45)
    centered(d, "So bekommst du die Apps", 380 + (1 - a) * 30, font(62, "Heavy"), WHITE, a)
    rows = []
    for i, (key, name, info) in enumerate(OUTRO):
        ai = ease((t - 0.6 - i * 0.35) / 0.45)
        y = 560 + i * 230 + (1 - ai) * 40
        col = COLORS[key]
        d.rounded_rectangle([90, y - 20, 910, y + 170], 36, fill=col + (int(28 * ai),),
                            outline=col + (int(200 * ai),), width=4)
        d.text((310, y + 22), name, font=font(54, "Bold"), fill=WHITE + (int(255 * ai),))
        d.text((310, y + 96), info, font=font(32, "Medium"), fill=col + (int(255 * ai),))
        rows.append((key, ai, int(y)))
    an = ease((t - 2.0) / 0.5)
    centered(d, "Keine offiziellen Apps von Rokid.", 1300, font(38, "Medium"), GRAY, an)
    fr.alpha_composite(ov)
    for key, ai, y in rows:
        ic = icon(key, 150)
        ic_a = ic.copy()
        ic_a.putalpha(ic.getchannel("A").point(lambda v, ai=ai: int(v * ai)))
        fr.alpha_composite(ic_a, (130, y))
    return fade_edges(fr, t, dur).convert("RGB")


def frame(t, part, bg):
    if part == "intro":
        return intro.frame(t, "all", bg)
    if part == "outro":
        return outro(t, bg)
    return chapter(t, part, bg)


def write_wav(path, part):
    """Flächenklang wie im Intro, mit einem Klick beim Einblenden."""
    if part == "intro":
        intro.write_wav(path)
        return
    dur = DURATIONS[part]
    n = int(dur * SR)
    tt = np.arange(n) / SR
    chord = (146.83, 220.0, 261.63, 329.63, 440.0) if part != "outro" else (130.81, 196.0, 246.94, 329.63, 392.0)
    sig = sum(np.sin(2 * np.pi * f0 * tt + 0.3 * np.sin(2 * np.pi * 0.2 * tt)) for f0 in chord) / 5
    env = np.minimum(1, tt / 0.4) * np.minimum(1, (dur - tt) / 0.6)
    sig = sig * 0.18 * env
    k = np.arange(int(0.25 * SR))
    blip = np.sin(2 * np.pi * 880 * k / SR) * np.exp(-k / (0.04 * SR)) * 0.12
    i = int(0.3 * SR)
    sig[i:i + len(k)] += blip
    pcm = (np.clip(np.stack([sig, sig], 1), -1, 1) * 32767).astype("<i2")
    with wave.open(path, "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm.tobytes())


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--part", required=True, choices=list(DURATIONS))
    ap.add_argument("--frame", type=float)
    ap.add_argument("--png")
    ap.add_argument("--wav")
    args = ap.parse_args()
    if args.wav:
        write_wav(args.wav, args.part)
        return
    bg = intro.background()
    if args.frame is not None:
        frame(args.frame, args.part, bg).save(args.png)
        return
    out = sys.stdout.buffer
    for i in range(int(DURATIONS[args.part] * FPS)):
        out.write(frame(i / FPS, args.part, bg).tobytes())


if __name__ == "__main__":
    main()
