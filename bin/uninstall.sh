#!/bin/bash
set -euo pipefail
for LABEL in com.mac-cam.mediamtx com.mac-cam.web com.mac-cam.overlay com.mac-cam.sshtunnel com.mac-cam.cloudflared; do
  launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
  rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
done
echo "Stopped and removed."
