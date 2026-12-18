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

mkdir -p "$ROOT/logs" "$ROOT/run" "$HOME/Library/LaunchAgents"

# Viewer login. Created once, kept in config.env (not in git).
touch "$ROOT/config.env"; chmod 600 "$ROOT/config.env"
grep -q '^CAM_USER=' "$ROOT/config.env" || echo 'CAM_USER="viewer"' >> "$ROOT/config.env"
grep -q '^CAM_PASS=' "$ROOT/config.env" || echo "CAM_PASS=\"$(openssl rand -hex 9)\"" >> "$ROOT/config.env"
# shellcheck disable=SC1091
source "$ROOT/config.env"

# Runtime config = mediamtx.yml + login rules.
{
  cat "$ROOT/mediamtx.yml"
  cat <<AUTH

authMethod: internal
authInternalUsers:
  # This Mac itself: ffmpeg publishes, the overlay reads status.
  # Watching is NOT allowed here without the password, because viewers who
  # come through a tunnel also arrive from 127.0.0.1.
  - user: any
    pass:
    ips: ["127.0.0.1", "::1"]
    permissions:
      - action: publish
      - action: api
  # Every viewer must sign in and can only watch.
  - user: "$CAM_USER"
    pass: "$CAM_PASS"
    ips: []
    permissions:
      - action: read
        path: cam
AUTH
} > "$ROOT/run/mediamtx.yml"
chmod 600 "$ROOT/run/mediamtx.yml"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$MEDIAMTX</string><string>$ROOT/run/mediamtx.yml</string></array>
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

# Screen overlay: a red frame and banner on every screen while the camera is on.
OLABEL="com.mac-cam.overlay"
OPLIST="$HOME/Library/LaunchAgents/$OLABEL.plist"
swiftc -swift-version 5 -O "$ROOT/overlay/main.swift" -o "$ROOT/run/mac-cam-overlay"
cat > "$OPLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$OLABEL</string>
  <key>ProgramArguments</key>
  <array><string>$ROOT/run/mac-cam-overlay</string><string>cam</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$ROOT/logs/overlay.log</string>
  <key>StandardErrorPath</key><string>$ROOT/logs/overlay.log</string>
</dict>
</plist>
PL
launchctl bootout "gui/$(id -u)/$OLABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$OPLIST"
echo "Started."
echo "On this Mac:      http://127.0.0.1:8888/cam/"
echo "On the same Wi-Fi: http://$(scutil --get LocalHostName).local:8888/cam/"
echo "User name and password are in $ROOT/config.env"
echo "The first time the camera opens, macOS asks for camera access: click Allow."
