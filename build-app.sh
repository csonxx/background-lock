#!/bin/sh
set -eu

cd "$(dirname "$0")"
swift build -c release
binary_dir=$(swift build -c release --show-bin-path)
app="$PWD/dist/BackgroundLock.app"

iconset="$PWD/.build/AppIcon.iconset"
mkdir -p "$iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
for size in 16 32 128 256 512; do
    retina=$((size * 2))
    sips -z "$size" "$size" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
    sips -z "$retina" "$retina" Assets/AppIcon.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
install -m 755 "$binary_dir/BackgroundLock" "$app/Contents/MacOS/BackgroundLock"
install -m 644 Info.plist "$app/Contents/Info.plist"
install -m 644 Assets/Moonlight.png Assets/MoonlightWide.png "$app/Contents/Resources/"
for language in en zh-Hans; do
    target="$app/Contents/Resources/$language.lproj"
    mkdir -p "$target"
    for table in InfoPlist Localizable; do
        source="Sources/BackgroundLock/Resources/$language.lproj/$table.strings"
        plutil -lint "$source"
        install -m 644 "$source" "$target/"
    done
done
codesign --force --sign - "$app"
printf '%s\n' "$app"
