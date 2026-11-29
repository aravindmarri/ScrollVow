# Development status

_Last updated: 29 November 2026._

## Summary

The whole application has been **written**: the Flutter app, the Swift protection engine, four extension targets, the Xcode project, the tests, the CI workflows and the documentation.

It was written on a Windows machine that had no Flutter SDK, no Dart SDK, no Swift toolchain and no Xcode, with no Apple developer account and no iPhone. The first compilers to see it were GitHub's, on 29 November 2026:

- **The Swift rule engine compiles and its 133 tests pass** (`swift test`, Xcode 26.6, Swift 6.3.3).
- **The Dart domain logic runs: 197 tests pass**, including all 104 shared vectors. The analyzer then found three name clashes that stop nine other test files, and the app itself, from compiling.
- **The iOS app has not been built yet.** Both iOS jobs stopped at the Dart compile step, before the app target's own Swift code was reached.
- **Nothing has run on a device**, and nothing can until there is a signed build.

Treat every statement about behaviour below as a description of what the code is meant to do until the corresponding level says otherwise. Details are in "First CI run".

This document is the single place where that distinction is kept. Update it whenever a level changes, and only on the basis of something that was actually run.

## The five levels

| Level | Meaning |
| --- | --- |
| **Written** | Source code exists in the repository. |
| **Checked** | Verified by the Python tooling in `tool/` (structure, shared vectors, project file, offline guard) or by reading official documentation. No compiler involved. |
| **Compiled** | Built by the real toolchain: `flutter analyze`, `swift build`, `flutter build ios`. |
| **Tested** | Automated tests executed and passed. |
| **Device-verified** | Observed on a physical iPhone with a signed build carrying the Family Controls entitlement. |

Current state of the repository as a whole: **Written and Checked. Partly Compiled and partly Tested (see "First CI run"). The iOS app is not yet built. Not Device-verified.**

## What stood in the way

| Blocker | Effect | What removes it |
| --- | --- | --- |
| No Flutter or Dart SDK on the development machine, and at the start about 2.4 GB of free disk space, too little to install one | No code generation (Pigeon, Drift), no `dart format`, no `flutter analyze`, no `flutter test` | Install Flutter 3.50 or later and run `tool\bootstrap.ps1` then `tool\check.ps1`. Disk space has since been freed (about 17 GB at the time of writing) |
| No macOS, Xcode or Swift toolchain on the development machine | Nothing native can be compiled locally | **Removed on 29 November 2026**: the repository is on GitHub and `.github/workflows/ci.yml` runs on a `macos-26` runner |
| No Apple Developer Program membership | No signing identity, no App Group, no Family Controls capability; nothing can be installed on a phone | Join the programme, then follow `docs/ios-signing.md`. Apple offers Family Controls to paid members only, for development |
| No Family Controls distribution approval | No TestFlight or App Store build | The account holder requests it for the app and each of the four extensions; see `docs/family-controls-entitlement.md` |
| No physical iPhone | No acceptance test could be run. The iOS Simulator cannot enforce shields | Run `docs/acceptance-tests.md` on a device |

The specification asked for compilation to be validated at the end of Phase 1 before the rest was built, and for tests to be run after each phase. Neither was possible, so the later phases were written on top of unverified foundations. That is the largest risk in this repository and the first thing to retire.

## First CI run

CI run #1, 29 November 2026, on the first commit (now `e6aaad5`; the run used an earlier copy of it with identical files and a different commit message). Runners: Ubuntu, Windows, and macOS with Xcode 26.6 (Swift 6.3.3); Flutter 3.50.1. This is a record of what was observed, not of what should happen.

| Job | Result | What was observed |
| --- | --- | --- |
| Structure, bridge, vectors, project file, offline guard | Passed | The Python checks pass on a clean checkout |
| Swift core (`swift test`) | **Passed** | Built with no warnings; "Executed 133 tests, with 0 failures" |
| Dart formatting | Failed | Expected: `dart format` had never been applied |
| Dart analysis and tests (Ubuntu, Windows) | Failed | `flutter pub get`, Pigeon and build_runner all succeeded. `flutter analyze`: 21 issues, 15 of them errors. `flutter test`: 197 passed, 9 test files failed to load. Same on both systems |
| iOS app (unsigned build) | Failed | Flutter printed only a generic signing hint. The cause was not shown; see below |
| Flutter UI on an iOS simulator | Failed | The simulator booted (iPhone 17 Pro, iOS 26.5). The build stopped at the Dart compile step with the same errors the analyzer reported |

