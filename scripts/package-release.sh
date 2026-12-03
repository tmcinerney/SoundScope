#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

VERSION="${1:-0.2.0}"
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
OUT_DIR="build/release-$VERSION"
STAGE_DIR="$OUT_DIR/dmg-stage"
DMG_PATH="$OUT_DIR/SoundScope-$VERSION-macOS.dmg"

echo "==> Building SoundScope.app ($VERSION)"
./build-app.sh release

echo "==> Building SoundScopeSend.component ($VERSION)"
./Plugin/AU/build-plugin.sh

if [[ "$SIGN_IDENTITY" != "-" ]]; then
    echo "==> Signing with Developer ID: $SIGN_IDENTITY (hardened runtime)"
    codesign --force --deep --options runtime --timestamp \
        --entitlements SoundScope.entitlements \
        --sign "$SIGN_IDENTITY" build/SoundScope.app
    codesign --verify --deep --strict --verbose=2 build/SoundScope.app

    codesign --force --deep --options runtime --timestamp \
        --sign "$SIGN_IDENTITY" build/SoundScopeSend.component
    codesign --verify --deep --strict --verbose=2 build/SoundScopeSend.component
else
    echo "==> Using ad-hoc signature (set CODESIGN_IDENTITY='Developer ID Application' for notarized release)"
fi

rm -rf "$OUT_DIR"
mkdir -p "$STAGE_DIR"
cp -R build/SoundScope.app "$STAGE_DIR/"
cp -R build/SoundScopeSend.component "$STAGE_DIR/"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/INSTALL.txt" <<'EOF'
SoundScope Installation
=======================
1. Drag SoundScope.app into Applications.
2. Copy SoundScopeSend.component into:
     ~/Library/Audio/Plug-Ins/Components/
   (or /Library/Audio/Plug-Ins/Components/ for all users)
3. Restart Ableton Live / MPC Desktop, then find:
     Plug-Ins -> AUv2 -> SoundScope -> SoundScope Send
EOF

hdiutil create -volname "SoundScope $VERSION" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null
rm -rf "$STAGE_DIR"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"
    if [[ -n "${NOTARY_PROFILE:-}" ]]; then
        echo "==> Submitting to Apple Notary Service (profile: $NOTARY_PROFILE)"
        xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$OUT_DIR/notary-result.json"
        test "$(jq -r .status "$OUT_DIR/notary-result.json")" = "Accepted"
        xcrun stapler staple "$DMG_PATH"
        xcrun stapler validate "$DMG_PATH"
    fi
fi

echo "==> Packaged: $(pwd)/$DMG_PATH"
