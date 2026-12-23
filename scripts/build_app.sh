#!/usr/bin/env bash
# Builds ClipVoice in release mode and assembles build/ClipVoice.app.
# Usage: scripts/build_app.sh
# Environment: CODESIGN_IDENTITY  optional signing identity name (see README.md)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
APP_NAME="ClipVoice"
APP_DIR="$PROJECT_DIR/build/$APP_NAME.app"

die() {
    echo "error: $*" >&2
    exit 1
}

warn() {
    echo "warning: $*" >&2
}

check_macos() {
    [[ "$(uname -s)" == "Darwin" ]] || die "ClipVoice builds only on macOS 26 or later."
    local version major
    version="$(sw_vers -productVersion)"
    major="${version%%.*}"
    if (( major < 26 )); then
        die "macOS 26 or later is required. This Mac runs macOS $version."
    fi
}

check_swift() {
    command -v swift >/dev/null 2>&1 || die "Swift was not found. Install Xcode 26 or later from the App Store, open it once, then run: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"

    local line version major minor
    line="$(swift --version 2>/dev/null | head -n 1 || true)"
    version="$(printf '%s\n' "$line" | sed -n 's/.*[Vv]ersion \([0-9][0-9]*\)\.\([0-9][0-9]*\).*/\1.\2/p')"
    [[ -n "$version" ]] || die "Could not read the Swift version from: $line"

    major="${version%%.*}"
    minor="${version#*.}"
    if (( major < 6 || (major == 6 && minor < 2) )); then
        die "Swift 6.2 or later is required. Found Swift $version. Update Xcode."
    fi
}

print_certificate_help() {
    cat >&2 <<'EOF'

To keep macOS permissions across rebuilds, create a local signing certificate once:
  1. Open Keychain Access (Applications > Utilities).
  2. Menu: Keychain Access > Certificate Assistant > Create a Certificate...
  3. Name: ClipVoice Dev
     Identity Type: Self Signed Root
     Certificate Type: Code Signing
  4. Click Create, then Done. Keep it in the login keychain.
  5. Double-click "ClipVoice Dev", open Trust, set "When using this certificate"
     to "Always Trust", and close the window (enter your password when asked).
  6. Run this script again.
EOF
}

# Prints the identity name to sign with. Prints "-" for ad-hoc signing.
choose_identity() {
    if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
        printf '%s\n' "$CODESIGN_IDENTITY"
        return
    fi

    local apple
    apple="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' \
        | head -n 1 || true)"
    if [[ -n "$apple" ]]; then
        printf '%s\n' "$apple"
        return
    fi

    if security find-certificate -c "ClipVoice Dev" >/dev/null 2>&1; then
        printf '%s\n' "ClipVoice Dev"
        return
    fi

    printf '%s\n' "-"
}

sign_app() {
    local identity
    identity="$(choose_identity)"

    if [[ "$identity" == "-" ]]; then
        warn "no signing identity found. Using ad-hoc signing."
        warn "macOS will forget ClipVoice's permissions after every rebuild."
        print_certificate_help
        codesign --force --sign - --timestamp=none "$APP_DIR"
    else
        echo "==> Signing with: $identity"
        # No secure timestamp: only notarization needs it, and it would make offline builds fail to sign.
        if ! codesign --force --sign "$identity" --timestamp=none "$APP_DIR"; then
            warn "signing with \"$identity\" failed. Falling back to ad-hoc signing."
            warn "macOS will forget ClipVoice's permissions after every rebuild."
            print_certificate_help
            codesign --force --sign - --timestamp=none "$APP_DIR"
        fi
    fi

    codesign --verify --strict "$APP_DIR" || die "the signed app failed verification"
}

check_macos
check_swift

echo "==> Building release binary (this can take a few minutes the first time)"
(cd "$PROJECT_DIR" && swift build -c release)
BIN_DIR="$(cd "$PROJECT_DIR" && swift build -c release --show-bin-path)"
BINARY="$BIN_DIR/$APP_NAME"
[[ -x "$BINARY" ]] || die "release binary not found at: $BINARY"

echo "==> Assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BINARY" "$APP_DIR/Contents/MacOS/$APP_NAME"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
plutil -lint "$APP_DIR/Contents/Info.plist" >/dev/null || die "Info.plist is not valid"

# SwiftPM resource bundles (none today, but copied if a target adds resources).
shopt -s nullglob
for bundle in "$BIN_DIR"/*.bundle; do
    cp -R "$bundle" "$APP_DIR/Contents/Resources/"
done
shopt -u nullglob

ICON_FILE="$PROJECT_DIR/Resources/AppIcon.icns"
ICONSET_DIR="$PROJECT_DIR/Resources/AppIcon.iconset"
if [[ -f "$ICON_FILE" ]]; then
    cp "$ICON_FILE" "$APP_DIR/Contents/Resources/AppIcon.icns"
elif [[ -d "$ICONSET_DIR" ]]; then
    iconutil -c icns "$ICONSET_DIR" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
else
    echo "note: no icon found (Resources/AppIcon.icns or Resources/AppIcon.iconset); using the generic icon"
fi

sign_app

echo "==> Built: $APP_DIR"
