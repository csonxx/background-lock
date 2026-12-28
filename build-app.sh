#!/bin/sh
set -eu

cd "$(dirname "$0")"
# Keep the local signing identity outside the checkout so a fresh clone reuses it.
pin="$HOME/Library/Application Support/Moonveil/Signing/identity.sha1"
keychain="$HOME/Library/Keychains/login.keychain-db"
fail() { printf '%s\n' "$*" >&2; exit 1; }
case "$#" in
    0)
        [ -s "$pin" ] || fail "Missing signing identity: $pin. See BUILD.md for setup."
        identity=$(cat "$pin")
        case "$identity" in *[!a-fA-F0-9]*) fail "Invalid certificate fingerprint in $pin";; esac
        [ "${#identity}" -eq 40 ] || fail "Expected the full certificate fingerprint in $pin"
        /usr/bin/security find-identity -p codesigning "$keychain" |
            awk -v id="$identity" 'toupper($2) == toupper(id) { found=1 } END { exit !found }' ||
            fail "Pinned Moonveil identity is missing from the login keychain. Build stopped."
        ;;
    1)
        [ "$1" = --ad-hoc ] || fail "Usage: ./build-app.sh [--ad-hoc]"
        [ ! -e "$pin" ] || fail "Moonveil has a pinned identity. Run ./build-app.sh without --ad-hoc."
        identity=-
        ;;
    *) fail "Usage: ./build-app.sh [--ad-hoc]";;
esac

swift build -c release
binary_dir=$(swift build -c release --show-bin-path)
# Don't overwrite the last signed build if signing is refused or verification fails.
stage=$(mktemp -d "$PWD/.build/Moonveil-staging.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Moonveil.app"
output="$PWD/dist/Moonveil.app"

iconset="$PWD/.build/AppIcon.iconset"
mkdir -p "$iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
for size in 16 32 128 256 512; do
    retina=$((size * 2))
    sips -z "$size" "$size" Assets/Moonveil.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$retina" "$retina" Assets/Moonveil.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
install -m 755 "$binary_dir/BackgroundLock" "$app/Contents/MacOS/Moonveil"
install -m 644 Info.plist "$app/Contents/Info.plist"
# Only official builds carry a trust anchor. No signing material lives in this checkout.
public_key="$(dirname "$pin")/updates.pub"
if [ "$identity" != - ] && [ -s "$public_key" ]; then
    [ "$(base64 -D < "$public_key" | wc -c | tr -d ' ')" = 32 ] || fail "Invalid update public key"
    plutil -insert SUPublicEDKey -string "$(cat "$public_key")" "$app/Contents/Info.plist"
fi
# Copy the signed macOS framework, preserving its helper executables and symlinks.
set -- "$PWD"/.build/artifacts/*/Sparkle
[ "$#" = 1 ] && [ -d "$1" ] || fail "Cannot locate the Sparkle artifact"
framework="$1/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
codesign --verify --strict --deep "$framework"
ditto "$framework" "$app/Contents/Frameworks/Sparkle.framework"
install -m 644 "$1/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
install -m 644 Assets/Moonlight.png Assets/MoonlightWide.png "$app/Contents/Resources/"
for language in en ja th zh-Hans zh-Hant ru; do
    target="$app/Contents/Resources/$language.lproj"
    mkdir -p "$target"
    for table in InfoPlist Localizable; do
        source="Sources/BackgroundLock/Resources/$language.lproj/$table.strings"
        plutil -lint "$source"
        install -m 644 "$source" "$target/"
    done
done
if [ "$identity" = - ]; then
    /usr/bin/codesign --force --sign - "$app"
else
    /usr/bin/codesign --force --timestamp=none --keychain "$keychain" --sign "$identity" "$app"
    /usr/bin/codesign --verify --strict -R="identifier \"local.backgroundlock\" and certificate leaf = H\"$identity\"" "$app"
    # A new build must also satisfy the previous release's designated requirement.
    if [ -d "$output" ]; then
        prior=$(/usr/bin/codesign -dr - "$output" | sed -n 's/^designated => //p')
        if [ -n "$prior" ]; then
            /usr/bin/codesign --verify --strict -R="$prior" "$app"
        fi
    fi
fi
/usr/bin/codesign --verify --strict --deep "$app"
mkdir -p "$PWD/dist"
# Avoid merging old Sparkle sub-bundles into the newly signed app.
if [ -d "$output" ]; then mv "$output" "$stage/previous.app"; fi
if ! mv "$app" "$output"; then
    if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$output"; fi
    fail "Cannot install the signed build into dist"
fi
/usr/bin/codesign --verify --strict --deep "$output"
printf '%s\n' "$output"
