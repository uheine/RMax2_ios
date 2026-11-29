"""Bildinhalte: Brillen-Ansicht je Modus, iPhone-Fernbedienung und Brille.

Alles wird per Code gezeichnet. Die Brillen-Ansicht ist fast schwarz,
so wie sie in einer Display-Brille wirkt (Schwarz = durchsichtig).
"""
import math

from PIL import Image, ImageDraw, ImageFilter

from common import CYAN, DIM, GRAY, GREEN, PINK, WHITE, clamp, ease, font, mix, wrap

PW, PH = 880, 495
BG = (6, 8, 18)


def _base():
    img = Image.new("RGB", (PW, PH), BG)
    return img, ImageDraw.Draw(img)


def _chip(d, x, y, text, color=CYAN, dot=None):
    f = font(30, "Semibold")
    w = f.getlength(text)
    off = 30 if dot else 0
    d.rounded_rectangle([x, y, x + w + 40 + off, y + 50], 25, outline=color, width=2)
    if dot:
        d.ellipse([x + 20, y + 18, x + 34, y + 32], fill=dot)
    d.text((x + 20 + off, y + 8), text, font=f, fill=color)


# ---------- Modi in der Brille (lt = Sekunden seit Modusbeginn) ----------

def translate(lt):
    img, d = _base()
    live = mix(PINK, 0.55 + 0.45 * math.sin(lt * 6), BG)
    _chip(d, 40, 36, "Live  EN → DE", dot=live)
    src = "Where is the next train station?"
    n = int(len(src) * clamp(lt / 1.1))
    d.text((40, 150), src[:n], font=font(40, "Medium"), fill=GRAY)
    a = clamp((lt - 1.05) / 0.35)
    y = 230
    for line in wrap("Wo ist der nächste Bahnhof?", font(70, "Bold"), PW - 80):
        d.text((40, y + (1 - a) * 20), line, font=font(70, "Bold"), fill=mix(WHITE, a, BG))
        y += 84
    return img


PROMPT = ("Guten Morgen und danke, dass ihr da seid. Heute zeige ich euch, "
          "wie meine Brille zum zweiten Bildschirm wird.")


def prompter(lt):
    img, d = _base()
    f = font(56, "Bold")
    lines = wrap(PROMPT, f, PW - 80)
    words_read = lt * 3.4
    lh, top = 74, 140
    # Position jedes Worts bestimmen, aktuelle Zeile bleibt oben im Blick
    idx, cur_line = 0, 0
    for li, line in enumerate(lines):
        if idx + len(line.split()) > words_read:
            cur_line = li
            break
        idx += len(line.split())
    else:
        cur_line = len(lines) - 1
    scroll = max(0, cur_line - 1) * lh
    idx = 0
    for li, line in enumerate(lines):
        y = top + li * lh - scroll
        x = 40
        for w in line.split():
            col = DIM if idx < int(words_read) else (CYAN if idx == int(words_read) else WHITE)
            if -lh < y < PH:
                d.text((x, y), w, font=f, fill=col)
            x += f.getlength(w + " ")
            idx += 1
    d.rectangle([0, 0, PW, 110], fill=BG)
    mic = mix(GREEN, 0.5 + 0.5 * math.sin(lt * 7), BG)
    _chip(d, 40, 36, "Folgt der Stimme", color=GREEN, dot=mic)
    return img


def assistant(lt):
    img, d = _base()
    _chip(d, 40, 36, "Assistent", dot=CYAN)
    q = "Wie lange kocht ein weiches Ei?"
    fq = font(40, "Medium")
    d.text((40, 140), q[: int(len(q) * clamp(lt / 0.9))], font=fq, fill=GRAY)
    if lt < 1.2:                                   # hört zu: Pegelbalken
        for i in range(9):
            hgt = 12 + 30 * abs(math.sin(lt * 9 + i * 0.8))
            x = 40 + i * 22
            d.rounded_rectangle([x, 300 - hgt, x + 10, 300 + hgt], 5, fill=CYAN)
        return img
    ans = "Etwa sechs Minuten, wenn es direkt aus dem Kühlschrank kommt."
    fa = font(58, "Bold")
    shown = ans[: int(len(ans) * clamp((lt - 1.2) / 1.2))]
    y = 220
    for line in wrap(shown, fa, PW - 80):
        d.text((40, y), line, font=fa, fill=WHITE)
        y += 72
    return img


