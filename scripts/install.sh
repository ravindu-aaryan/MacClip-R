#!/usr/bin/env bash
# Builds ClipVoice, quits a running copy, installs it to /Applications and starts it.
# Usage: scripts/install.sh
# Do not start the binary from Terminal: macOS would then give the permissions to Terminal.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="ClipVoice"
BUNDLE_ID="com.clipvoice.app"
SRC="$PROJECT_DIR/build/$APP_NAME.app"
DEST="/Applications/$APP_NAME.app"

die() {
    echo "error: $*" >&2
    exit 1
}

"$SCRIPT_DIR/build_app.sh"
[[ -d "$SRC" ]] || die "build did not produce $SRC"

echo "==> Quitting a running copy"
osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x "$APP_NAME" >/dev/null 2>&1 || break
    sleep 0.5
done
if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    pkill -x "$APP_NAME" || true
    sleep 1
fi

echo "==> Installing to $DEST"
# ditto keeps the code signature and extended attributes that cp -R can drop.
if ! { rm -rf "$DEST" && ditto "$SRC" "$DEST"; } 2>/dev/null; then
    die "could not write to $DEST. Run this once, then open ClipVoice: sudo ditto \"$SRC\" \"$DEST\""
fi

echo "==> Starting $APP_NAME"
open "$DEST"

cat <<EOF
Installed $DEST.
On first use, allow the permissions ClipVoice asks for (see README.md, "Permissions").
If a permission was granted to an older build, quit ClipVoice and open it again.
EOF
