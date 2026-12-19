#!/bin/bash
# Started by MediaMTX when the first viewer opens the page, stopped a few
# seconds after the last one leaves. Reads the camera and publishes H.264
# to the local MediaMTX server.
set -euo pipefail
cd "$(dirname "$0")/.."

# Optional local settings (not in git). See config.env.example.
if [ -f config.env ]; then
  # shellcheck disable=SC1091
  source config.env
fi

CAMERA="${CAMERA:-Logitech BRIO}"
SIZE="${SIZE:-1280x720}"
FPS="${FPS:-30}"
BITRATE="${BITRATE:-2500k}"

# ffmpeg can hang while opening the camera and then ignore MediaMTX's stop
# signal. It keeps the camera busy, so every later start hangs too and the
# camera stays dark until someone kills it. So run ffmpeg as a child and
# kill it if it has not quit 3 s after being told to stop.
ffmpeg -nostdin -hide_banner -loglevel warning \
  -f avfoundation -framerate "$FPS" -video_size "$SIZE" -i "${CAMERA}:none" \
  -c:v h264_videotoolbox -realtime 1 -b:v "$BITRATE" -g "$FPS" -bf 0 \
  -pix_fmt yuv420p -an \
  -f rtsp -rtsp_transport tcp \
  "rtsp://127.0.0.1:${RTSP_PORT:-8554}/${MTX_PATH:-cam}" &
pid=$!
stop() {
  kill -TERM "$pid" 2>/dev/null || true
  for _ in 1 2 3 4 5 6; do
    kill -0 "$pid" 2>/dev/null || exit 0
    sleep 0.5
  done
  echo "capture.sh: ffmpeg did not stop, killing it" >&2
  kill -KILL "$pid" 2>/dev/null || true
  exit 0
}
trap stop INT TERM
status=0
wait "$pid" || status=$?
exit "$status"
