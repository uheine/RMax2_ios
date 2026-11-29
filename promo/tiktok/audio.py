"""Erzeugt den Soundtrack per Code: Synthwave-Beat mit Kick, Hi-Hat, Bass und Pad."""
import wave

import numpy as np

SR = 44100
BPM = 112


def _note(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def _env(n, attack, release):
    e = np.ones(n)
    a, r = int(attack * SR), int(release * SR)
    if a:
        e[:a] = np.linspace(0, 1, a)
    if r:
        e[-r:] *= np.linspace(1, 0, r)
    return e


def _add(buf, start, sig):
    i = int(start * SR)
    j = min(len(buf), i + len(sig))
    if i < len(buf):
        buf[i:j] += sig[: j - i]


def render(path, seconds):
    n = int(seconds * SR)
    mix = np.zeros(n)
    beat = 60 / BPM
    rng = np.random.default_rng(1)
    # Akkordfolge Am - F - C - G, je ein Takt
    chords = [[57, 60, 64], [53, 57, 60], [48, 52, 55], [55, 59, 62]]
    bars = int(seconds / (4 * beat)) + 1
    intro = 2 * beat          # erste zwei Schläge ohne Kick

    for bar in range(bars):
        t0 = bar * 4 * beat
        chord = chords[bar % 4]
        # Pad: leicht verstimmte Sägezähne, weich gefiltert
        ln = int(4 * beat * SR)
        tt = np.arange(ln) / SR
        pad = np.zeros(ln)
        for m in chord:
            for det in (-0.12, 0.12):
                f = _note(m + 12 + det)
                pad += 2 * ((tt * f) % 1.0) - 1
        k = 60
        pad = np.convolve(pad, np.ones(k) / k, mode="same")
        _add(mix, t0, 0.05 * pad * _env(ln, 0.3, 0.4))
        # Bass in Achteln
        for i in range(8):
            ls = int(beat / 2 * SR)
            tb = np.arange(ls) / SR
            f = _note(chord[0] - 12)
            sig = np.sign(np.sin(2 * np.pi * f * tb)) * 0.5 + np.sin(2 * np.pi * f * tb)
            sig = np.convolve(sig, np.ones(25) / 25, mode="same")
            _add(mix, t0 + i * beat / 2, 0.12 * sig * _env(ls, 0.005, 0.08))
        for i in range(4):
            tb = t0 + i * beat
            if tb >= intro:
                lk = int(0.35 * SR)
                tk = np.arange(lk) / SR
                freq = 50 + 110 * np.exp(-tk * 30)
                kick = np.sin(2 * np.pi * np.cumsum(freq) / SR) * np.exp(-tk * 9)
                _add(mix, tb, 0.55 * kick)
            for off in (0.5,):               # Hi-Hat auf den Offbeats
                lh = int(0.05 * SR)
                hat = rng.standard_normal(lh)
                hat = hat - np.convolve(hat, np.ones(4) / 4, mode="same")
                _add(mix, tb + off * beat, 0.08 * hat * np.exp(-np.arange(lh) / SR * 80))

    # Lead-Arpeggio ab dem Feature-Teil
    arp_start = 15.0
    step = beat / 4
    t = arp_start
    i = 0
    while t < seconds - 1.5:
        bar = int(t / (4 * beat))
        chord = chords[bar % 4]
        m = chord[i % 3] + 24
        ls = int(step * SR)
        ta = np.arange(ls) / SR
        sig = 2 * ((ta * _note(m)) % 1.0) - 1
        _add(mix, t, 0.035 * sig * _env(ls, 0.003, step * 0.6))
        t += step
        i += 1

    fade = int(1.5 * SR)
    mix[-fade:] *= np.linspace(1, 0, fade)
    mix[: int(0.05 * SR)] *= np.linspace(0, 1, int(0.05 * SR))
    mix = np.tanh(mix * 1.2) / np.tanh(1.2)
    mix *= 0.8 / max(1e-6, np.abs(mix).max())
    pcm = (mix * 32767).astype(np.int16)
    stereo = np.column_stack([pcm, pcm]).ravel()
    with wave.open(str(path), "wb") as w:
        w.setnchannels(2)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(stereo.tobytes())
