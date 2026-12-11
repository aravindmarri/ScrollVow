# Testing

ScrollVow is tested in layers, because the thing that matters most — whether iOS really shields an app — cannot be tested by any automated means available to this project.

> The suites below were written without a Dart or Swift toolchain and first ran in CI on 29 November 2026. [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md) records what passed in each run; treat that file, not this page, as the current state.

## The layers

| Layer | What it can show | What it cannot show | Runs on |
| --- | --- | --- | --- |
| Python checks (`tool/check`, `tool/xcodeproj`, `tool/vectors`) | Structure, project file consistency, offline guarantee, reference answers, and that the hand-written Swift and Dart sides of the bridge agree with the Pigeon contract (methods, DTO fields and their order, enum cases) | Anything about types or behaviour | Anywhere |
| Swift core tests (`ios/Shared/Tests`) | The rules: evaluation, blocked lists, strict mode, clock, PIN, persistence, reconciliation, the integrity monitor, the policy simulator | Anything involving Apple's Screen Time frameworks | macOS (`swift test`) |
| Dart unit tests (`test/`) | Domain logic, repository, controllers, database, the simulated engine | Native behaviour | Windows, macOS, Linux |
| Dart widget and accessibility tests (`test/widget`) | Screens, navigation, states, semantics, text scaling, contrast | Pixel-level appearance on a device | Windows, macOS, Linux |
| Integration test (`integration_test/`) | The Flutter app end to end on an iOS runtime, against the simulated engine | Blocking | iOS Simulator or device |
| Unsigned build + bundle verification | Everything compiles; extensions are embedded and configured | Entitlements, signing, behaviour | macOS |
| **Acceptance tests** ([acceptance-tests.md](acceptance-tests.md)) | **Blocking** | — | A physical iPhone with a signed build |

Only the last layer justifies the sentence "ScrollVow blocks apps".

## Running them

### Everything available on Windows

```powershell
powershell -ExecutionPolicy Bypass -File tool\check.ps1
```

### Individually

```sh
# Python (no dependencies)
python tool/check/lint_structure.py
python tool/check/offline_guard.py
python tool/check/bridge_consistency.py
python tool/xcodeproj/generate.py --check
python tool/vectors/generate_vectors.py && git diff --exit-code -- test_vectors

# Dart (after tool/bootstrap)
dart format --output=none --set-exit-if-changed lib test pigeons integration_test
flutter analyze --no-fatal-infos
flutter test
flutter test test/features/protection          # one folder
flutter test --name "pending changes"          # by name
dart pub deps --json | python tool/check/offline_guard.py --deps-json -

# Swift (macOS)
swift test --package-path ios/Shared
swift test --package-path ios/Shared --filter StrictModeEngineTests

# iOS (macOS)
flutter build ios --release --no-codesign
bash tool/ci/verify_app_bundle.sh build/ios/iphoneos/Runner.app
flutter test integration_test -d <simulator id>
```

CI (`.github/workflows/ci.yml`) runs all of the above on every push and pull request.

The integration test runs there through `tool/ci/run_integration_test.sh`, because a test that drives a simulator can hang, and has. Each attempt gets 20 minutes. One that overruns is stopped, its log and a screenshot of the simulator are published as an artifact named `ios-integration-evidence`, and the test is tried once more on a restarted simulator. A run that needed the second attempt carries a warning. A test that *fails* is never tried again.

## Shared vectors

Several rules exist twice — in Swift, where they are enforced, and in Dart, where they drive previews and the simulated engine. To stop the two from drifting, the expected answers come from a third implementation:

```mermaid
flowchart LR
    Py["tool/vectors/generate_vectors.py<br/>(reference implementation)"] --> JSON["test_vectors/*.json"]
    JSON --> Swift["SharedVectorTests.swift"]
    JSON --> Dart["shared_vectors_test.dart"]
```

| File | Cases | Rule |
| --- | --- | --- |
| `coverage_cases.json` | 10 | Which minutes of the week a set of schedules covers |
| `evaluation_cases.json` | 41 | What is active at a given minute, which blocked lists should be shielded, when it ends, what comes next. The cases with vows are on calendar days; every weekly case is also replayed on two calendar weeks, which must give the same answer |
| `strict_cases.json` | 129 | Whether a change is a reduction, how many minutes it removes, how long it waits. Includes every list operation, what is known about which lists contain which, every vow operation: making, editing, extending, shortening, ending early, deleting, moving schedules between owners, and the bounds on vow days; and setting, lowering, raising and removing a daily limit |
| `validation_cases.json` | 76 | Which policies, schedules, lists, vows and daily limits are rejected, and with which code |
| `planner_cases.json` | 12 | Which DeviceActivity activities a policy needs; a draft's schedules need none; limits need one shared activity |
| `simulation_cases.json` | 29 | What a policy does over consecutive days: segments, pending changes, clock changes, vows starting and ending, and every note the simulator makes |
| `integrity_cases.json` | 40 | The state, the three levels of knowledge and the findings for a set of observed facts |
| `vow_cases.json` | 20 | The state of each vow on a given day with given waiting changes, and what settling files away |

That is 335 cases. To add a case, edit the generator, run it, and commit the regenerated JSON. CI fails if the committed files differ from what the generator produces. Three implementations agreeing is good evidence; it is not proof, since all three were written by the same author from the same understanding.

## What the suites cover

### Swift (`ios/Shared/Tests/ScrollVowCoreTests`, 228 test functions)