What the failures were:

- **Three name clashes account for all 15 analyzer errors.** The app's `DiagnosticLevel` collides with Flutter's own in two files; a test file imports drift, which exports query helpers called `isNull` and `isNotNull` and a typedef called `DatabaseOpener`, the name the app had used for a class. Because the logger is imported almost everywhere, these stopped eight test files and the app from compiling.
- **One test file used `expect` while loading**, outside any test.
- **One Swift warning, no Swift errors, before the build stopped.** The iOS 26 SDK added three secondary-submenu cases to `ShieldAction` that the shield-action extension's `switch` did not name. The app target's Swift sources come after the Dart step in the build, so the Pigeon bridge and the Foundation Models code have **not** been compiled yet.
- **The unsigned device build's real error was hidden.** Without `--verbose`, Flutter reports its own guess, which for this project was "select a development team". The simulator job shows the Dart errors were the cause there; for the device build that is an inference.

All of these were fixed in the commit after this run (the class is now `AppDatabaseOpener`; the Flutter imports are narrowed; the switch has a plain `default`), and the iOS jobs now capture the verbose log and print the real errors. **None of the fixes has been confirmed by a second run yet.**

## What "Checked" covered

These ran on the development machine and passed at the time of writing:

| Check | Command | What it establishes |
| --- | --- | --- |
| Source structure | `python tool/check/lint_structure.py` | Balanced brackets and strings, plausible imports in every Dart and Swift file. It is not a parser and proves nothing about types |
| Shared vectors | `python tool/vectors/generate_vectors.py` | A third, independent Python implementation of coverage, evaluation, strict-mode, validation and activity-planning rules produces the 104 cases in `test_vectors/` that both the Swift and Dart tests replay |
| Xcode project | `python tool/xcodeproj/generate.py --check` | The committed `project.pbxproj` is exactly what the generator produces, parses back, and is internally consistent (every reference resolves, every target has its files, embed phases precede the thin-binary phase). Xcode has never opened it |
| Offline guard | `python tool/check/offline_guard.py` | No networking API or URL in shipped source, no forbidden dependency family among the direct dependencies, no network-related Info.plist key |
| Bridge consistency | `python tool/check/bridge_consistency.py` | Against the Pigeon contract: all 30 host methods are implemented in the Swift bridge and called from the Dart gateway; all 32 Swift and 7 Dart DTO constructions use known fields, in declaration order, with every required field; all 11 domain enums match their DTO enums by name and order. A text-level check that knows nothing about types |
| Dependency closure | pub.dev metadata, by hand | An approximation of the runtime dependency closure (56 packages) contains nothing from the forbidden families. The real resolver has not run |
| PBKDF2 known answers | Python `hashlib` | The expected hashes in `PinVaultTests.swift` are correct for their inputs |

API usage was checked against current documentation rather than memory: Flutter 3.50, Riverpod 3.5, go_router 18, Drift 2.35, Pigeon 30, fl_chart 1.3, and Apple's FamilyControls, ManagedSettings, DeviceActivity, ManagedSettingsUI and FoundationModels references. That lowers the risk of compile errors; it does not replace compiling.

## Status by phase

| Phase | Scope | Written | Checked | Compiled | Tested | Device-verified |
| --- | --- | :-: | :-: | :-: | :-: | :-: |
| 1. Technical feasibility | Flutter project, Pigeon bridge, five native targets, authorization, picker, ManagedSettings shield | Yes | Partly | No | No | No |
| 2. Onboarding | Eight screens, privacy disclosure, authorization, hours, selection, review, activation | Yes | Partly | No | No | No |
| 3. Scheduling | DeviceActivity registration, App Group storage, per-kind shield stores, reconciliation | Yes | Partly | No | No | No |
| 4. Strict mode | Delayed reductions, monotonic cooldown, clock conservatism, partner PIN, custom shield | Yes | Partly | No | No | No |
| 5. Website protection | Web-domain tokens from the picker, shielded with the same stores | Yes | Partly | No | No | No |
| 6. Apple Intelligence | Five on-device features, validation, fallbacks | Yes | Partly | No | No | No |
| 7. Dashboard and analytics | Six dashboard states, weekly timeline, statistics, charts, report extension | Yes | Partly | No | No | No |
| 8. Quality and security | Accessibility, logging, offline guard, 133 Swift test functions and about 235 Dart test declarations | Yes | Partly | No | No | No |
| 9. Distribution readiness | CI workflows, signing workflow template, documentation | Yes | Partly | No | No | No |

