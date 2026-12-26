#!/bin/sh
# Package, verify, and optionally notarize dist/Transfuse.app into ZIP, styled Retina DMG, and SHA256SUMS.
set -eu

APP="${APP:-dist/Transfuse.app}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
NOTARIZE="${NOTARIZE:-0}"
BASE="${BASE:-Transfuse-macOS-arm64}"
OUT_DIR="${OUT_DIR:-dist}"
DMG_BG_2X="${DMG_BG_2X:-resources/dmg-background@2x.png}"

notary_submit() {
    artifact="$1"
    if [ -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]; then
        xcrun notarytool submit "$artifact" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
    elif [ -n "${NOTARY_KEY_PATH:-}" ] && [ -n "${NOTARY_KEY_ID:-}" ] && [ -n "${NOTARY_ISSUER_ID:-}" ]; then
        xcrun notarytool submit "$artifact" \
            --key "$NOTARY_KEY_PATH" \
            --key-id "$NOTARY_KEY_ID" \
            --issuer "$NOTARY_ISSUER_ID" \
            --wait
    else
        echo "NOTARIZE=1 requires either NOTARY_KEYCHAIN_PROFILE or NOTARY_KEY_PATH + NOTARY_KEY_ID + NOTARY_ISSUER_ID." >&2
        exit 1
    fi
}

if [ ! -d "$APP" ]; then
    echo "Missing app bundle: $APP (run 'make build' first)." >&2
    exit 1
fi

if [ "$NOTARIZE" = "1" ] && [ "$SIGN_IDENTITY" = "-" ]; then
    echo "NOTARIZE=1 requires a Developer ID SIGN_IDENTITY, not ad-hoc '-'." >&2
    exit 1
fi

mkdir -p "$OUT_DIR"
tmp=$(mktemp -d "$OUT_DIR/.pack.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

# Verify the signed bundle inside an unpacked copy before shipping or notarizing.
ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$tmp/$BASE.zip"
ditto -x -k "$tmp/$BASE.zip" "$tmp/image"

app="$tmp/image/Transfuse.app"
bin="$app/Contents/MacOS"
src_bin="$APP/Contents/MacOS"

plutil -lint "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
test "$(lipo -archs "$bin/Transfuse")" = arm64
cmp "$src_bin/Transfuse" "$bin/Transfuse"
"$bin/Transfuse" --help >/dev/null 2>&1

# When notarizing, submit the app archive first, staple the ticket onto Transfuse.app,
# and rebuild the ZIP so ZIP downloads also carry the stapled ticket.
if [ "$NOTARIZE" = "1" ]; then
    echo "Submitting $BASE.zip for notarization..."
    notary_submit "$tmp/$BASE.zip"
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    xcrun stapler staple "$APP"
    spctl --assess --type exec --verbose "$app"
    rm -f "$tmp/$BASE.zip"
    ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$tmp/$BASE.zip"
fi

# Build the styled Retina DMG from the exact verified (and stapled) app bundle.
DMG_SETTINGS="${DMG_SETTINGS:-scripts/dmg-settings.py}"
if [ -f "$DMG_SETTINGS" ] && [ -f "$DMG_BG_2X" ] && (command -v dmgbuild >/dev/null 2>&1 || command -v uvx >/dev/null 2>&1); then
    cp "$DMG_BG_2X" "$tmp/background@2x.png"
    sips -z 400 660 "$tmp/background@2x.png" --out "$tmp/background.png" >/dev/null
    tiffutil -cathidpicheck "$tmp/background.png" "$tmp/background@2x.png" -out "$tmp/background.tiff" >/dev/null
    if command -v dmgbuild >/dev/null 2>&1; then
        dmgbuild -s "$DMG_SETTINGS" \
            -D "app=$app" \
            -D "icon=$app/Contents/Resources/Transfuse.icns" \
            -D "background=$tmp/background.tiff" \
            "Transfuse" "$tmp/$BASE.dmg"
    else
        uvx --from dmgbuild dmgbuild -s "$DMG_SETTINGS" \
            -D "app=$app" \
            -D "icon=$app/Contents/Resources/Transfuse.icns" \
            -D "background=$tmp/background.tiff" \
            "Transfuse" "$tmp/$BASE.dmg"
    fi
else
    echo "Warning: dmgbuild or background missing; building plain DMG (install with 'pip install dmgbuild')." >&2
    ln -s /Applications "$tmp/image/Applications"
    if diskutil image create from --help >/dev/null 2>&1; then
        diskutil image create from --format UDZO --volumeName Transfuse "$tmp/image" "$tmp/$BASE.dmg"
    else
        hdiutil create -quiet -srcfolder "$tmp/image" -volname Transfuse -format UDZO "$tmp/$BASE.dmg"
    fi
fi

if [ "$SIGN_IDENTITY" = "-" ]; then
    codesign --force --sign - --identifier com.duosrx.transfuse.disk "$tmp/$BASE.dmg"
else
    codesign --force --timestamp --sign "$SIGN_IDENTITY" --identifier com.duosrx.transfuse.disk "$tmp/$BASE.dmg"
fi
codesign --verify --strict "$tmp/$BASE.dmg"
hdiutil verify -quiet "$tmp/$BASE.dmg"

if [ "$NOTARIZE" = "1" ]; then
    echo "Submitting $BASE.dmg for notarization..."
    notary_submit "$tmp/$BASE.dmg"
    xcrun stapler staple "$tmp/$BASE.dmg"
    xcrun stapler validate "$tmp/$BASE.dmg"
    spctl --assess --type open --context context:primary-signature --verbose "$tmp/$BASE.dmg"
fi

(cd "$tmp" && shasum -a 256 "$BASE.zip" "$BASE.dmg" > SHA256SUMS)
mv "$tmp/$BASE.zip" "$tmp/$BASE.dmg" "$tmp/SHA256SUMS" "$OUT_DIR/"
(cd "$OUT_DIR" && shasum -a 256 -c SHA256SUMS)

echo "Packaged $OUT_DIR/$BASE.dmg and $OUT_DIR/$BASE.zip"
