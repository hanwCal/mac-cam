#!/bin/bash
# Publishes the camera page through a server you own, over an SSH reverse
# tunnel. The server's web server (Caddy, nginx) adds HTTPS and forwards
# /cam* to the tunnel port. See README, "Outside access".
#
# Usage: bin/ssh-tunnel-setup.sh <ssh-host> [remote-port]
#   <ssh-host>     a Host from ~/.ssh/config, with key login (no passphrase prompt)
#   [remote-port]  port on the server's 127.0.0.1 (default 18888)
set -euo pipefail
HOST="${1:?usage: bin/ssh-tunnel-setup.sh <ssh-host> [remote-port]}"
RPORT="${2:-18888}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="com.mac-cam.sshtunnel"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

mkdir -p "$ROOT/logs"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>/usr/bin/ssh</string><string>-N</string>
    <string>-o</string><string>BatchMode=yes</string>
    <string>-o</string><string>ExitOnForwardFailure=yes</string>
    <string>-o</string><string>ServerAliveInterval=30</string>
    <string>-o</string><string>ServerAliveCountMax=3</string>
    <string>-R</string><string>127.0.0.1:$RPORT:127.0.0.1:8888</string>
    <string>$HOST</string>
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>15</integer>
  <key>StandardOutPath</key><string>$ROOT/logs/sshtunnel.log</string>
  <key>StandardErrorPath</key><string>$ROOT/logs/sshtunnel.log</string>
</dict>
</plist>
PL
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Tunnel service started: $HOST 127.0.0.1:$RPORT -> this Mac's camera page."