"Partly" means the Python checks, nothing more. No phase is compiled or tested as a whole yet. The parts that are (the Swift rule engine behind phases 3 and 4, and the Dart domain logic) are described under "First CI run".

## Definition of done

| Criterion from the specification | State |
| --- | --- |
| A user can complete onboarding | Written; covered by widget and integration tests that have not run |
| A user can authorize Screen Time access | Written; needs a signed build on a device |
| A user can select distracting applications | Written; needs a signed build on a device |
| A user can configure office and sleeping hours | Written; covered by tests that have not run |
| Selected applications are shielded during protected periods | Written; **unproven** until acceptance tests 1 and 2 pass |
| Restrictions continue without the main app running | Designed for (iOS holds the shields; the monitor extension handles boundaries); **unproven** until acceptance tests 3 and 5 pass |
| No instant override through normal controls | Written; the bridge exposes no clear-shields call and `bridge_surface_test.dart` guards that. Not run |
| Overlapping schedules are handled correctly | Written; covered by shared vectors and reconciler tests that have not run |
| Core features operate offline | Written; enforced statically by the offline guard. Runtime behaviour unproven |
| Apple Intelligence works locally on supported devices | Written; **unproven**. Needs iOS 26 on supported hardware |
| Unsupported AI devices retain full core functionality | Written; every AI feature has a deterministic fallback. Not run |
| Authorization failures are visible | Written; covered by widget tests that have not run |
| Local data is protected | Written: file protection, backup exclusion, Keychain for the PIN record. Not inspected on a device |
| Automated tests pass | **Partly.** In CI, 133 Swift tests and 197 Dart tests pass. Nine Dart test files (widgets, controllers, repository, database, simulated engine, AI availability, bridge surface) have not yet compiled, and the integration test has not run |
| Physical-device acceptance tests are documented | Done: `docs/acceptance-tests.md`, all twenty marked "not executed" |
| Platform limitations are disclosed | Done: in the app, `docs/known-limitations.md`, `docs/threat-model.md` |
| The repository is ready for open-source contribution | Documentation, licence, CI and contribution rules exist. It is not ready in the sense that matters until it builds |

## Where the first failures are most likely

Listed so that whoever runs the toolchain first knows where to look.

**Dart**

- `dart format` has never been applied. The formatting job in CI will fail until `dart format .` is run once and committed.
- There is no `pubspec.lock`. The pinned versions in `pubspec.yaml` were read from pub.dev on the day of writing; commit the lock file after the first `flutter pub get`.
- `lib/core/platform/pigeon_protection_gateway.dart` is the only file that touches generated Pigeon code, and `lib/core/database/app_database.dart` the only one that needs generated Drift code. Mismatches with what the generators actually emit will surface there.
- Widget tests that assert layout (text scale 2.0, tap-target and contrast guidelines, a 320-point-wide screen) were written without being able to render anything.
- Riverpod 3 and go_router 18 are recent major versions; signatures were taken from their documentation.

**Swift**

- `ios/Runner/Bridge/ProtectionBridge.swift` implements a protocol that Pigeon generates. The generated file has never been produced here, but the shape the bridge relies on was read from the generator's own source for Pigeon 30.0.4: `@async` methods become `@MainActor func … async throws` requirements, the registration entry point is `ProtectionHostApiSetup.setUp(binaryMessenger:api:)`, and data classes become structs with memberwise initializers in declaration order. `tool/check/bridge_consistency.py` checks the hand-written side against the contract. `Int64` conversions and optional handling are still unverified until it compiles.
- `ios/Runner/AI/AIBackend.swift` uses the `@Generable` and `@Guide` macros and `LanguageModelSession` from FoundationModels. It is guarded by `#if canImport(FoundationModels)` and `#available(iOS 26.0, *)`; the exact macro arguments are the likeliest thing to need adjusting.
- FoundationModels must be weak-linked for the app to launch on iOS 17 and 18. The project relies on the linker doing that automatically for a framework whose every symbol is newer than the deployment target; `tool/ci/verify_app_bundle.sh` checks the result and fails the build if it is not so.
- `swift test` runs the core on macOS. `clock_gettime_nsec_np`, CommonCrypto and the Keychain store are expected to behave the same there; the Keychain store itself is not exercised by the tests (an in-memory store is).
- Swift concurrency: the engine is `@MainActor` and the project uses Swift 5 language mode. Sendability warnings are possible; errors would be surprising.

**Xcode project and build**

