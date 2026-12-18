#!/bin/bash
# Publishes the camera page at https://<hostname> through a Cloudflare Tunnel.
# Usage: bin/tunnel-setup.sh cam.example.com
#
# BEFORE running this, protect the hostname with Cloudflare Access (see
# README, "Outside access"). Without Access the page is open to anyone who
# has the address.
set -euo pipefail
HOST="${1:?usage: bin/tunnel-setup.sh cam.example.com}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="mac-cam"
LABEL="com.mac-cam.cloudflared"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
CF="$(command -v cloudflared)"

# 1. Sign in (opens the browser; pick the domain). Skipped if already done.
[ -f "$HOME/.cloudflared/cert.pem" ] || "$CF" tunnel login

# 2. Create the tunnel once.
"$CF" tunnel list --output json | grep -q "\"name\": *\"$NAME\"" || "$CF" tunnel create "$NAME"
ID="$("$CF" tunnel list --output json | python3 -c "import json,sys;print([t['id'] for t in json.load(sys.stdin) if t['name']=='$NAME'][0])")"

# 3. Local config (not in git).
cat > "$ROOT/cloudflared/config.yml" <<CFG
tunnel: $ID
credentials-file: $HOME/.cloudflared/$ID.json
ingress:
  - hostname: $HOST
    service: http://127.0.0.1:8888
  - service: http_status:404
CFG

# 4. Point the hostname at the tunnel.
"$CF" tunnel route dns "$NAME" "$HOST"

# 5. Keep the tunnel running for the logged-in user.
mkdir -p "$ROOT/logs"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$CF</string><string>tunnel</string><string>--config</string><string>$ROOT/cloudflared/config.yml</string><string>run</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$ROOT/logs/cloudflared.log</string>
  <key>StandardErrorPath</key><string>$ROOT/logs/cloudflared.log</string>
</dict>
</plist>
PL
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Tunnel running. Open https://$HOST/cam/ on your phone."