def navigation(lt):
    img, d = _base()
    p = ease(lt / 0.6)
    # Abbiegepfeil: hoch, dann nach rechts
    d.line([(150, 420), (150, 420 - 200 * p)], fill=CYAN, width=34)
    if p > 0.95:
        q = ease((lt - 0.55) / 0.4)
        d.line([(150, 220), (150 + 120 * q, 220)], fill=CYAN, width=34)
        d.ellipse([133, 203, 167, 237], fill=CYAN)
        hx = 150 + 120 * q
        d.polygon([(hx, 180), (hx + 60, 220), (hx, 260)], fill=CYAN)
    dist = int(200 - 60 * clamp((lt - 0.8) / 2.0))
    dist -= dist % 10
    d.text((380, 120), f"{dist} m", font=font(110, "Heavy"), fill=WHITE)
    d.text((384, 255), "rechts abbiegen", font=font(54, "Bold"), fill=WHITE)
    d.text((384, 330), "Hauptstraße", font=font(40, "Medium"), fill=GRAY)
    d.text((384, 400), "Ankunft 14:32 · 1,2 km", font=font(34, "Medium"), fill=DIM)
    return img


MODES = [
    # (Funktion, Tab-Name, Überschrift, Text neben dem iPhone)
    (translate, "Translate", "Untertitel live, auf Wunsch übersetzt",
     "Spracherkennung und Übersetzung laufen auf dem iPhone."),
    (prompter, "Prompter", "Ein Teleprompter, der dir zuhört",
     "Er scrollt so weit, wie du gesprochen hast."),
    (assistant, "Assistent", "Frag einfach. Die Antwort steht im Bild.",
     "Freihändig, mit Apple Intelligence auf dem Gerät."),
    (navigation, "Navi", "Abbiegen, ohne aufs Handy zu schauen",
     "Auf Wunsch liest die App die Hinweise vor."),
]


# ---------- iPhone ----------

