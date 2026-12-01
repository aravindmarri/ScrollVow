# Contributing to ScrollVow

Thank you for considering it. ScrollVow is a small, free project with an unusual constraint: its users are relying on it *not* to give in, so the bar for changes that touch protection is deliberately high.

## Where the project is

Read [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) first. The code compiles, the unsigned iOS app builds and every automated test has passed in CI. It has never been signed or run on an iPhone, so nothing about real blocking has been observed. The most valuable contributions right now are, in order:

1. Running the acceptance tests on a real iPhone and recording what actually happens ([docs/acceptance-tests.md](docs/acceptance-tests.md)). This needs a paid Apple Developer Program membership; see [docs/ios-signing.md](docs/ios-signing.md).
2. Tests for the code no automated test reaches: `ios/Runner`, `ios/Shared/Enforcement` and the extensions. [docs/testing.md](docs/testing.md) lists the gaps.
3. Following the setup guides on a machine with a Flutter SDK, on Windows or macOS, and reporting where they are wrong. So far only CI has run those commands.

An issue that reports a device result contradicting the documentation is exactly what is needed. So is a pull request that says "this did not work because …, here is the fix".

## Principles that are not up for negotiation

A change that breaks one of these will not be merged, however useful it is otherwise.

- **No instant way out.** No "ignore", "snooze", "just this once" or emergency-unlock control. With strict mode on, anything that reduces protection waits for the delay.
- **The Flutter layer cannot lift a shield.** The bridge has no call that clears shields or overwrites the policy, and must not gain one.
- **Fully offline.** No network requests, no accounts, no analytics, no advertising, no crash reporting, no remote configuration, no cloud sync.
- **AI is optional, on-device and read-only.** Only Apple's on-device system model. No tools, no reference to the protection engine, no remote or cloud model, no background inference. Its output is untrusted input.
- **Public Apple APIs only.** No private frameworks, no undocumented entitlements, no tricks to resist the owner's own control of their device.
- **Honest claims.** The app never says that something is blocked on the strength of its own request: it keeps the plan, its own records and the evidence from iOS apart ([docs/protection-integrity.md](docs/protection-integrity.md)). It never estimates "time saved", and never claims blocking cannot be bypassed. Documentation says what was observed, by whom, on what — not what ought to work.
- **Nothing sensitive in logs.** No PIN, no selection token, no schedule name or time, nothing the user typed, nothing exchanged with the language model.
- **No secrets in the repository.** No certificates, keys, provisioning profiles or team-specific configuration.

If you think one of these is wrong, open an issue to discuss the principle. Do not send a pull request that quietly works around it.

## Getting set up

- [docs/development-setup.md](docs/development-setup.md) — toolchain, code generation, layout
- [docs/windows-development.md](docs/windows-development.md) — working without a Mac
- [docs/architecture.md](docs/architecture.md) — how the pieces fit
- [docs/testing.md](docs/testing.md) — test layers and how to run them

In short: install Flutter 3.50 or later, run `tool/bootstrap`, then `tool\check.ps1` on Windows or the commands listed in the testing guide elsewhere.

## Making a change

1. Open an issue first for anything beyond a small fix, especially anything that touches protection, the bridge or stored data.
2. Work on a branch. Keep pull requests small and about one thing.
3. Run the checks. All of them, or as many as your platform allows; say in the pull request which ones you ran and where.
4. Fill in the pull request template honestly, including the "does it touch protection?" section.
5. Expect review to be slow and careful for anything in `ios/Shared`, `ios/Runner/Platform`, the extensions, `pigeons/` or `lib/features/protection`.

Commit messages: a short imperative subject line, then why the change was needed. Mention the acceptance scenarios a change affects.

## Conventions

### Both languages

- A rule that is implemented in Swift **and** Dart needs a **shared vector**: add the case to `tool/vectors/generate_vectors.py`, run it, commit the regenerated `test_vectors/`. The Python file is a third implementation; if you change a rule you change it in three places, on purpose.
- Enforcement logic is deterministic: it takes the clock, the policy and the stores as inputs. No timers, no randomness, no dependence on what happens to be in memory.
- When something cannot be read or verified, fail towards keeping protection, and tell the user.

