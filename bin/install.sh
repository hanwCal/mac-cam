#!/bin/bash
# Installs the login services that run mac-cam for the logged-in user:
#   com.mac-cam.mediamtx  video server (this Mac only)
#   com.mac-cam.web       sign-in page, viewer page, port 8888
#   com.mac-cam.overlay   "CAMERA LIVE" frame on every screen, and chimes
# Safe to run again after changing settings.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
AGENTS="$HOME/Library/LaunchAgents"
MEDIAMTX="$(command -v mediamtx)" || { echo "mediamtx not found: brew install mediamtx"; exit 1; }
command -v ffmpeg >/dev/null || { echo "ffmpeg not found: brew install ffmpeg"; exit 1; }
BREW_BIN="$(dirname "$(command -v ffmpeg)")"

mkdir -p "$ROOT/logs" "$ROOT/run" "$AGENTS"

# Viewer login. Created once, kept in config.env (not in git).
touch "$ROOT/config.env"; chmod 600 "$ROOT/config.env"
grep -q '^CAM_USER=' "$ROOT/config.env" || echo 'CAM_USER="viewer"' >> "$ROOT/config.env"
grep -q '^CAM_PASS=' "$ROOT/config.env" || echo "CAM_PASS=\"$(openssl rand -hex 9)\"" >> "$ROOT/config.env"
grep -q '^CAM_SECRET=' "$ROOT/config.env" || echo "CAM_SECRET=\"$(openssl rand -hex 32)\"" >> "$ROOT/config.env"

# Screen overlay binary.
swiftc -swift-version 5 -O "$ROOT/overlay/main.swift" -o "$ROOT/run/mac-cam-overlay"

# agent <label> <log name> <program> [args...]
agent() {
  local label="$1" log="$2"; shift 2
  local plist="$AGENTS/$label.plist" args=""
  for a in "$@"; do args="$args<string>$a</string>"; done
  cat > "$plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array>$args</array>
  <key>WorkingDirectory</key><string>$ROOT</string>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>$BREW_BIN:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$ROOT/logs/$log.log</string>
  <key>StandardErrorPath</key><string>$ROOT/logs/$log.log</string>
</dict>
</plist>
PL
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  launchctl bootstrap "gui/$(id -u)" "$plist"
}

# setting <name> <default>: a value from config.env.
setting() {
  local v
  v="$(sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}\$/\1/p" "$ROOT/config.env" | tail -1)"
  echo "${v:-$2}"
}
OPACITY="$(setting OVERLAY_OPACITY 1)"
case "$OPACITY" in *[!0-9.%]*) echo "OVERLAY_OPACITY must be a number such as 0.36 or 36%"; exit 1 ;; esac
VOLUME="$(setting SOUND_VOLUME 0.5)"
case "$VOLUME" in *[!0-9.%]*) echo "SOUND_VOLUME must be a number such as 0.5 or 50% (0 for no sound)"; exit 1 ;; esac

agent com.mac-cam.mediamtx mediamtx "$MEDIAMTX" "$ROOT/mediamtx.yml"
agent com.mac-cam.web      web      /usr/bin/python3 "$ROOT/web/server.py"
agent com.mac-cam.overlay  overlay  "$ROOT/run/mac-cam-overlay" cam "$ROOT/run/viewers.json" "$OPACITY" "$VOLUME"
rm -f "$ROOT/run/mediamtx.yml"

CAM_PATH="$(setting CAM_PATH cam)"
echo "Started."
echo "On this Mac:       http://127.0.0.1:8888/$CAM_PATH/"
echo "On the same Wi-Fi: http://$(scutil --get LocalHostName).local:8888/$CAM_PATH/"
echo "User names and passwords are in $ROOT/config.env"
echo "Give someone their own sign-in (their name shows on screen): bin/add-user.sh NAME"
echo "The first time the camera opens, macOS asks for camera access: click Allow."