def phone(mode, lt, w=300):
    """iPhone mit der Fernbedienungs-Ansicht. mode = Index in MODES oder None."""
    h = int(w * 2.05)
    s = w / 300
    img = Image.new("RGBA", (w + 80, h + 80), (0, 0, 0, 0))
    sh = Image.new("RGBA", img.size, (0, 0, 0, 0))
    ImageDraw.Draw(sh).rounded_rectangle([40, 52, w + 40, h + 52], int(48 * s), fill=(0, 0, 0, 160))
    img.alpha_composite(sh.filter(ImageFilter.GaussianBlur(20)))
    d = ImageDraw.Draw(img)
    d.rounded_rectangle([40, 40, w + 40, h + 40], int(48 * s), fill=(28, 30, 44, 255),
                        outline=(110, 115, 150, 255), width=3)
    m = int(10 * s)
    d.rounded_rectangle([40 + m, 40 + m, w + 40 - m, h + 40 - m], int(40 * s), fill=(12, 14, 26, 255))
    cx = 40 + w // 2
    d.rounded_rectangle([cx - 46 * s, 40 + 22 * s, cx + 46 * s, 40 + 48 * s], int(13 * s), fill=(0, 0, 0, 255))
    y = 40 + 72 * s
    d.ellipse([60 * s + 20, y + 6 * s, 72 * s + 20, y + 18 * s], fill=GREEN)
    d.text((80 * s + 20, y), "Brille verbunden", font=font(int(19 * s), "Medium"), fill=GRAY)
    if mode is None:
        return img
    _, tab, _, _ = MODES[mode]
    ft = font(int(36 * s), "Bold")
    d.text((cx - ft.getlength(tab) / 2, y + 50 * s), tab, font=ft, fill=WHITE)
    # großer Knopf mit pulsierendem Ring
    by, r = 40 + h * 0.5, 62 * s
    pulse = 0.5 + 0.5 * math.sin(lt * 5)
    rr = r + 12 * s + 10 * s * pulse
    d.ellipse([cx - rr, by - rr, cx + rr, by + rr], outline=CYAN + (int(90 + 100 * pulse),), width=3)
    d.ellipse([cx - r, by - r, cx + r, by + r], fill=CYAN + (255,))
    ic = (12, 14, 26, 255)
    if mode == 3:
        d.polygon([(cx - 22 * s, by + 26 * s), (cx, by - 30 * s), (cx + 22 * s, by + 26 * s), (cx, by + 12 * s)], fill=ic)
    else:                                               # Mikrofon
        d.rounded_rectangle([cx - 13 * s, by - 32 * s, cx + 13 * s, by + 8 * s], int(13 * s), fill=ic)
        d.arc([cx - 24 * s, by - 18 * s, cx + 24 * s, by + 22 * s], 0, 180, fill=ic, width=int(5 * s))
        d.line([(cx, by + 22 * s), (cx, by + 34 * s)], fill=ic, width=int(5 * s))
    # Tab-Leiste
    ty = 40 + h - 92 * s
    d.line([(40 + m, ty - 14 * s), (w + 40 - m, ty - 14 * s)], fill=(50, 54, 80, 255), width=2)
    fs = font(int(17 * s), "Semibold")
    for i, (_, name, _, _) in enumerate(MODES):
        tx = 40 + m + (w - 2 * m) * (i + 0.5) / len(MODES)
        col = CYAN if i == mode else (110, 115, 150)
        d.ellipse([tx - 9 * s, ty, tx + 9 * s, ty + 18 * s], fill=col + (255,) if i == mode else None,
                  outline=col + (255,), width=2)
        d.text((tx - fs.getlength(name) / 2, ty + 26 * s), name, font=fs, fill=col + (255,))
    return img


# ---------- Brille ----------

def glasses(w=620, glow=1.0, lens_text=None):
    """Seitliche Frontansicht einer Display-Brille."""
    h = int(w * 0.36)
    img = Image.new("RGBA", (w + 120, h + 120), (0, 0, 0, 0))
    ox, oy = 60, 60
    if glow > 0:
        g = Image.new("RGBA", img.size, (0, 0, 0, 0))
        ImageDraw.Draw(g).ellipse([ox, oy - 20, ox + w, oy + h + 20], fill=CYAN + (int(70 * glow),))
        img.alpha_composite(g.filter(ImageFilter.GaussianBlur(40)))
    d = ImageDraw.Draw(img)
    lw = int(w * 0.40)
    bar = int(w * 0.035)
    d.rounded_rectangle([ox, oy, ox + w, oy + bar * 2], bar, fill=(30, 32, 46, 255))
    for i in range(2):
        x0 = ox + int(w * 0.06) + i * (w - 2 * int(w * 0.06) - lw)
        d.rounded_rectangle([x0, oy + bar, x0 + lw, oy + h], int(h * 0.3), fill=(14, 22, 40, 235),
                            outline=(70, 80, 110, 255), width=4)
        d.rounded_rectangle([x0 + lw * 0.12, oy + bar + h * 0.18, x0 + lw * 0.88, oy + h * 0.72],
                            8, outline=CYAN + (int(160 * glow),), width=2)
        if lens_text:
            f = font(max(12, int(w * 0.03)), "Semibold")
            ty = oy + bar + h * 0.24
            for line in wrap(lens_text, f, lw * 0.68):
                d.text((x0 + lw * 0.16, ty), line, font=f, fill=WHITE + (int(230 * glow),))
                ty += f.size * 1.25
    cx = ox + w // 2
    d.arc([cx - w * 0.06, oy + h * 0.25, cx + w * 0.06, oy + h * 0.6], 180, 360, fill=(70, 80, 110, 255), width=6)
    return img
