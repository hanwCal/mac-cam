#!/bin/bash
# Installs the LaunchAgent that keeps MediaMTX running for the logged-in user.
# Safe to run again after changing settings.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.mac-cam.mediamtx"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
MEDIAMTX="$(command -v mediamtx)"
command -v ffmpeg >/dev/null || { echo "ffmpeg not found: brew install ffmpeg"; exit 1; }
BREW_BIN="$(dirname "$(command -v ffmpeg)")"

mkdir -p "$ROOT/logs" "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$MEDIAMTX</string><string>$ROOT/mediamtx.yml</string></array>
  <key>WorkingDirectory</key><string>$ROOT</string>
  <key>EnvironmentVariables</key>
  <dict><key>PATH</key><string>$BREW_BIN:/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$ROOT/logs/mediamtx.log</string>
  <key>StandardErrorPath</key><string>$ROOT/logs/mediamtx.log</string>
</dict>
</plist>
PL

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Started. Local page: http://127.0.0.1:8888/cam/"
echo "The first time the camera opens, macOS asks for camera access: click Allow."
