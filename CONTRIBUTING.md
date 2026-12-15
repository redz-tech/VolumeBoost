# Contributing to Volume Boost

**English** · [Русский](CONTRIBUTING.ru.md)

Thanks for helping! Here's how the project is put together and how to send a change.

## Building

```bash
bash build.sh            # build, install to Applications and launch
bash build.sh --package  # universal build (Apple silicon + Intel) into dist/
bash build.sh --release  # the same, signed with Developer ID and notarized by Apple
```

`build.sh` signs a local build with the "Developer ID Application" certificate if the keychain has one (the same as
releases, so a local build and a release share the system audio recording permission; the updater then treats the
build as its own and replaces it with a newer release), otherwise with "Apple Development". Either way the
signature stays the same from build to build, so the permission is kept. Without it the signature
is ad-hoc. `SIGN_IDENTITY` picks another certificate.

Only Apple's Command Line Tools are required (`xcode-select --install`); Xcode is optional. The build must finish with **zero warnings** — GitHub Actions checks this on every push and pull request.

## Project layout

| Path | Contents |
|---|---|
| `Sources/App.swift` | SwiftUI window: slider, presets, switch, help popover |
| `Sources/AudioEngine.swift` | Audio: Core Audio tap, aggregate device, signal processing |
| `Sources/Updater.swift` | Update check, download, signature check and install (shared by the family) |
| `Sources/Strings.swift` | Every interface string, in English and Russian |
| `Resources/` | App icon and the localized permission prompt (`*.lproj/InfoPlist.strings`) |
| `Info.plist` | App metadata |
| `build.sh` | Build script, no Xcode needed |
| `VolumeBoost.entitlements` | Entitlement for the notarized build: audio input under the hardened runtime |
| `.github/` | Build check and issue template |

## How the app works

1. **Tap.** `CATapDescription(stereoGlobalTapButExcludeProcesses:)` creates a stereo tap of every process except Volume Boost itself, with `isPrivate = true` and `muteBehavior = .mutedWhenTapped`, so the original output is muted while the tap is being read.
2. **Own process.** The app's audio object comes from `kAudioHardwarePropertyTranslatePIDToProcessObject`. Core Audio creates it only after the process has produced audio, so if needed the app first plays silence for a fraction of a second.
3. **Aggregate device.** A private aggregate device with the current default output as its main sub-device and the tap as a sub-tap with drift compensation (`kAudioAggregateDeviceTapAutoStartKey = true`).
4. **Processing.** An `AudioDeviceIOBlock` on its own dispatch queue calls `DSPState.render`:
   - gain smoothing (about 30 ms);
   - compressor when Even out loudness is on: threshold −30 dBFS, ratio 4:1, attack 5 ms, release 250 ms, makeup +12 dB;
   - limiter: ceiling 0.89 (about −1 dBFS), instant attack, about 150 ms release, followed by a hard clamp to ±1.
5. **Device changes.** A listener on `kAudioHardwarePropertyDefaultOutputDevice` rebuilds the chain on the new device 0.4 s after a change.
6. **Quit.** `applicationWillTerminate` calls `AudioEngine.shutdown()`, which stops the IOProc and destroys the aggregate device and the tap.
7. **Language.** `Bundle.preferredLocalizations(from: ["en", "ru"])` applies the same rule macOS uses for every app. `CFBundleLocalizations` in `Info.plist` and the `.lproj` folders make the system menus and the text of the permission prompt follow the same choice.

Updates (`Sources/Updater.swift`, the same file in every app of the family): once a day the app reads
`api.github.com/repos/<UpdateRepository>/releases/latest` (`UpdateRepository` is in `Info.plist`), takes the asset
`<CFBundleExecutable>-<version>.zip`, unpacks it with `ditto` into `~/Library/Caches/<bundle id>/Update`, and checks
it with `SecStaticCodeCheckValidity` against the requirement "Developer ID, the running app's team, the same
identifier, notarized" plus a higher `CFBundleShortVersionString`. `FileManager.replaceItemAt` puts it in place on
request (then a shell waits for the process to end and `open`s the app) or when the app quits. A copy that is not
signed with Developer ID (a local build) only points to the release page.

## Principles

- No networking beyond the update check in `Updater.swift`.
- No permanent changes to the system.
- On the audio thread: no memory allocation, no locks, no Objective-C calls.
- Zero compiler warnings.
- Every user-visible string goes into `Strings.swift`, in both languages.

## Adding a language

The interface currently uses `L10n.text(english, russian)`. To add a language:

1. Extend `L10n` in `Sources/Strings.swift` to pick between more than two variants, and add the new translations.
2. Add the language code to `CFBundleLocalizations` in `Info.plist`.
3. Add `Resources/<code>.lproj/InfoPlist.strings` with the permission prompt text.

## Manual test checklist

- [ ] `bash build.sh` finishes with no warnings
- [ ] First launch asks for system audio recording permission; after Allow and a relaunch the dot is green
- [ ] Sound in a browser gets louder at 200–600%
- [ ] Even out loudness noticeably lifts quiet speech
- [ ] Plugging in and unplugging headphones moves the sound to the new device
- [ ] Closing the window returns the sound to normal immediately
- [ ] Force quitting (⌥⌘Esc) also returns the sound to normal
- [ ] The interface is in Russian when Russian is above English in Language & Region, and in English otherwise
- [ ] A notarized build of an older version finds the newer release, installs it and relaunches; a local build only offers the download page

## Releasing a new version

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
2. Add an entry to `CHANGELOG.md`.
3. Run `bash build.sh --release`. It creates `dist/VolumeBoost-<version>.zip`, signed with Developer ID and notarized.
   It needs the "Developer ID Application" certificate in the keychain and a notarization login saved once:
   `xcrun notarytool store-credentials redz-tech-notary --apple-id <Apple ID> --team-id <Team ID>`
   (`NOTARY_PROFILE` picks another name). `VolumeBoost.entitlements` lets the hardened runtime pass audio from
   the system audio tap.
4. On GitHub, open Releases → Draft a new release, create the tag `v<version>`, attach the zip and publish.
   The tag must be `v<version>` and the asset `<CFBundleExecutable>-<version>.zip`: that is what the built-in
   updater looks for. Write the notes with an `**English**` and a `**Русский**` part: the update dialog shows the
   part in the interface language. Every installed copy picks the release up within a day, so publish only a
   tested build.

## Reporting bugs

Open an issue using the template. Include your Mac model, macOS version, output device and the text from the bottom of the app window.

## Pull requests

- One change per pull request.
- Say what you tested (see the checklist above).
- By contributing, you agree that your changes are released under the MIT license.
