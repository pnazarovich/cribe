# Contributing

## Tests

```bash
swift test
```

Everything worth testing lives in pure functions, so the suite runs in seconds without a
microphone, a network, or a signed app. New behaviour should arrive with a test; bug fixes
should arrive with the test that reproduced the bug.

The pipeline can also be exercised end to end without the UI:

```bash
say -v Milena "Сделай коммит и задеплой на гитхаб" -o /tmp/fx.aiff
swift run CribeCLI /tmp/fx.aiff --lang ru --no-gpt
```

## Building the app

**Use `bash scripts/build-app.sh`, never `swift build`, to produce `Cribe.app`.**
The script drives `xcodebuild` and then assembles the bundle by hand. `swift build` links the
executable fine but leaves the KeyboardShortcuts resource bundle where the generated SPM
resource accessor cannot find it, and the app traps at runtime the first time it reads a
shortcut. `swift build` and `swift test` are the right tools for the library and the tests —
just not for the `.app`.

`scripts/release.sh` is the signed-and-notarized variant; its environment variables are
documented at the top of the file. Releasing a version also builds and signs the Sparkle update
artifacts — see [docs/releasing.md](docs/releasing.md).

### Signing a local build

By default the app is signed **ad-hoc**, and macOS forgets the microphone and Accessibility
permissions on every rebuild. With a certificate of your own they stick:

```bash
security find-identity -v -p codesigning          # find your identity
SIGN_IDENTITY="Apple Development: Jane Doe (ABCDE12345)" bash scripts/build-app.sh
```

Put the same string into `.signing-identity` (ignored by git) and the script picks it up by itself.

The bundle identifier is `online.nazarovych.cribe` (in `Info.plist`). Change it to your own if you
plan to distribute your build: it also names the keychain service, the keychain access group in
`Release.entitlements` / `Dev.entitlements`, and the `os_log` subsystem.

### If SwiftPM hangs asking for your keychain password

Sparkle ships as a binary artifact, so SwiftPM downloads an `.xcframework` from GitHub. While
doing that it looks for stored `github.com` credentials in your login keychain, and if you have a
`github.com` item there whose ACL only trusts `git-credential-osxkeychain` (git puts one there
when you authenticate over HTTPS), macOS raises a keychain password prompt. Until you answer it,
`securityd` is blocked and *every* SwiftPM command hangs — including `swift package --help`.

Either click **Always Allow** once, or skip the keychain entirely:

```bash
swift build --disable-keychain
swift test --disable-keychain
swift package resolve --disable-keychain
```

The download itself needs no credentials — the artifact is a public release asset.

## Where things live

| Layer | Path | Rule |
| --- | --- | --- |
| Core logic | `Sources/CribeCore/` | No AppKit, no SwiftUI. Anything that can be a pure function is one. |
| ASR + audio | `Sources/CribeCore/{Audio,ASR}/` | Recording, VAD, the Parakeet and GigaAM engines and the router between them. |
| Dictionary | `Sources/CribeCore/Dictionary/` | Local replacements (`ReplacementEngine`) and learning from edits. |
| GPT | `Sources/CribeCore/GPT/` | API-key and ChatGPT-account auth, `SecretStore`, post-processing. |
| Pipeline | `Sources/CribeCore/Pipeline/` | `DictationController` — the state machine that wires it all together. |
| App | `Sources/Cribe/` | Menu bar, HUD panel, dictation cards, dictionary editor. |
| CLI | `Sources/CribeCLI/` | Headless pipeline runner. |

Tests mirror that split: `Tests/CribeCoreTests/` for the core, `Tests/CribeAppTests/`
for behaviour that only exists as windows (the card stack).

Comments in this codebase explain *why*, not *what*, and are written in Russian — please keep
that convention so the file reads as one voice.
