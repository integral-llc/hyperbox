#!/usr/bin/env bash
# Installs a Hyperbox made by `just pack` on another Mac: the app, and the profile with its mail,
# settings and sign-ins.
#   bash install.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
app="${HYPERBOX_APPLICATIONS:-/Applications}/Hyperbox.app"
home="$HOME/.hyperbox"

[ "$(uname -m)" = "$(cat "$here/arch")" ] || { echo "This Hyperbox is for $(cat "$here/arch") Macs." >&2; exit 1; }
for path in "$app" "$home"; do
  [ ! -e "$path" ] || { echo "$path exists. Move it away, then run this again." >&2; exit 1; }
done

ditto "$here/Hyperbox.app" "$app"
# A pack that came through AirDrop or a browser is quarantined, and the app is not notarized.
xattr -dr com.apple.quarantine "$app" 2>/dev/null || true
codesign --verify --deep --strict "$app"
ditto "$here/profile" "$home"
chmod 700 "$home"
echo "Installed. Open Hyperbox, then delete the pack: it holds your passwords."
