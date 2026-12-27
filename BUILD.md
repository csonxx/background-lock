# Build from source

Install Xcode and run `./build-app.sh` from this folder. The app goes in `dist/`. Keep using the same signing certificate for updates.

Before your first build, make sure your login keychain contains a code signing certificate and its private key. Run `security find-identity -p codesigning` and save just the certificate’s 40-character fingerprint in `~/Library/Application Support/Moonveil/Signing/identity.sha1`. The build stops if it can’t find this identity.

For a quick test without a configured identity, run `./build-app.sh --ad-hoc`. You may need to grant permissions again after each rebuild.
