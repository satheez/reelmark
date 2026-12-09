#!/bin/bash
# Builds Reelmark.app from the Swift package.
#
#   ./build.sh            build into ./build/Reelmark.app
#   ./build.sh --run      build, then open the app
#   ./build.sh --install  build, copy to /Applications, then open it
#   ./build.sh --zip      build, then make ../dist/Reelmark-<version>-mac.zip for a release
#
# REELMARK_VERSION=1.2.0 sets the version shown in the app (default: the one in Resources/Info.plist).
#
# Signing: uses SIGN_IDENTITY if set, otherwise a self-made "Reelmark Local" certificate,
# which the script creates in your login keychain the first time. This keeps the
# Screen Recording permission across rebuilds. See the Signing section below.

set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Reelmark"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

# REELMARK_UNIVERSAL=1 builds one app for both Apple silicon and Intel Macs (used for releases).
ARCH_FLAGS=()
if [[ "${REELMARK_UNIVERSAL:-}" == "1" ]]; then ARCH_FLAGS=(--arch arm64 --arch x86_64); fi

echo "→ Compiling (release)…"
swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR="$(swift build -c release ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)"

echo "→ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp -X Resources/Info.plist "$APP/Contents/Info.plist"   # -X: don't copy download/quarantine attributes
if [[ -n "${REELMARK_VERSION:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $REELMARK_VERSION" "$APP/Contents/Info.plist"
fi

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

# ---- Signing ----------------------------------------------------------------
# macOS ties Screen Recording and Microphone permission to the app's signing identity.
# Ad-hoc signing gives the app a new identity on every build, so macOS forgets the permission
# (the switch in System Settings stays on, but no longer applies). A self-made certificate keeps
# the identity stable, so permission is granted once and survives rebuilds.
#
# Order: SIGN_IDENTITY if set → "Reelmark Local" certificate (created automatically the first time) → ad-hoc.
LOCAL_CERT="Reelmark Local"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)"

# SHA-1 of the first code-signing identity with this name. Includes identities macOS calls
# "not trusted": a self-made certificate never is, but it signs fine. Using the hash also avoids
# "ambiguous identity" errors when the certificate was created twice.
identity_hash() {
    security find-identity -p codesigning 2>/dev/null \
        | awk -v name="\"$1\"" 'index($0, name) { print $2; exit }'
}

create_local_cert() {
    echo "→ Creating a local signing certificate \"$LOCAL_CERT\" (one time only)"
    echo "  If macOS asks whether codesign may use the key, choose Always Allow."
    local tmp
    tmp="$(mktemp -d)"
    cat > "$tmp/cert.cnf" <<'EOF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Reelmark Local
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF
    # /usr/bin/openssl is macOS's own LibreSSL, whose .p12 files the keychain can import.
    /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.cnf" \
        -keyout "$tmp/key.pem" -out "$tmp/cert.pem" >/dev/null 2>&1 &&
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
        -name "$LOCAL_CERT" -out "$tmp/identity.p12" -passout pass:reelmark >/dev/null 2>&1 &&
    security import "$tmp/identity.p12" -P reelmark -T /usr/bin/codesign >/dev/null
    local status=$?
    rm -rf "$tmp"
    return $status
}

sign_with() {
    codesign --force --options runtime --timestamp=none \
        --entitlements Resources/Reelmark.entitlements --sign "$1" "$APP" || return 1
    # A revoked or expired certificate still signs, but macOS then treats the app as malware.
    # ("Not trusted" is expected for a self-made certificate and is fine.)
    local check
    if ! check="$(codesign --verify --strict "$APP" 2>&1)"; then
        if grep -qE "REVOKED|EXPIRED" <<<"$check"; then
            echo "  ⚠️  $check"
            return 1
        fi
    fi
}

sign_adhoc() {
    echo "→ Signing ad-hoc"
    codesign --force --entitlements Resources/Reelmark.entitlements --sign - "$APP"
}

IDENTITY="${SIGN_IDENTITY:-}"
LABEL="$IDENTITY"
if [[ -z "$IDENTITY" ]]; then
    LABEL="$LOCAL_CERT"
    IDENTITY="$(identity_hash "$LOCAL_CERT")"
    if [[ -z "$IDENTITY" ]]; then
        create_local_cert || echo "  ⚠️  Couldn't create the certificate. See \"Keep permissions across rebuilds\" in the README."
        IDENTITY="$(identity_hash "$LOCAL_CERT")"
    fi
fi

ADHOC=0
if [[ -n "$IDENTITY" && "$IDENTITY" != "-" ]]; then
    echo "→ Signing with: $LABEL"
    if ! sign_with "$IDENTITY"; then
        echo "  ⚠️  That certificate can't be used."
        sign_adhoc
        ADHOC=1
    fi
else
    sign_adhoc
    ADHOC=1
fi

# Compare the signing identity with the previous build. If it changed, the permission macOS
# remembers belongs to the old identity, so clear it and let macOS ask once more.
REQUIREMENT="$(codesign -d -r- "$APP" 2>&1 | sed -n 's/^designated => //p')"
STAMP="$BUILD_DIR/.signing-requirement"
IDENTITY_CHANGED=0
if [[ "$REQUIREMENT" != "$(cat "$STAMP" 2>/dev/null || true)" ]]; then
    IDENTITY_CHANGED=1
    printf '%s' "$REQUIREMENT" > "$STAMP"
fi

reset_permissions_if_needed() {
    [[ $IDENTITY_CHANGED == 1 ]] || return 0
    tccutil reset ScreenCapture "$BUNDLE_ID" >/dev/null 2>&1 || true
    tccutil reset Microphone "$BUNDLE_ID" >/dev/null 2>&1 || true
    tccutil reset Camera "$BUNDLE_ID" >/dev/null 2>&1 || true
    tccutil reset ListenEvent "$BUNDLE_ID" >/dev/null 2>&1 || true
    if [[ $ADHOC == 1 ]]; then
        echo "  Signed ad-hoc, so macOS will ask for Screen Recording again after every build."
    else
        echo "  Signing identity changed: macOS will ask for Screen Recording once more."
        echo "  After that, rebuilds keep the permission."
    fi
}

echo "✓ Built $APP"
if [[ $ADHOC == 1 ]]; then
    echo "  ⚠️  Ad-hoc signed: permissions won't survive rebuilds."
else
    echo "  Signed as \"$LABEL\": permissions survive rebuilds."
fi

case "${1:-}" in
    --run)
        reset_permissions_if_needed
        open "$APP"
        ;;
    --install)
        echo "→ Installing to /Applications"
        osascript -e "quit app \"$APP_NAME\"" >/dev/null 2>&1 || true
        reset_permissions_if_needed
        rm -rf "/Applications/$APP_NAME.app"
        ditto --noextattr "$APP" "/Applications/$APP_NAME.app"
        open "/Applications/$APP_NAME.app"
        echo "✓ Installed /Applications/$APP_NAME.app"
        ;;
    --zip)
        VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
        mkdir -p ../dist
        ZIP="../dist/$APP_NAME-$VERSION-mac.zip"
        rm -f "$ZIP"
        ditto -c -k --keepParent "$APP" "$ZIP"
        echo "✓ Packaged $ZIP"
        ;;
esac
