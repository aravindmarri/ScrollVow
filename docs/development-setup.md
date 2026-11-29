# Development setup

ScrollVow has two halves with different requirements:

| Half | Language | Where it can be built and tested |
| --- | --- | --- |
| The app's UI, state, database and domain logic | Dart / Flutter | Windows, macOS, Linux |
| The protection engine, the extensions and the iOS app itself | Swift | macOS with Xcode only |

You can do most day-to-day work without a Mac, and let CI do the macOS part. This page covers the common setup; [windows-development.md](windows-development.md) covers the Windows-specific details and [ios-signing.md](ios-signing.md) covers getting a build onto a phone.

> At the time of writing the Flutter and Swift commands on this page (`bootstrap.sh`, `flutter analyze`, `flutter test`, `swift test`, the iOS build) have only been run by CI, never on a developer's machine. They have all passed there; see [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md). If a step fails for you, first compare your Flutter and Xcode versions with the ones CI uses, then suspect this page.

## Toolchain

| Tool | Version | Needed for |
| --- | --- | --- |
| Flutter SDK | 3.50 or later (stable); CI uses 3.50.1 | Everything Dart. Bundles Dart 3.14 |
| Python | 3.10 or later | The checks and generators in `tool/`. Standard library only, except the icon generator (Pillow, NumPy) |
| Git | any recent | — |
| Xcode | 26 (iOS 26 SDK) | Building the iOS app and compiling the Apple Intelligence integration. macOS only |

No CocoaPods, Ruby, Node or Fastlane. The iOS project uses Swift Package Manager, and SQLite arrives through `package:sqlite3`'s Dart build hook.

## First run

```sh
git clone <your fork>
cd ScrollVow
bash tool/bootstrap.sh          # Windows: powershell -ExecutionPolicy Bypass -File tool\bootstrap.ps1
```

`bootstrap` does three things:

1. `flutter pub get`
2. `dart run pigeon --input pigeons/protection_api.dart` — generates `lib/core/platform/generated/protection_api.g.dart` and `ios/Runner/Bridge/ProtectionApi.g.swift`
3. `dart run build_runner build --delete-conflicting-outputs` — generates `lib/core/database/app_database.g.dart`

Generated files are ignored by git on purpose. Re-run `bootstrap` (or just the relevant generator) after changing `pigeons/protection_api.dart` or any Drift table.

`pubspec.lock` is committed. Commit it again whenever `flutter pub get` changes it, which it does when you change a dependency.

## Everyday commands

```sh
dart format .                       # format
flutter analyze --no-fatal-infos    # static analysis
flutter test                        # unit, widget and accessibility tests
python tool/check/lint_structure.py # structural sanity of Dart and Swift sources
python tool/check/offline_guard.py  # no networking, no trackers
python tool/check/bridge_consistency.py   # Swift and Dart agree with the Pigeon contract
python tool/xcodeproj/generate.py   # regenerate the Xcode project after adding or removing a Swift file
python tool/vectors/generate_vectors.py   # regenerate shared test vectors after changing a rule
```

On Windows, `tool\check.ps1` runs all of the checks in one go.

On a Mac you can also run the native tests and build the app:

```sh
swift test --package-path ios/Shared
flutter build ios --release --no-codesign
bash tool/ci/verify_app_bundle.sh build/ios/iphoneos/Runner.app
```

## Where things are

```text
lib/app/                     bootstrap, providers, router
lib/core/                    database, platform gateway, theme, logging, utilities
lib/features/<feature>/      domain · data · presentation
lib/shared/widgets/          brand and reusable widgets
pigeons/protection_api.dart  the Dart ⇄ Swift contract (edit this, then regenerate)

ios/Runner/Bridge/           Pigeon host implementation and DTO mapping
ios/Runner/Platform/         AppEngine and the Screen Time services
ios/Runner/AI/               Foundation Models integration
ios/Shared/Sources/ScrollVowCore/   the rule engine (also a Swift package)
ios/Shared/Tests/            its tests
ios/Shared/Enforcement/      ManagedSettings applier and selection-token store
ios/<Extension>/             one folder per extension target
ios/Config/                  bundle identifier, App Group and team settings

tool/                        scripts; nothing here ships in the app
test_vectors/                generated; do not edit by hand
```

## Rules of the road

These are the conventions that keep the two halves in step. [CONTRIBUTING.md](../CONTRIBUTING.md) has the full list.

- **A Swift file belongs to a target because of the folder it is in.** Add the file, run `python tool/xcodeproj/generate.py`, commit both. Do not edit `project.pbxproj` by hand; if you change the project in Xcode, port the change back into the generator.
- **A rule that exists in Swift and Dart needs a shared vector.** Add the case to `tool/vectors/generate_vectors.py`, regenerate, and both test suites pick it up.
- **Enum order is part of the bridge.** Dart enums mirror the Pigeon enums by index; `test/core/platform/enum_parity_test.dart` checks it.
- **Only `pigeon_protection_gateway.dart` imports generated Pigeon code**, and only `BridgeMappers.swift` and `ProtectionBridge.swift` use the generated Swift types.
- **Nothing sensitive goes into a log message**: no PIN, no token, no schedule name or time, nothing typed by the user, nothing exchanged with the language model.

## Changing identity for your own builds

The default bundle identifier is `com.scrollvow.app`, which you cannot sign for. Create `ios/Config/Local.xcconfig` (ignored by git):

```text
SV_BUNDLE_ID = com.yourname.scrollvow
SV_DEVELOPMENT_TEAM = ABCDE12345
```

The App Group (`group.<bundle id>`) and the four extension identifiers are derived from `SV_BUNDLE_ID`. Details in [ios-signing.md](ios-signing.md).

## Regenerating brand assets

```sh
python -m pip install pillow numpy
python tool/branding/generate_icons.py
```

This redraws the app icon, launch images and `docs/assets/logo.png` from the mark defined in the script (obsidian `#1C1E23` tile, copper `#C98B63` mark). The same mark is drawn in Dart by `lib/shared/widgets/sv_logo.dart`.
