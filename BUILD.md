# Build from source

Install Xcode and run `./build-app.sh` from this folder. The app goes in `dist/`. Keep using the same signing certificate for updates.

Before your first build, make sure your login keychain contains a code signing certificate and its private key. Run `security find-identity -p codesigning` and save just the certificate’s 40-character fingerprint in `~/Library/Application Support/Moonveil/Signing/identity.sha1`. The build stops if it can’t find this identity.

For a quick test without a configured identity, run `./build-app.sh --ad-hoc`. You may need to grant permissions again after each rebuild.

SwiftPM downloads the pinned Sparkle framework. The packaging step preserves its signed helpers and includes the license. Local builds without the publisher’s public verification key have the updater disabled. The verification key is injected at packaging time from `~/Library/Application Support/Moonveil/Signing/updates.pub`. Keep private keys and publishing tools outside the checkout.

## Password upgrade test

Run `Tests/PasswordUpgrade/test.sh` on macOS after setting up the signing identity. It builds three different executables, migrates a temporary login Keychain item, changes the password, then verifies it in the next build. The two subsequent builds fail on any access to the old store. The test removes its own item and never starts Moonveil.

## Smart dimming

The macOS build loads DisplayServices and IOAVService dynamically. These interfaces are private and can change across macOS releases. On Apple silicon, an external display also needs a working DDC/CI path for hardware dimming if native brightness is unavailable. Only monitor brightness (VCP 0x10) is changed.

Run `dist/Moonveil.app/Contents/MacOS/Moonveil --check-external-backlight` to check external brightness reads without changing brightness or starting the UI. Exit status 1 means at least one display did not report a readable value. The app still covers all displays. Use a direct USB-C to DisplayPort cable to rule out a dock that blocks DDC/CI.

## Release notes

Write GitHub release titles and notes in English only. The same notes appear in Moonveil’s update window. Keep the app and the README available in all six languages.
