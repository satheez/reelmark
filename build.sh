#!/bin/bash
# Builds Reelmark.app from the Swift package.
#
#   ./build.sh            build into ./build/Reelmark.app
#   ./build.sh --run      build, then open the app
#   ./build.sh --install  build, copy to /Applications, then open it
#
# Signing: uses SIGN_IDENTITY if set, otherwise the first "Apple Development" or
# "Developer ID Application" certificate in your keychain, otherwise ad-hoc.
# With ad-hoc signing macOS forgets the Screen Recording permission after every rebuild.

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Reelmark"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

echo "→ Compiling (release)…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "→ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp -X Resources/Info.plist "$APP/Contents/Info.plist"   # -X: don't copy download/quarantine attributes

echo "→ Making the app icon"
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z $double $double Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONSET"

# Strip extended attributes (quarantine flags from the downloaded zip, Finder info)
# so nothing in the bundle looks like it came from the internet.
xattr -cr "$APP"

# Signing identity, in order of preference:
#   1. SIGN_IDENTITY if you set it
#   2. A self-made "Reelmark Local" certificate (see README): free, and keeps permissions across rebuilds
#   3. An Apple Development / Developer ID certificate
#   4. Ad-hoc (macOS asks for Screen Recording permission again after every rebuild)
IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-certificate -c "Reelmark Local" >/dev/null 2>&1; then
    IDENTITY="Reelmark Local"
fi
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | awk -F'"' '/Apple Development|Developer ID Application/ { print $2; exit }')"
fi

sign_adhoc() {
    echo "→ Signing ad-hoc"
    echo "  (macOS will ask for Screen Recording permission again after each rebuild)"
    codesign --force --entitlements Resources/Reelmark.entitlements --sign - "$APP"
}

if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
    echo "→ Signing with: $IDENTITY"
    # codesign signs happily with a revoked certificate; only verification notices.
    # macOS treats apps signed with a revoked certificate as malware, so check before installing.
    if codesign --force --options runtime --timestamp=none \
            --entitlements Resources/Reelmark.entitlements --sign "$IDENTITY" "$APP" \
       && codesign --verify --strict "$APP" 2>/dev/null; then
        :
    else
        echo "  ⚠️  That certificate can't be used (it may be revoked or expired)."
        echo "     See \"Keep permissions across rebuilds\" in the README for a free fix."
        sign_adhoc
    fi
else
    sign_adhoc
fi

codesign --verify --strict --verbose=1 "$APP"
echo "✓ Built $APP"

case "${1:-}" in
    --run)
        open "$APP"
        ;;
    --install)
        echo "→ Installing to /Applications"
        osascript -e "quit app \"$APP_NAME\"" >/dev/null 2>&1 || true
        rm -rf "/Applications/$APP_NAME.app"
        ditto --noextattr "$APP" "/Applications/$APP_NAME.app"
        open "/Applications/$APP_NAME.app"
        echo "✓ Installed /Applications/$APP_NAME.app"
        ;;
esac
