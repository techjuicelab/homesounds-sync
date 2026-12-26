# Releasing HomeSounds Sync

## Build locally

Run `./build.sh` from the repository root to build and verify
`./HomeSoundsSync.app`. This creates a local package and leaves installed apps
and LaunchServices alone. Signing defaults to ad hoc. To use an existing
local signing identity, set `CODESIGN_IDENTITY` to its full name.

For an offline package, use `HSS_OFFLINE=1 CODESIGN_IDENTITY=- ./build.sh`.
Sparkle is omitted in this mode unless you provide `SPARKLE_DIR` pointing to
a trusted directory containing `Sparkle.framework`. The regular online build
checks the pinned archive hash before extracting it and can build without the
updater when the framework is unavailable. Verify that the framework is present
before releasing a build intended to receive automatic updates.

Use `./build.sh --install` only when you want to replace the app in
`/Applications` or, if that directory is unwritable, `~/Applications`.
Set `HOMESOUNDS_INSTALL_DIR` to override the destination. The command registers
only that installed copy. Quit the existing app before replacing it.

## Sign and notarize a release

Use your Developer ID Application certificate's **full common name** for
`CODESIGN_IDENTITY` so the script enables Hardened Runtime, a trusted
timestamp and the Apple Events entitlement for the optional Music check.
The signing identity and a notarytool Keychain profile must already exist.
If you override `ENTITLEMENTS`, include the capability from
`Release.entitlements`.

1. Confirm that the marketing version and build number in `Info.plist`
   advance the previous release. Run `bash Tests/run.sh`.
2. Sign, submit, staple and verify the package.

```bash
CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./build.sh
test -d HomeSoundsSync.app/Contents/Frameworks/Sparkle.framework
ditto -c -k --keepParent HomeSoundsSync.app HomeSoundsSync-submit.zip
xcrun notarytool submit HomeSoundsSync-submit.zip --keychain-profile homesounds-notary --wait
xcrun stapler staple HomeSoundsSync.app
xcrun stapler validate HomeSoundsSync.app
codesign --verify --deep --strict --verbose=2 HomeSoundsSync.app
spctl -a -vvv --type execute HomeSoundsSync.app
```

3. Require a successful notarization result and Gatekeeper acceptance.
   Package the stapled bundle with `ditto -c -k --keepParent HomeSoundsSync.app HomeSoundsSync-VERSION.zip`.
   Check the architecture with `file HomeSoundsSync.app/Contents/MacOS/HomeSoundsSync`.
   For a DMG, run `./make-dmg.sh` with the same signing identity and separately
   submit, staple and validate the DMG.
4. Verify a clean installation, pairing, audio capture permission, optional
   Music automation and update flow on a test Mac. Sign the final ZIP with
   Sparkle's signing tool and publish the asset before advertising its URL,
   signature, byte length, build and architecture in `appcast.xml`. Leave
   the feed on the last published release until these checks succeed.

## AirPlay backend

OwnTone runs as a separate GPLv2 process. This repository ships no OwnTone
binary. A ZIP or DMG contains the Mac app only. Include a link to matching
source in release notes and explain that AirPlay users run
`./setup.sh --backend-only` from that checkout to install or upgrade OwnTone.
Running `./setup.sh` without the flag also builds and installs a new local copy
of the app. Sparkle updates only the app.

The installer uses Homebrew and an upstream source archive, backs up existing
configuration and the LaunchAgent under `~/owntone_data/backup.*`, and
restarts the per-user service. Review any custom settings before upgrading.
The backup contains configuration, not an executable rollback image.
On failure, inspect `~/owntone_data/var/log/owntone.err.log` and
`~/owntone_data/var/log/owntone.log`.
