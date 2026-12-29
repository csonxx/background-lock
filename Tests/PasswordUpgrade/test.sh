#!/bin/bash
# Run manually on macOS with Moonveil's local signing identity configured.
set -euo pipefail
cd "$(dirname "$0")/../.."
identity=$(cat "$HOME/Library/Application Support/Moonveil/Signing/identity.sha1")
keychain="$HOME/Library/Keychains/login.keychain-db"
mkdir -p .build
tmp=$(mktemp -d "$PWD/.build/MoonveilUpgrade.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
for build in MIGRATE UPDATE REOPEN; do
    bin="$tmp/MoonveilProbe-$build"
    swiftc -O -warnings-as-errors -strict-concurrency=complete -D "$build" \
        Sources/BackgroundLock/{PasswordStore,UnlockCode}.swift Tests/PasswordUpgrade/Upgrade.swift -o "$bin"
    codesign --force --timestamp=none --keychain "$keychain" --sign "$identity" \
        --identifier local.backgroundlock.tests.upgrade "$bin"
    codesign --verify --strict -R="identifier \"local.backgroundlock.tests.upgrade\" and certificate leaf = H\"$identity\"" "$bin"
    codesign -dv --verbose=4 "$bin" 2>&1 | sed -n 's/^CDHash=//p' >> "$tmp/hashes"
    printf '%s ' "$build"
    tail -1 "$tmp/hashes" | cut -c1-12
done
test "$(sort -u "$tmp/hashes" | wc -l)" -eq 3
"$tmp/MoonveilProbe-MIGRATE" "$tmp/$(uuidgen)" "$tmp/MoonveilProbe-UPDATE" "$tmp/MoonveilProbe-REOPEN"