### Dart

- Feature-first layout under `lib/features/<feature>/{domain,data,presentation}`. Domain code imports no Flutter.
- State lives in Riverpod notifiers; screens watch them and call methods. Read providers before an `await`, and check `ref.mounted` (or `mounted`) after one.
- Only `lib/core/platform/pigeon_protection_gateway.dart` imports generated Pigeon code. Everything else uses `ProtectionGateway` and the models in `protection_models.dart`.
- A new screen state — above all a failure state — gets a widget test asserting what the user is told.
- Every interactive control needs a semantic label and a tap target of at least 44 points; text must survive the largest Dynamic Type size. `test/widget/accessibility_test.dart` has the patterns.
- Format with `dart format`. The analyzer must be clean (`flutter analyze --no-fatal-infos`).

### Swift

- `ios/Shared/Sources/ScrollVowCore` must not import FamilyControls, ManagedSettings, DeviceActivity, FoundationModels, UIKit or Flutter. That is what keeps it testable with `swift test`.
- Anything that touches Apple's Screen Time frameworks goes behind a protocol with a fake (`ShieldApplying`, `SystemClock`, `SecureStore`).
- Extensions stay thin: receive the callback, call into the core, return. They do not link Flutter.
- Only the app writes the policy file. Extensions read it.
- A Swift file belongs to a target because of its folder. After adding, moving or deleting one, run `python tool/xcodeproj/generate.py` and commit the regenerated project with it. Never edit `project.pbxproj` by hand.
- New native APIs must be checked against Apple's current documentation, with availability guards where needed. Say in the pull request which documentation page you relied on.

### The bridge

To change what crosses between Dart and Swift:

1. Edit `pigeons/protection_api.dart`. Add new enum cases at the **end**; the Dart enums mirror Pigeon's by index.
2. Regenerate (`tool/bootstrap`).
3. Update `ProtectionBridge.swift` and `BridgeMappers.swift`, `pigeon_protection_gateway.dart`, `FakeProtectionGateway` and the `ProtectionGateway` interface together.
4. Keep `enum_parity_test.dart` and `bridge_surface_test.dart` passing. If the second one fails, the answer is almost never to relax it.

### Dependencies

Adding a runtime dependency is rare and needs a reason in the pull request. It must be pinned to an exact version, must contain no native iOS code unless that is the point of it, and must pass `tool/check/offline_guard.py` over the fully resolved dependency graph. Anything that can open a network connection will be declined.

## Changing how protection behaves

If a change alters what counts as a reduction, how long something waits, when a shield is raised or lowered, or who may request what:

- update `StrictModeEngine` or `ProtectionReconciler` **and** their Dart counterparts **and** the vector generator;
- add tests for the new behaviour and for the abuse case it could open;
- update [docs/threat-model.md](docs/threat-model.md) and, if users are affected, the in-app limitations text and [docs/known-limitations.md](docs/known-limitations.md);
- list the acceptance scenarios that need to be re-run.

## Documentation

- When something is compiled, tested or verified on a device for the first time, update [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) in the same change, with what was run and where.
- When a device result confirms or contradicts an entry under "Unverified behaviour" in [docs/known-limitations.md](docs/known-limitations.md), move or correct that entry.
- Do not write "works", "passes" or "verified" about something you did not run.

## Reporting bugs

Include the iPhone model, the iOS version, the ScrollVow version and build, how the build was signed, and the steps. For enforcement problems, the diagnostics export (Settings → Share diagnostics, after turning on Developer diagnostics and reproducing the problem) is designed to be safe to attach: it contains states and counts, not your schedules, selections or PIN. Read it before you post it anyway.

Security problems — a way to reduce protection without the delay, a leak of data from the device, a flaw in PIN handling — go through [SECURITY.md](SECURITY.md), not a public issue.

## Licence

ScrollVow is released under the [MIT licence](LICENSE). By contributing you agree that your contribution is licensed under the same terms. There is no contributor licence agreement.

## Conduct

Be kind and assume good faith. People come to a project like this for personal reasons; treat what they share accordingly.
