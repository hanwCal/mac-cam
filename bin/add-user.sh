#!/bin/bash
# Adds a sign-in account for one more person, with its own password, and
# restarts the web front. While that person watches, the Mac's screen shows
# their name in the "CAMERA LIVE" banner.
#   bin/add-user.sh NAME
# The account is kept in config.env (not in git) as CAM_USER_<n> and
# CAM_PASS_<n>. To remove it, delete those two lines and run this:
#   launchctl kickstart -k gui/$(id -u)/com.mac-cam.web
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONF="$ROOT/config.env"

NAME="$(printf '%s' "${1:-}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
[ -n "$NAME" ] || { echo "Usage: bin/add-user.sh NAME"; exit 1; }
[ -f "$CONF" ] || { echo "config.env not found: run bin/install.sh first"; exit 1; }
case "$NAME" in
  *[\"\'\\\$\`]* | *[[:cntrl:]]*)
    echo "The name may not contain quotes, \\, \$, \` or control characters."; exit 1 ;;
esac
[ "${#NAME}" -le 40 ] || { echo "Keep the name to 40 characters or fewer."; exit 1; }

# User names match without regard to case, so each must differ in more than that.
if sed -n 's/^CAM_USER\(_[0-9]*\)\{0,1\}="\{0,1\}\([^"]*\)"\{0,1\}$/\2/p' "$CONF" |
   grep -qixF -- "$NAME"; then
  echo "There is already an account called $NAME."; exit 1
fi

N=2
while grep -q "^CAM_USER_$N=" "$CONF"; do N=$((N + 1)); done
PASS="$(openssl rand -hex 9)"
[ -z "$(tail -c 1 "$CONF")" ] || echo >> "$CONF"
printf 'CAM_USER_%d="%s"\nCAM_PASS_%d="%s"\n' "$N" "$NAME" "$N" "$PASS" >> "$CONF"
chmod 600 "$CONF"

if launchctl print "gui/$(id -u)/com.mac-cam.web" >/dev/null 2>&1; then
  launchctl kickstart -k "gui/$(id -u)/com.mac-cam.web"
  echo "Added $NAME and restarted the web front."
else
  echo "Added $NAME. Start the services with bin/install.sh."
fi
echo "User name: $NAME"
echo "Password:  $PASS   (CAM_PASS_$N in config.env)"
