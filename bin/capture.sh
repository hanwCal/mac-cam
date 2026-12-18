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

exec ffmpeg -hide_banner -loglevel warning \
  -f avfoundation -framerate "$FPS" -video_size "$SIZE" -i "${CAMERA}:none" \
  -c:v h264_videotoolbox -realtime 1 -b:v "$BITRATE" -g "$FPS" -bf 0 \
  -pix_fmt yuv420p -an \
  -f rtsp -rtsp_transport tcp \
  "rtsp://127.0.0.1:${RTSP_PORT:-8554}/${MTX_PATH:-cam}"
