# Releasing

A release is two things made from the same commit:

- **The download:** the app, signed with a Developer ID, notarized and stapled, in a disk image on a GitHub release.
- **The App Store build:** the same app, signed for the Mac App Store and uploaded to App Store Connect, which puts it into TestFlight. Review and the store come after that.

Both run in the sandbox with permission for USB, serial ports and outgoing connections only, and have the same bundle id, so they share their recordings.

## Each release

`scripts/publish.sh x.y.z` does steps 1 to 4: it raises the version, dates the changelog, commits and pushes, waits for CI and starts the workflow. With `--here` it builds, signs and uploads both on this Mac instead, with no keys on GitHub. By hand:

1. Raise `MARKETING_VERSION` in `project.yml`, and `appVersion` in `Server/Here.swift` for Linux and Windows. The version is nowhere else, and the build number comes from it: 0.1.2 is build 102.
2. In `CHANGELOG.md`, turn `## Unreleased` into `## [x.y.z] - YYYY-MM-DD`, put a new empty Unreleased above it and the link at the bottom. This part becomes the release notes.
3. Commit, push, and wait for CI.
4. `gh workflow run release.yml --repo lgibelli/rabbitsdr-app --ref main`, then approve the run on its page (Review deployments). Add `-f app_store=false` or `-f download=false` for only one of the two.
5. Read the draft on GitHub and publish it. Publishing makes the tag.
6. In App Store Connect, the build shows up under TestFlight within the hour.

The app doesn't look for updates. TestFlight and the App Store update their own copies; whoever took the download has to come back for the next one.

Check that a download was built here: `gh attestation verify RabbitSDR.dmg --repo lgibelli/rabbitsdr-app`.

## The same on a Mac

```sh
scripts/release.sh               # sign, notarize, disk image, into build/release
scripts/release.sh --upload      # put it on a draft release
scripts/app-store.sh             # sign for the store, have Apple validate it
scripts/app-store.sh --upload    # and upload it
BUILD_RUN=2 scripts/app-store.sh --upload    # the same version again, as build 102.2
```

They need `release.env` (copy `release.env.example`), `xcodegen`, and these certificates of the team in the login keychain: Developer ID Application, Apple Distribution, Mac Installer Distribution.

## Once

1. **Bundle id and profile:** `scripts/app-store-setup.py --create`.
2. **The app's record:** in [App Store Connect](https://appstoreconnect.apple.com/apps), Apps, New App, macOS, with the bundle id from `release.env`. Apple lets only a person do this.
3. **The keys for GitHub:** `scripts/github-secrets.sh --check` packs and tries them without sending anything, and `scripts/github-secrets.sh` sends them. They are secrets of the `release` environment, which only `main` may use and which waits for a person's approval:

   | Secret | What |
   | --- | --- |
   | `MACOS_CERT_P12_BASE64`, `MACOS_CERT_PASSWORD` | Developer ID Application certificate with its key |
   | `MAS_APP_P12_BASE64`, `MAS_INSTALLER_P12_BASE64`, `MAS_P12_PASSWORD` | Apple Distribution and Mac Installer Distribution |
   | `MAS_PROFILE_BASE64` | The Mac App Store profile |
   | `APPLE_API_KEY_B64`, `APPLE_API_KEY_ID`, `APPLE_API_ISSUER` | App Store Connect API key |

   Its variables `APPLE_TEAM_ID` and `APP_STORE_BUNDLE_ID` aren't secret.

The certificates for the store and the profile expire after a year. Renew them, then run steps 1 (after deleting the old profile) and 3 again.

## For App Review

The reviewers have no receiver. Say in the notes: "The app needs an Airspy HF+ or RTL-SDR radio receiver. Without one, choose Receiver, Open Demo, to see every function with made-up stations."
