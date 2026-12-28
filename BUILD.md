# Build from source

Install Xcode and run `./build-app.sh` from this folder. The app goes in `dist/`. Keep using the same signing certificate for updates.

Before your first build, make sure your login keychain contains a code signing certificate and its private key. Run `security find-identity -p codesigning` and save just the certificate’s 40-character fingerprint in `~/Library/Application Support/Moonveil/Signing/identity.sha1`. The build stops if it can’t find this identity.

For a quick test without a configured identity, run `./build-app.sh --ad-hoc`. You may need to grant permissions again after each rebuild.

SwiftPM downloads the pinned Sparkle framework. The packaging step preserves its signed helpers and includes the license. Local builds without the publisher’s public verification key have the updater disabled. The verification key is injected at packaging time from `~/Library/Application Support/Moonveil/Signing/updates.pub`. Keep private keys and publishing tools outside the checkout.

## Release notes

Write GitHub release titles and notes in English only. The same notes appear in Moonveil’s update window. Keep the app and the README available in all six languages.
