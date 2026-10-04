#!/usr/bin/env bash
# End-to-end rebuild: video → sound events → soundtrack → mux → verify.
#   ./build.sh            (Android-style phone frame)
#   DEVICE=iphone ./build.sh
set -euo pipefail
cd "$(dirname "$0")"
FF=node_modules/ffmpeg-static/ffmpeg
DEVICE=${DEVICE:-android}
mkdir -p out
node render.mjs --workers "${WORKERS:-8}" --device "$DEVICE" --out out/examsaver-promo-silent.mp4
EVENTS=src/events.json node stills.mjs out/.tmp 0.25 0 >/dev/null && rm -rf out/.tmp   # export event times
python3 audio.py src/events.json out/audio
for pair in "mix:examsaver-promo" "effects-only:examsaver-promo-effects-only"; do
  a=${pair%%:*}; o=${pair##*:}
  $FF -loglevel error -y -i out/examsaver-promo-silent.mp4 -i "out/audio/$a.wav" -map 0:v:0 -map 1:a:0 \
      -c:v copy -c:a aac -b:a 256k -ar 48000 -ac 2 -movflags +faststart "out/$o.mp4"
done
python3 verify.py out/examsaver-promo-silent.mp4 out/verify sheet 0.6 1.9 3.3 3.8 5.9 8.8 9.85 11.0 12.9 14.9 15.8 16.4 17.9 18.9 19.9 22.0 23.8 24.9 25.8 26.2 27.8 29.98
echo "done → out/"
