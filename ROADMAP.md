# Roadmap

ScrollVow is moving from a schedule-based blocker to a commitment platform: a place to make a promise about your attention, see exactly what that promise will do, and trust the app to tell you the truth about whether it is being kept.

This file is the plan. [docs/feature-matrix.md](docs/feature-matrix.md) says how far each feature has got, [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) says what was actually run, and [COMPETITOR_ANALYSIS.md](COMPETITOR_ANALYSIS.md) says why these features and not others.

## What does not change

- Free, MIT-licensed, no premium tier.
- No account, no server, no analytics, no advertising, no external AI service. Nothing leaves the device unless the user shares it.
- The native Swift engine is the only thing that enforces. Flutter asks; Swift decides. No AI component can change the policy.
- A change that weakens protection waits. A change that strengthens it does not.
- The app never says more than it knows. It does not claim to be unbreakable, does not show "blocked" without evidence, and does not invent usage figures.
- Public Apple APIs only.

## Phases

Each phase ends with its automated checks passing in CI and a report of what was and was not verified. A phase that needs an iPhone to finish says so; it is not called done on the strength of a simulator.

### Phase 0: audit and planning

_Done on 30 November 2026. CI run #10 passed on the branch._

- Read the whole repository; record what exists and what is weak (below).
- Research the field ([COMPETITOR_ANALYSIS.md](COMPETITOR_ANALYSIS.md)).
- Check every planned feature against Apple's documentation ([docs/feature-matrix.md](docs/feature-matrix.md)).
- Record the CI baseline ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)).

### Phase 1: reliability

_Written, compiled and passing its automated tests on 30 November 2026 ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)). Not observed on an iPhone: scenarios 21 to 28 in [docs/acceptance-tests.md](docs/acceptance-tests.md) are waiting for a signed build._

The foundation the rest stands on. Nothing in later phases is worth having if the engine underneath cannot say what state it is in.

- **Blocked lists**: named selections, so that each schedule can block its own set of apps. One system shield store per list.
- **VowGuard**: one integrity report that separates what the plan intends, what the app can observe, and what iOS has been seen to do; a protection health screen with a recovery action for every finding that can be acted on.
- **Policy simulator**: the next seven days, hour by hour, with overlaps, gaps, pending changes, daylight-saving changes and monitoring capacity, computed by the same rules that enforce.
- **Recovery**: serialised policy writes; no fail-open when run-time state is lost; repairs offered from the health screen.
- **Enforcement tests**: the decisions that lived next to Apple's frameworks move into the tested core.
- **Device validation kit**: acceptance scenarios for everything above.

### Phase 2: commitment platform

_Written, compiled and passing its automated tests on 30 November 2026 (CI run #29, [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)). Not observed on an iPhone: scenarios 29 to 35 in [docs/acceptance-tests.md](docs/acceptance-tests.md) are waiting for a signed build. Pauses before opening and usage budgets for Mindful moved to Phase 3; an accountability partner per vow to Phase 4._

- **Vow Engine**: a commitment has a name, a motivation, a start and an end, schedules, lists, a mode and a cooldown. A deterministic state machine: draft, scheduled, active, change pending, completed, recovery pending, interrupted.
- **Modes**: Mindful (pauses and reflection through the shield), Focus (schedules and instant sessions), Vow (no override, mandatory cooldown).
- **Change history** kept on the device.
- **FutureMe**: messages to yourself, per commitment, approved before they can appear on a shield.
- **Migration**: nothing is weakened. As built, an existing policy is not converted into a vow: it reads unchanged and keeps working under its own rules, and vows are added beside it. Moving a schedule into a vow is an ordinary change, judged like any other.

### Phase 3: offline intelligence

_Written, compiled and passing its automated tests on 1 December 2026 (CI run #40, [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)). Not observed on an iPhone: scenarios 36 to 42 in [docs/acceptance-tests.md](docs/acceptance-tests.md) are waiting for a signed build. Pauses before opening for Mindful are deferred. VowSense's patterns are worded by plain code; reflection prompts drawn from them, and on-device wording, are not built. Conflicts and diagnostics are explained where they already were: the preview's notes and Protection health's remedies._

- **VowSense**: deterministic pattern analysis first, the on-device model only for wording. Routine and commitment suggestions that the user reviews and the validator checks.
- **LifeSync**: protection windows from selected calendars, with buffers. A calendar change never weakens an active strict commitment.
- **Usage budgets**: daily thresholds through DeviceActivity events.

### Phase 4: behaviour

_Written on the branch `claude/project-thread-uyudyf` and passing its automated tests in CI ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)); scenarios 43 to 49 in [docs/acceptance-tests.md](docs/acceptance-tests.md) wait for a signed build. VowPartner's signed in-person approvals became partner codes from any authenticator app: the same expiry and replay protection, and the partner needs nothing installed._

- **VowReset**: alternatives to scrolling, recorded only when the user says so.
- **VowPartner**: approval history; partner codes (RFC 6238) from the partner's own authenticator app, each accepted once.
- **VowKey**: commodity NFC tags and QR codes as optional physical friction.

### Phase 5: experience

_Written on `claude/project-thread-uyudyf` and passing its automated tests ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)): a Today strip on Home, Shortcuts and Siri that can only add protection, a reason written at onboarding that goes on the shield, and an accessibility review of the screens added since Phase 2. A Watch app is left until a signed build exists. Widgets, a Live Activity, Plan tomorrow and Week in review were added after Phase 6 (see the changelog); none has been seen on a device. The palette was checked for contrast in Phase 2 and is kept._