- `project.pbxproj` is generated by a Python script and has only ever been read back by that same script.
- The Device Activity Report extension is an ExtensionKit extension embedded in `Extensions/`; the other three are embedded in `PlugIns/`. Both phases are written from documentation.
- Flutter's tool may want to migrate the project on first build. The generator keeps the stock template's object identifiers for that reason; if the tool rewrites the file anyway, port the change into `tool/xcodeproj/generate.py`.
- The `macos-26` runner label and its Xcode version were confirmed to exist; the workflows have never run.

**Behaviour that only a device can settle**

- Whether `AuthorizationCenter` reports the persisted status without a prompt on relaunch (see `AuthorizationService.currentStatus`).
- Whether a daily repeating `DeviceActivitySchedule` whose end is earlier than its start is accepted as an overnight interval, and delivers its callbacks as the engine assumes.
- Whether `denyAppRemoval` has any effect under individual authorization.
- How promptly the monitor extension is woken when the phone is locked, and after a restart before first unlock.
- Whether the shield configuration extension reads the App Group in time to show the custom copy.

## Deliberate decisions that differ from a literal reading of the specification

- **Name.** The specification calls the app "FocusLock" as a working title. The repository, bundle identifiers and branding use **ScrollVow**, the name on the supplied logo.
- **Source of truth.** Enforcement state lives in JSON files in the App Group container, written only by the native app, because the extensions cannot read a Dart database. The Drift database holds a mirror of the policy plus history and preferences, and contains every entity the specification lists.
- **Pending reductions apply when the app is next opened after the delay**, not at the instant the delay ends. The monitor extension never edits the policy. The effect can only be that protection lasts longer than promised, never shorter.
- **The partner PIN gates the request, not the wait.** A correct PIN lets a reduction be scheduled; the delay still applies.
- **No "time saved".** The app cannot observe app usage, so it reports only what it knows: when its shields were up and how often its shield button was pressed.
- **Material and Cupertino come from packages** (`material_ui`, `cupertino_ui`), because Flutter 3.50 no longer ships them inside the SDK.
- **Swift tests live in a Swift package** rather than an XCTest target in the Xcode project, so they run with `swift test` and need no simulator. Code that depends on Apple's Screen Time or FoundationModels frameworks (authorization error mapping, AI availability mapping, the ManagedSettings applier) is therefore not unit-tested natively; it is exercised only through the Dart layer's simulated gateway and by the acceptance tests.
- **Generated code is not committed.** `tool/bootstrap` and CI produce it.

## Next steps, in order

1. Get CI green. The Swift core already passes. Remaining: confirm the fixes for the first run's Dart errors, see what the nine test files that have never loaded report, apply `dart format` (the manual "Apply dart format" workflow does it without a local SDK), and get `flutter build ios --no-codesign` and the bundle verification through. The app target's Swift code (the Pigeon bridge, the Foundation Models integration) has still never been compiled and is the likeliest source of the next errors.
2. Optionally install the Flutter SDK locally (`tool\bootstrap.ps1`, `tool\check.ps1`): the Dart half can then be checked in seconds instead of one CI run per attempt.
3. Join the Apple Developer Program, set `ios/Config/Local.xcconfig`, and produce a development-signed build for one registered iPhone (`docs/ios-signing.md`).
4. Run acceptance tests 1 to 3 first: they show whether real blocking works at all. Record results in `docs/acceptance-tests.md`.
5. Run the remaining acceptance tests, fix what they reveal, and correct `docs/known-limitations.md` wherever observed behaviour differs from what is written there.
6. Request the Family Controls distribution entitlement for all five bundle identifiers.
7. Work through `docs/release-checklist.md`.

## Log

| Date | Entry |
| --- | --- |
| 28 November 2026 | Initial implementation written across all nine phases. Python checks pass. Nothing compiled, tested or run on a device. No commit, push or release was made |
| 28 November 2026 | Documentation set completed (contribution guide, security policy, recovery guide, release checklist). Added Dart tests for every Apple Intelligence availability state. Writing them exposed two defects, both fixed in code and neither yet run: the Apple Intelligence opt-in existed only in Settings, so "describe your routine" could never be offered during first-run onboarding (the switch is now also on the privacy step); and a failed call to the model discarded the assistant's plain-code answer (it now keeps it). Still nothing compiled or tested |
| 29 November 2026 | Published to GitHub as a public repository; first CI run (#1) on the first commit. Swift core: 133 tests pass. Dart: code generation works, 197 tests pass, 15 analyzer errors from three name clashes, nine test files not yet compiling. iOS app not yet built. Fixes written for everything the run reported; not yet confirmed by a second run |
