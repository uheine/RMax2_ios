#!/usr/bin/env bash
# Rendert promo/tiktok/out/rmax2hub-tiktok.mp4 reproduzierbar neu.
# Voraussetzungen: python3.13 (oder neuer mit NumPy-Wheels) und ffmpeg mit libx264.
set -euo pipefail
cd "$(dirname "$0")"

PY="${PYTHON:-python3.13}"
if [ ! -x .venv/bin/python ]; then
  "$PY" -m venv .venv
  .venv/bin/pip install -q -r requirements.txt
fi

mkdir -p out
.venv/bin/python -c "import audio, render; audio.render('out/music.wav', render.DURATION)"
.venv/bin/python render.py | ffmpeg -y -loglevel error -stats \
  -f rawvideo -pix_fmt rgb24 -s 1080x1920 -r 30 -i - \
  -i out/music.wav \
  -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -profile:v high -movflags +faststart \
  -c:a aac -b:a 160k -shortest \
  out/rmax2hub-tiktok.mp4
.venv/bin/python render.py --frame 1.2 --png out/vorschau.png
echo "Fertig: out/rmax2hub-tiktok.mp4"