| File | Subject |
| --- | --- |
| `SharedVectorTests` | Replays all eight vector files |
| `ScheduleEvaluatorTests` | Overnight windows, weekends, daylight-saving transitions, time zones |
| `StrictModeEngineTests` | Reductions, delays, replacement, cancellation, activation, due changes |
| `ConservativeClockTests` | Monotonic credit, restarts, clock jumps, time-zone grace, and the day vow decisions are made on |
| `PinVaultTests` | Format rules, PBKDF2 known answers, verification, lockouts, removal |
| `PersistenceTests` | Policy store checksums and backup, event journal, diagnostics log rotation |
| `ProtectionReconcilerTests` | Overlaps, boundary lookahead, one store per list, clearing stores nobody needs, fail-closed (including when the run-time state is lost too), missed boundaries, events, with recording fakes |
| `BlockedListTests` | Lists in the policy, the list operations, coverage per list, what counts as a reduction when lists differ |
| `PolicySimulatorTests` | Days from a time zone (including the days the clocks change), where a moment falls, pending changes |
| `IntegrityMonitorTests` | Gathering facts from a reconciliation, evidence levels, findings |
| `RoutineValidatorTests` | Validation of AI-proposed schedules; numeric grounding |
| `ShieldCopywriterTests` | Shield wording; a vow's day and its own lines (FutureMe); the Mindful question; messages saved before vows |
| `VowEngineTests` | Calendar days, vows shielding only within their period, early ends waiting for the delay, settling, progress, persistence, restoring vows through activation |
| `ChangeHistoryTests` | The bounded history and what each record holds |
| `BudgetTests` | Daily limits: the rules, recording a reached limit, the activity they need, the shield from the report to midnight, never lifting a schedule, removal, persistence |

### Dart (`test/`, 836 tests)

| Area | Files |
| --- | --- |
| Shared vectors | `shared_vectors_test.dart` |
| Vows | `features/vows/vow_engine_test.dart`, `features/vows/vow_presentation_test.dart`, `widget/vows_screen_test.dart` |
| Change history | `features/history/change_history_test.dart` |
| Schedules | `features/schedules/schedule_domain_test.dart` |
| Blocked lists | `features/schedules/blocked_lists_domain_test.dart`, `widget/blocked_lists_screen_test.dart` |
| The seven-day preview | `features/schedules/simulation_presentation_test.dart`, `widget/simulation_screen_test.dart` |
| Protection health | `features/health/health_presentation_test.dart`, `widget/health_screen_test.dart` |
| Strict mode | `features/protection/strict_policy_test.dart` |
| Repository and migrations | `features/protection/protection_repository_test.dart`, `core/database/app_database_test.dart` |
| State management and bridge errors | `features/protection/controllers_test.dart` |
| Simulated engine | `core/platform/fake_gateway_test.dart` |
| Bridge contract | `core/platform/enum_parity_test.dart`, `core/platform/bridge_surface_test.dart` |
| Statistics | `features/insights/statistics_test.dart` |
| Daily limits | `features/budgets/budget_test.dart` |
| Patterns (VowSense) | `features/insights/vow_sense_test.dart` |
| Calendar (LifeSync) | `features/lifesync/lifesync_planner_test.dart`, `features/lifesync/lifesync_screen_test.dart` |
| Dashboard states | `features/dashboard/status_presentation_test.dart`, `widget/dashboard_screen_test.dart` |
| Onboarding | `widget/onboarding_flow_test.dart` |
| Accessibility | `widget/accessibility_test.dart` |
| Apple Intelligence availability | `features/ai_assistant/ai_availability_test.dart` — every unavailable state, the opt-in, the plain-code fallbacks for the summary and the assistant, and that a suggested routine only fills in a draft |

### Not covered by automated tests

Be aware of what is missing:

- **Everything in `ios/Runner` and `ios/Shared/Enforcement`**: the bridge, `AppEngine`, authorization, the picker, monitoring registration, the ManagedSettings applier with its store per list, the token store and its comparison of lists, the registration of daily limits, the calendar reader, notifications, and the FoundationModels calls. They depend on Apple frameworks that need entitlements and a device. There is no XCTest target in the Xcode project. What these files *decide* has been moved into the core where it is tested (the status, the integrity report, the simulation); what they *do* with Apple's frameworks is not.
- **The extensions themselves.** They are thin wrappers around tested code, but the wrappers are untested. That includes the shield extension recording that a shield was drawn, which is the evidence Protection health relies on.
- **The real bridge.** Dart tests use `FakeProtectionGateway`. Agreement between it and the Swift engine rests on the shared vectors and on both having been written to the same rules.
- **Appearance.** There are no golden-image tests.

These gaps are what the acceptance tests exist to close.

## Writing tests

- A new rule in the Swift core gets a Swift test. If Dart mirrors the rule, it also gets a shared vector.
- A new screen state gets a widget test that asserts what the user is told, especially when the state is a failure. "Active" must never be shown on the strength of a call that failed, and nothing may say that something is blocked without evidence from iOS.
- Use the fakes. `FakeClock` (Swift) lets a test move the wall clock, the monotonic clock and the time zone independently; `FakeProtectionGateway` (Dart) lets a test fail any call, revoke authorization, or advance time.
- Do not assert on anything that would require a PIN, a token or a schedule name to be logged.
- A test that needs a device belongs in [acceptance-tests.md](acceptance-tests.md), written as a procedure with an expected result.

## Reporting results honestly

When you run a suite, say what ran and where: the command, the platform, the toolchain version, the numbers. A device result names the iPhone model, the iOS version, the build and the date. "Should pass" is not a result.