- Redesign: Today, Vows, Insights, Settings; a new palette checked for contrast; calm motion.
- Onboarding built around a first commitment.
- Widgets, Live Activities, App Intents, an Apple Watch companion.
- Accessibility review; localization readiness.

### Phase 6: release preparation

_Written on `claude/project-thread-uyudyf`: encrypted backup and restore, a dependency audit in CI, a security and performance review ([docs/security-review.md](docs/security-review.md)), App Store and TestFlight preparation ([docs/app-store.md](docs/app-store.md)), and the Safari decision (not built: see [docs/feature-matrix.md](docs/feature-matrix.md), row 21). Contribution guidelines were already in [CONTRIBUTING.md](CONTRIBUTING.md)._

- Security and performance review; dependency audit; encrypted local backup and restore.
- App Store and TestFlight preparation; contribution guidelines.
- Decision on the experimental Safari extension.

## Audit of the existing code

Made on 29 November 2026 at commit `93a0b3b`, by reading every Swift file, the bridge contract, the Dart domain, gateway, repository and screens, the tests, the tooling and the workflows.

### What is sound and is kept

- One enforcement algorithm (`ProtectionReconciler`) that re-evaluates the whole policy on every trigger and never clears anything when the configuration is unreadable.
- Strict mode as a pure function (`StrictModeEngine`) with a single entry point for every policy change, and a clock that cannot be advanced by changing the time (`ConservativeClock`).
- A bridge with no call that clears shields or overwrites the policy, checked by a test and by `tool/check/bridge_consistency.py`.
- Rules written three times (Swift, Dart, Python) and held together by shared vectors.
- An offline guard over sources and the resolved dependency graph.

### Findings

| # | Finding | Severity | Where | Dealt with in |
| --- | --- | --- | --- | --- |
| A1 | **Lost update.** Policy changes read the policy, then wait (authorization refresh, PIN check on another thread, Apple's picker), then save a document built from the earlier read. Another change, or a foreground reconciliation applying a due change, can run in between and be overwritten | High | `AppEngine+Changes.swift` | Phase 1. **Done**: a change does its waiting first, then reads, decides and saves with nothing awaited in between |
| A2 | **Fail-open corner.** If the policy file, its backup and the run-time state file are all missing, the engine concludes that this is a fresh install and clears every store, even if shields are up | Medium | `ProtectionReconciler` | Phase 1. **Done**: the stores themselves are consulted; covered by reconciler tests |
| A3 | **"Verified" overstates.** The green "Protected" state rests on reading back the app's own store settings. That shows the request was recorded, not that iOS is shielding anything. Nothing records that a shield was ever drawn | Medium | `AppEngine.makeStatus`, shield extensions | Phase 1. **Done**: VowGuard evidence levels; Home says Active, and is green only with evidence |
| A4 | **One list for everything.** Every schedule shields the same selection | Medium | `ManagedSettingsShieldApplier`, `SelectionStore` | Phase 1. **Done**: blocked lists |
| A5 | **Coverage is counted in minutes only.** With more than one list, removing time from a schedule that blocks a larger list would not count as a reduction if a schedule with a smaller list covered the same minutes | High once lists exist | `StrictModeEngine.assess` | Phase 1. **Done**: coverage is compared per list; in the shared vectors |
| A6 | **Silent save failures.** A few writes use `try?` and report nothing | Low | `AppEngine+Changes.swift`, `StateFiles` | Phase 1. **Done** for policy writes. Writes of the run-time state and settings files still report failure only through a return value that callers do not check |
| A7 | **Untested native code.** Nothing in `ios/Runner`, `ios/Shared/Enforcement` or the extensions is reached by a test | Medium | Native targets | Phase 1 moved the decisions into the core (**done**: status, integrity, simulation). The adapters remain untested until a device exists |
| A8 | **The real bridge has never carried a call.** The integration test replaces it with the simulated engine | Medium | `integration_test/` | Needs a signed build or an XCTest host; recorded as open |
| A9 | **Status logic lives in the app target.** `makeStatus` decides between active, scheduled and degraded next to UIKit, where no test can reach it | Medium | `AppEngine.swift` | Phase 1. **Done**: replaced by the integrity monitor in the core |
| A10 | **Repeated coverage allocation.** A 10,080-entry array is rebuilt for each schedule on every evaluation | Low | `WeekCoverage` | Measure on a device before changing; the extension's memory limit is the concern |
| A11 | **No dependency advisory check in CI** | Low | Workflows | Phase 6. **Done**: `tool/check/dependency_audit.py` fails on advisories, retractions and discontinued packages |
| A12 | **English only; iPhone only** | Product | Everywhere | Phase 5 |

Not found: networking code, secrets in the repository, a path that removes a shield outside the reconciler, a log statement carrying a PIN, token or schedule name.

## Risks

| Risk | Why it matters | Mitigation |
| --- | --- | --- |
| **No signed build.** Everything about real blocking is unobserved | The reliability phase can be tested only as logic | Each phase lists the device scenarios it adds; nothing is marked device-verified |
| **Shield store per list is untried on a device** | If iOS does not combine named stores as documented, lists would not add up | Acceptance scenarios 21 to 23 |
| **Evidence from the shield extension** | It assumes iOS calls the configuration extension whenever a shield is drawn; the system may cache | Reported as "last seen", never as "not blocked" |
| **The monitor extension's limits** | More stores and more files per reconciliation, inside a small memory and time allowance | One call per store to clear; no model, no database, no Flutter in the extension |
| **A simulator job that hung once** | CI can report a hang instead of a result | Deadline, evidence and one retry are in place; the cause is still unknown |
| **Scope** | Six phases written by one contributor | Phases are independent; each ends in a working, green state |
