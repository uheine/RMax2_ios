#!/usr/bin/env bash
# Rendert promo/tiktok/out/rmax2hub-tiktok.mp4 reproduzierbar neu (Intro + Hauptteil).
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
  out/hauptteil.mp4
# Gemeinsames Intro (9 s) vor das Hauptvideo setzen.
.venv/bin/python intro.py --app hub --wav out/intro.wav
.venv/bin/python intro.py --app hub | ffmpeg -y -loglevel error -stats \
  -f rawvideo -pix_fmt rgb24 -s 1080x1920 -r 30 -i - -i out/intro.wav \
  -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -profile:v high \
  -c:a aac -b:a 160k -shortest out/intro.mp4
ffmpeg -y -loglevel error -i out/intro.mp4 -i out/hauptteil.mp4 \
  -filter_complex "[0:v][0:a][1:v][1:a]concat=n=2:v=1:a=1[v][a]" -map "[v]" -map "[a]" \
  -c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -profile:v high -movflags +faststart \
  -c:a aac -b:a 160k out/rmax2hub-tiktok.mp4
.venv/bin/python render.py --frame 1.2 --png out/vorschau.png
echo "Fertig: out/rmax2hub-tiktok.mp4"
