#!/usr/bin/env bash
# Rendert out/rokid-3-apps-guide.mp4: Intro, je Kapitelkarte + Hauptteil der drei Apps, Abschluss.
# Voraussetzungen: python3.13, ffmpeg mit libx264, die Hauptteile aus den tiktok/out-Ordnern.
set -euo pipefail
cd "$(dirname "$0")"
WS="$HOME/XCode_Workspace"
PY="${PYTHON:-python3.13}"
if [ ! -x .venv/bin/python ]; then
  "$PY" -m venv .venv
  .venv/bin/pip install -q -r requirements.txt
fi
mkdir -p out
ENC=(-c:v libx264 -preset slow -crf 18 -pix_fmt yuv420p -profile:v high -c:a aac -b:a 160k -ar 44100 -ac 2)
for p in intro k1 k2 k3 outro; do
  .venv/bin/python guide.py --part "$p" --wav "out/$p.wav"
  .venv/bin/python guide.py --part "$p" | ffmpeg -y -loglevel error -stats \
    -f rawvideo -pix_fmt rgb24 -s 1080x1920 -r 30 -i - -i "out/$p.wav" \
    "${ENC[@]}" -shortest "out/$p.mp4"
done
HUB="../tiktok/out/hauptteil.mp4"
MUMO="$WS/RMax2MoMoViewer/promo/tiktok/out/hauptteil.mp4"
D3="$WS/RMax2-3D/promo/tiktok/out/hauptteil.mp4"
ffmpeg -y -loglevel error -stats \
  -i out/intro.mp4 -i out/k1.mp4 -i "$HUB" -i out/k2.mp4 -i "$MUMO" -i out/k3.mp4 -i "$D3" -i out/outro.mp4 \
  -filter_complex "$(for i in 0 1 2 3 4 5 6 7; do printf '[%d:v]fps=30,setsar=1[v%d];[%d:a]aresample=44100[a%d];' $i $i $i $i; done)\
[v0][a0][v1][a1][v2][a2][v3][a3][v4][a4][v5][a5][v6][a6][v7][a7]concat=n=8:v=1:a=1[v][a]" \
  -map "[v]" -map "[a]" "${ENC[@]}" -movflags +faststart out/rokid-3-apps-guide.mp4
echo "Fertig: out/rokid-3-apps-guide.mp4"
