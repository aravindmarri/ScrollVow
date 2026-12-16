# Development status

_Last updated: 12 December 2026._

## Summary

The whole application has been **written**: the Flutter app, the Swift protection engine, four extension targets, the Xcode project, the tests, the CI workflows and the documentation.

It was written on a Windows machine that had no Flutter SDK, no Dart SDK, no Swift toolchain and no Xcode, with no Apple developer account and no iPhone. The first compilers to see it were GitHub's, on 29 November 2026:

- **The Swift rule engine compiles and its 133 tests pass** (`swift test`, Xcode 26.6, Swift 6.3.3).
- **The iOS app builds.** `flutter build ios --release --no-codesign` succeeds: the Flutter code, the Swift engine, the Pigeon bridge, the Foundation Models integration and all four extensions compile and link, and the bundle check passes. The build is unsigned, so it carries no entitlements and cannot be installed.
- **The Dart code is analyzer-clean and formatted, and all 346 of its tests pass**, on Ubuntu and on Windows.
- **The Flutter layer runs on an iOS simulator** (iPhone 17 Pro, iOS 26.5). The integration test goes through onboarding to an activated dashboard and opens every tab, against the simulated engine. A simulator cannot shield anything, so this says nothing about blocking.
- **The simulator job has hung once.** It passed in runs #5, #6 and #8; in run #7, on the same code as #6, it hung until GitHub cancelled it. The cause is unknown. The job now has a deadline and keeps what a stopped attempt leaves behind.
- **Nothing has run on a device**, and nothing can until there is a signed build. Whether iOS actually blocks anything is still unproven.

Every CI job passed in runs #5, #6 and #8 on 29 November 2026. That is the limit of what can be shown without an Apple developer account: everything past it needs a signed build on an iPhone.

Treat every statement about behaviour below as a description of what the code is meant to do until the corresponding level says otherwise. Details are in the sections "First CI run" to "Fourth CI run".

This document is the single place where that distinction is kept. Update it whenever a level changes, and only on the basis of something that was actually run.

The summary above describes `main` as it was at commit `93a0b3b`. Phases 1 and 2 (blocked lists, protection health, the seven-day preview, vows, focus sessions, FutureMe and the change history) were merged into `main` on 1 December 2026. The branch `feature/scrollvow-next-generation` is ahead of it with Phase 3: daily limits, patterns and calendar protection. All of it compiles and passes its automated tests, and all of it is equally unobserved on a device. See the next section.

## Next-generation work

From 29 November 2026 the project follows [ROADMAP.md](ROADMAP.md) on the branch `feature/scrollvow-next-generation`. Everything outside this section describes `main` at commit `93a0b3b` unless it says otherwise.

**Baseline.** CI run #9 on `93a0b3b`: every job passed. 133 Swift tests; 346 Dart tests on Ubuntu and on Windows with a clean analyzer; the unsigned iOS build with its bundle check; the integration test on an iPhone 17 Pro simulator (iOS 26.5) at the first attempt. This is the state every later phase is compared with.

**Phase 0 (audit and planning).** Documents only: the roadmap with the audit findings, the competitor analysis and the feature matrix. No behaviour changed. CI now also runs on `feature/**` branches. CI run #10 on `b8eaf34`: every job passed.

### Phase 1: reliability

Built on the branch in four commits: `d102698` (the native side), `6732533` and `46a64e2` (the Flutter side, then `dart format`), and `27bbe1d` (two corrected tests). What was built:

- **Blocked lists.** The main list and up to eight named ones; each schedule blocks one list; one system shield store per list, from a fixed set that is checked in full on every run. A change is judged per list, so the same hours on a list with less on it do not stand in for hours that were removed.
- **Protection health (VowGuard).** One report from a pure function in the core: a state, three separate statements (what the plan intends, what the app's own settings read back, whether iOS has been seen to draw a shield) and findings, with a remedy wherever the app can offer one. The shield extension records when a shield was drawn; the app counts schedule boundaries the background check missed. See [docs/protection-integrity.md](docs/protection-integrity.md).
- **The policy simulator.** The next seven days by the rules that enforce, with pending changes, clock changes and explanations; also for an edit that has not been saved.
- **Recovery and the audit findings.** Policy changes decide and save without waiting in between (A1); a lost run-time state no longer makes the engine clear a shield that is up (A2); a failed policy save is reported (A6); the status is worked out in the tested core (A9). The recovery copy in the Flutter database now includes the blocked lists.
- **Wording.** Home says "Active" where it said "Protected", and is green only for a stretch in which iOS has been seen to draw a shield (A3).

#### Where each part stands

| Part | Written | Compiled | Tested by | Device-verified |
| --- | :-: | :-: | --- | :-: |
| Rules for lists: the policy model, validation, strict mode and coverage per list | Yes | Yes | Swift tests and the shared vectors; the Dart mirror replays the same vectors | No |
| One shield store per list, clearing every store nobody needs, clearing the stores of the earlier design (`ProtectionReconciler`) | Yes | Yes | Reconciler tests, with a recording stand-in for the stores | No (scenarios 21 to 23) |
| The real stores, token files and comparison of lists (`ManagedSettingsShieldApplier`, `SelectionStore`) | Yes | Yes | Nothing. They need ManagedSettings and Apple's tokens | No |
| The integrity judgement (`IntegrityMonitor`) | Yes | Yes | Swift tests, 40 shared vectors, the Dart mirror | Not applicable: a pure function |
| Gathering the facts in `AppEngine`; the shield extension's record that a shield was drawn | Yes | Yes | The gathering function is tested in the core with stand-ins. The calls into ManagedSettings and DeviceActivity, and the extension's write, are not | No (scenarios 24, 25, 27) |
| The policy simulator | Yes | Yes | Swift tests, 21 shared vectors, the Dart mirror | Its agreement with what a phone does: No (scenario 26) |
| The bridge: 32 calls, the new report and simulation types | Yes | Yes, on both sides | `bridge_consistency.py`, the enum parity test, the bridge surface test. The real bridge has still never carried a call | No |
| The Flutter screens: Protection health, the preview, Blocked lists, the list chooser in the editor | Yes | Yes | Widget and accessibility tests against the simulated engine | No |
| Policy changes without a wait between reading and saving; no ignored save failure (`AppEngine`) | Yes | Yes | Nothing: no test reaches `AppEngine` | No |
| No clearing of shields when the run-time state is lost | Yes | Yes | Reconciler tests | No (scenario 28) |
| Database schema 2 (blocked lists) | Yes | Yes | A test that upgrades a version 1 database in place | No |

#### CI runs for Phase 1

All on 30 November 2026 (UTC), on `feature/scrollvow-next-generation`.

| Run | Commit | Result | What was observed |
| --- | --- | --- | --- |
| #11 | `d102698`, the native side alone | Failed, as expected | **Swift core passed: "Executed 187 tests, with 0 failures"**, no warnings. Dart formatting and the simulator job passed (the integration test does not load the Pigeon gateway, so it compiled; the Swift app target therefore compiled for the simulator). The bridge consistency check, analysis and tests on both systems, and the unsigned device build failed, because the Dart side of the new bridge was not in the commit yet |
| #12 | `6732533` | Cancelled | Superseded within a minute by the formatting commit |
| #13 | `46a64e2`, the whole of Phase 1 | Failed | **The unsigned iOS app built**: the first device build of the new engine, bridge and enforcement code. Swift core 187/187. Static checks, formatting and the simulator job passed. `flutter analyze`: no errors or warnings, one style hint. `flutter test`: **593 passed, 2 failed**, the same two on Ubuntu and on Windows |
| #14 | `27bbe1d`, the two tests corrected | **Passed, every job** | Swift core: "Executed 187 tests, with 0 failures" (Xcode 26.6, Swift 6.3.3). `flutter test`: **595 passed, 0 failed** on Ubuntu and on Windows. `flutter analyze`: one style hint, no errors or warnings. Offline guard over the resolved dependency graph: 56 runtime packages, 0 problems. The unsigned iOS build passed with its bundle check: minimum iOS 17.0, all four extensions embedded with the right identifiers, FoundationModels weak-linked; a 9.7 MB unsigned artifact. Integration test: "Simulator: iPhone 17 Pro, iOS-26-5", "1 test passed", at the first attempt |
| #15, #16 | `86b8490`, `187f033` | Cancelled | Each was superseded by the next push before it finished |
| #17 | `68cfb28`: help text, one null-aware call and documentation on top of `27bbe1d` | Six jobs passed; **the simulator job never started** | `flutter analyze`: "No issues found!". `flutter test`: 595 passed, 0 failed, on Ubuntu and on Windows. Swift core 187/187. The unsigned iOS build and its bundle check passed. For the simulator job GitHub reported "The job was not acquired by Runner of type hosted even after multiple attempts", with a notice about limited capacity for macOS arm64 runners, on the first attempt and again when the job was re-run. Nothing ran, so there is no log and no result |
| #18 | `e53fc78`: the record of runs #15 to #17, nothing else changed | **Passed, every job**, the simulator job at its second attempt | The six other jobs as in #17. The simulator job got a runner. Its first attempt was stopped by the 20-minute deadline; the second, on a restarted simulator, passed: "Simulator: iPhone 17 Pro, iOS-26-5", "1 test passed". The run carries the warning and the `ios-integration-evidence` artifact |

What the two failing tests in run #13 were:

- **Both were faults in new tests, not in the app.** One read a day card's label from the card's own semantics node, which is empty because the card merges its contents; a screen reader is given the merged text, and the test now reads that. The other tapped the Protection health entry on Home at the largest text size, where the status block fills the screen and the entry is below it; the test now scrolls to it.
- The style hint was a `policy == null ? null : policy.listName` that reads better as `policy?.listName`. It was corrected in `858c541`, and in run #17 the analyzer reports no issues.
- **In run #17 the simulator job did not run at all.** GitHub did not give it a runner, on two attempts. That was a statement about GitHub's capacity on the day, not about the code, and it was also not a pass. Run #18, on the same code plus this document, is the pass.
- **Run #18 caught the hang that run #7 could not explain, and this time there is a log.** The first attempt built the app, installed it and launched it on the simulator (`simctl launch` returned a process identifier). The test runner then printed "Waiting for VM Service port to be available..." and nothing more for almost thirteen minutes, until the deadline stopped it. No test had started: the stopped attempt reports "0 tests passed". So the hang is between launching the app and the test runner connecting to it, before any of ScrollVow's test code runs. The same symptom would explain run #7, but that run left no log, so that is a guess.
- **The retry path works on a runner.** It had only been exercised on the development machine. Here the deadline helper stopped the attempt and what it had started, the wrapper kept the log and a screenshot, restarted the simulator and ran the test again, which passed in under eight minutes. A hang now costs twenty minutes and a warning instead of six hours and no answer.

What these runs established:

- **Everything in Phase 1 compiles**, in Swift 6.3.3 and Dart, including the parts no compiler had seen: the rewritten `AppEngine`, the Swift bridge with the new report and simulation types, the store per list, and the shield extension's evidence record.
- **The three implementations of the rules agree** (Swift, Dart, Python) on 210 shared cases, 61 of them new for the simulator and the integrity monitor.
- **The Flutter screens behave as written against the simulated engine**: a list can be created, filled, renamed and deleted; a list in use cannot be deleted; a removal from a list in use waits; the preview draws a waiting change from the moment it may apply; Protection health never says more than the simulated engine reported.

What they did not establish:

- **Anything about an iPhone.** No job signs the app. Whether iOS combines the list stores, whether the shield extension's record is ever written, whether the background check runs at boundaries: all unobserved. Scenarios 21 to 28 in [docs/acceptance-tests.md](docs/acceptance-tests.md) exist for exactly these, and all 28 read "Not executed".
- **Anything about `AppEngine` at run time.** It compiles. The fix for the lost update (A1) is in code that no test reaches.
- **The real bridge.** Still never used: the tests and the simulator job use the simulated engine.

Blocker for device validation, unchanged: a signed build needs a paid Apple Developer Program membership ([docs/ios-signing.md](docs/ios-signing.md)), and the project has none.

### Phase 2: commitment platform

Built on the branch in these commits: `c5cc8c8` (the native side of the Vow Engine), `333e376` (vow decisions on the conservative clock, and bounds on vow days, from the automated security review of `c5cc8c8`), `41c42f8` (the Dart mirror, restore with vows, database schema 3; formatted as `eb11e61`), `7b283fa` (the Vows tab and focus sessions), `8285315` (the change history; formatted as `eee719c`), and `5748a78`, `7e93bbc` and `50357e0` (FutureMe, milestones, the journal, the Mindful question, and this documentation). What was built:

- **Vows.** A commitment in the policy document (schema 3): a name, a private reason, a first and last day (1 to 365 days, or open-ended), a mode (Mindful, Focus, Vow), a delay of its own, and schedules that belong to it. Seven states, worked out and never stored. Weakening a vow waits for its delay; strengthening applies at once; removal is judged per owner so that a schedule cannot be moved to a gentler owner to skip the wait. Two days after its end a vow's schedules are filed away with it.
- **Calendar evaluation.** Shields are now evaluated on calendar days so that a vow's schedules count only within its period. For schedules outside any vow every answer is the weekly answer; the shared vectors check this on every weekly case.
- **Vow days on the conservative clock.** Whether a vow has finished is decided on the earliest believable day, not on the device clock alone. Found by the automated security review of the first native commit and fixed before anything else was built on it.
- **Focus now**: one-day Focus vows from the current minute.
- **FutureMe, milestones, journal**: up to three approved lines per vow on the shield while that vow is blocking, with the vow's day and never its name; milestone days; private notes per vow in the local database.
- **Mindful**: no delay, and a reflection question on the shield. Pauses before opening and budgets are Phase 3.
- **Change history**: a bounded native record of every request and what became of it, read-only over the bridge.
- **Migration.** Existing policies are not converted: a version 2 document reads unchanged and behaves exactly as before, with its schedules under the policy's own rules. Vows are added beside them. Restoring from the app's own copy brings vows back as they were.

#### Where each part stands

| Part | Written | Compiled | Tested by | Device-verified |
| --- | :-: | :-: | --- | :-: |
| Vow rules: the model, validation, the vow operations, per-owner cooldowns, calendar coverage and evaluation, states, settling (`ScrollVowCore`) | Yes | Yes | Swift tests and 335 shared vector cases (20 of them vow cases, and vow cases in five other files); the Dart mirror replays the same files | No (scenarios 29, 30) |
| The day vow decisions are made on (`ConservativeClock.decisionDay`) and the bounds on vow days | Yes | Yes | Swift tests and vectors | No (scenario 31) |
| `AppEngine`: settling on reconcile, the decision day, restore with vows, the change history | Yes | Yes, in the unsigned iOS build | Nothing reaches `AppEngine`. What it calls is tested in the core | No (scenarios 31, 34, 35) |
| The bridge: 33 calls; vows, their states and the engine's day in the policy; `getChangeHistory`; structured shield messages | Yes | Yes, on both sides | `bridge_consistency.py`, the enum parity test, the bridge surface test. The real bridge has still never carried a call | No |
| The shield copy: the vow's day, FutureMe lines, the Mindful question (`ShieldCopywriter`); reading messages saved by earlier versions | Yes | Yes | Swift tests | No (scenario 33) |
| The Flutter screens: the Vows tab, a vow's page, the editor, Focus now, the change history, milestones, FutureMe, the journal | Yes | Yes | Widget and accessibility tests against the simulated engine | No |
| Database schema 3 (vows, the schedules' vow, the journal) | Yes | Yes | Tests that upgrade version 1 and version 2 databases in place, and a mirror and restore test | No |

#### CI runs for Phase 2

All on 30 November 2026 (UTC), on `feature/scrollvow-next-generation`. Several runs were cancelled by the next push before GitHub had a macOS runner free; they are listed so that no number is missing.

| Run | Commit | Result | What was observed |
| --- | --- | --- | --- |
| #20 | `c5cc8c8`, the native side alone | Failed, as expected | **Swift core: "Executed 202 tests, with 1 failure".** The failure was a test fault: the vector with an unknown vow mode cannot even be decoded in Swift, where the mode is a closed enum, so the test now treats that decoding failure as the rule (`333e376`). The Dart jobs and the bridge check failed because the Dart side was not in the commit; formatting failed on one line of the Pigeon contract over 100 columns. The macOS build jobs were cancelled by the next push |
| #21, #22 | `333e376`, `41c42f8` | Cancelled | Superseded within minutes. #21's Dart failures were the expected ones (no Dart side yet) |
| #23 | `eb11e61`, the Dart mirror formatted | Cancelled after the Dart jobs had passed | **Dart analysis and tests passed on Ubuntu and on Windows**: the mirror replays every vector, vow cases included. Formatting and the static checks passed. The macOS jobs were still queued when the Vows tab was pushed |
| #24 | `7b283fa`, the Vows tab | Failed | `flutter test`: 752 passed, 1 failed: the large-text test of the Vows screens scrolled down looking for a button above, because the list keeps its position when it is returned to. A test fault, corrected in `8285315`. Formatting failed on the new files |
| #25 | `8285315`, the change history | Cancelled | Superseded by its formatting commit |
| #26 | `eee719c`, formatted | Failed: Swift core never ran | **The unsigned iOS app built** with vows, the conservative decision day, restore with vows and the change history, and passed its bundle check. The simulator test passed. Dart analysis and tests passed on both systems; formatting and the static checks passed. Swift core: "The job was not acquired by Runner of type hosted even after multiple attempts" |
| #27 | `7e93bbc` | Cancelled | Superseded by its formatting commit |
| #28 | `3fc1f1f`, all of Phase 2 formatted | Failed: one Dart test | **Swift core: "Executed 219 tests, with 0 failures"**, the first run of every Phase 2 Swift test. **The unsigned iOS build and its bundle check passed** (FoundationModels weak-linked, all four extensions embedded, a 9,964,777-byte unsigned artifact). The simulator test passed. `flutter analyze`: "No issues found!". `flutter test`: 773 passed, 1 failed, on both systems: the milestone chips' labels were merged into the list, so the test could not find them and a screen reader heard them run together. Corrected in `50357e0`. Offline guard: 56 runtime packages, 0 problems |
| #29 | `50357e0` | **Passed, every job** | Swift core: "Executed 219 tests, with 0 failures" (Xcode 26.6, Swift 6.3.3). `flutter analyze`: "No issues found!". `flutter test`: **774 passed**, on Ubuntu and on Windows. Offline guard over the resolved dependency graph: 56 runtime packages, 0 problems. The unsigned iOS build and its bundle check passed. Integration test: "Simulator: iPhone 17 Pro, iOS-26-5", "1 test passed", at the first attempt. Formatting, the structure check, the bridge check (0 problems, 33 calls) and the vector check passed |

What these runs established:

- **Everything in Phase 2 compiles**, in Swift 6.3.3 and Dart, including the parts no test reaches: `AppEngine`'s settling, decision day, restore and history, the bridge, and the shield extension's new copy.
- **The three implementations of the rules agree** (Swift, Dart, Python) on 335 shared cases, 125 of them new in this phase, among them every vow operation and the bounds on vow days.
- **Policies without vows behave exactly as before.** Every weekly evaluation vector is replayed on calendar days and must give the same answer; the generator asserts the same for every simulation vector.
- **The screens behave as written against the simulated engine**: a vow is written as a draft, given a schedule and made; ending it early waits and can be cancelled; a draft is deleted with its schedules; a focus session starts at once; a vow's schedule edited from the Schedule tab stays in its vow; the change history records what happened; lines for the shield and the journal are kept per vow.

What they did not establish:

- **Anything about an iPhone.** Scenarios 29 to 35 in [docs/acceptance-tests.md](docs/acceptance-tests.md) were added for exactly the parts automated tests cannot reach, and all 35 scenarios read "Not executed".
- **`AppEngine` at run time.** It compiles; no test runs it.
- **The real bridge.** Still never used.

Blocker for device validation, unchanged: a signed build needs a paid Apple Developer Program membership, and the project has none.

### Phase 3: offline intelligence

Built on the branch in these commits: `3d7de41`, `9aae662` and `c98b130` (daily limits: the engine, the registration with DeviceActivity and the bridge, the app; formatted as `3e3581e`), `9bacda2` (the simulated engine's policy carries limits), `d539aa9` (VowSense patterns; formatted as `320a85b`), `f9e625d` and `a6c9c99` (reading calendars, and LifeSync), `e7f143c` (the simulated preview carries limits; formatted as `6ace487`), and `d680358` (two analyzer notes and the Privacy page; formatted as `643f512`). What was built:

- **Daily limits** (brief §15). A number of minutes a day for a blocked list, 5 to 720, in the policy document (schema 4). All limits share one DeviceActivity activity, `sv.b.daily` (00:00 to 23:59, repeating), with one threshold event per list, counting time already spent that day on iOS 17.4 and later. When iOS reports a threshold, the monitor extension records the list and the day and reconciles; the list is shielded until the midnight callback. A limit only adds shielding. A new or lower limit applies at once; raising or removing one, or taking apps off its list, waits for the policy's delay; a list with a limit cannot be deleted. The activity is registered again only when a limit or its list's selection changes, because registering restarts the count before iOS 17.4. The app never sees a usage figure: iOS provides none.
- **Patterns** (VowSense, brief §9). Plain counting in Dart over the last four weeks of what the phone recorded: Go Back taps on the shield, the native change history and protected days. Five patterns, each with its numbers, and two suggestions that change nothing until chosen: a longer wait for weakening changes (only ever longer, after a confirmation) and a vow. No model is involved and nothing leaves the device. The brief asks for deterministic Swift algorithms; the counting runs in Dart because the records it reads (taps, days) live in the Flutter database, and a suggestion that changes protection still goes through the native engine.
- **Calendar** (LifeSync, brief §10). A read-only `CalendarReader` (EventKit, full access, iOS 17) behind four bridge calls; the Info.plist carries the usage description. The planner in Dart turns occurrences in chosen calendars into protection for seven days: buffers, merging, overlap detection, exclusions, all-day, short and long events, at most eight windows a day. Protect makes a one-day Focus vow, optionally locked for an hour. A calendar change is shown and never applied by itself; updating a day to less time, or ending it, is judged by the engine. Event titles never enter the policy.
- **Mindful pauses** are deferred: letting one app through after a pause means lifting a shield from the shield extension, and the behaviour of `ShieldActionResponse.defer` has not been observed.

#### Where each part stands

| Part | Written | Compiled | Tested by | Device-verified |
| --- | :-: | :-: | --- | :-: |
| Limit rules: the model, validation, the operations and what counts as weakening, the activity they need, the preview's note (`ScrollVowCore`) | Yes | Yes | Swift tests and 357 shared vector cases (22 new for limits); the Dart mirror replays them | No (scenario 38) |
| Reached limits in the reconciler: recording, the shield until midnight, never lifting a schedule, judging at both clock readings | Yes | Yes | Swift tests (`BudgetTests`) | No (scenario 36) |
| Registering limits with DeviceActivity (`MonitoringScheduler`), the monitor extension's threshold callback, the selection fingerprint | Yes | Yes, in the unsigned iOS build | Nothing reaches them | No (scenarios 36, 37) |
| The bridge: 37 calls; limits in snapshots, requests, activation and the status; four calendar calls | Yes | Yes, on both sides | `bridge_consistency.py`, the enum parity and bridge surface tests | No |
| The calendar reader (`CalendarReader`) | Yes | Yes, in the unsigned iOS build | Nothing reaches it | No (scenario 39) |
| The LifeSync planner and the Calendar screen | Yes | Yes | Dart unit tests, and widget tests against the simulated engine's calendar | No (scenarios 40 to 42) |
| VowSense patterns and suggestions, on the Insights tab | Yes | Yes | Dart unit and widget tests | The taps it counts come from the shield action extension, unobserved on a device |
| The Daily limits screen, the Home notice, database schema 4 | Yes | Yes | Dart widget tests; tests that upgrade version 2 and 3 databases | No |

#### CI runs for Phase 3

On 1 December 2026 (UTC), on `feature/scrollvow-next-generation`. Run #30 recorded the Phase 2 documentation, #31 ran for the pull request and #32 on `main` after it was merged; all three passed every job.

| Run | Commit | Result | What was observed |
| --- | --- | --- | --- |
| #33 | `c98b130`, daily limits | Cancelled | Superseded by its formatting commit |
| #34 | `3e3581e`, daily limits formatted | Failed: Dart tests, and the simulator job could not build | **Swift core: "Executed 228 tests, with 0 failures"**, the nine limit tests among them. **The unsigned iOS build passed** with the registration, the threshold callback and the bridge. Formatting, the structure check and the bridge check passed. `flutter test`: 801 passed, 4 failed: the simulated engine left limits out of its policy snapshot. Corrected in `9bacda2`. The simulator job failed before any test: SQLite's build hook could not download `libsqlite3.arm64.ios_sim.dylib` from GitHub, a network failure on the runner; the lock file had not changed |
| #35 | `9bacda2` | Cancelled | Superseded by the formatting run |
| #36 | `320a85b`, VowSense formatted | Cancelled after the Dart jobs had failed | Swift core, the unsigned iOS build, formatting and the static checks passed. `flutter test`: 818 passed, 3 failed: the simulated preview also left limits out, and the new Insights test looked for a section header as written although headers are drawn in capitals. Corrected in `e7f143c` |
| #37 | `e7f143c` | Cancelled | Superseded by the formatting run |
| #38 | `6ace487`, LifeSync formatted | **Passed, every job** | Swift core: "Executed 228 tests, with 0 failures" (Xcode 26.6, Swift 6.3.3). `flutter test`: **836 passed**, on Ubuntu and on Windows. `flutter analyze` passed with two notes (an unneeded import, a null check that could be a null-aware entry), corrected in `d680358`. Offline guard: 56 runtime packages, 0 problems. The unsigned iOS build, with the calendar reader, passed its bundle check (a 10,100,707-byte unsigned artifact). Formatting, the structure check and the bridge check (0 problems, 37 calls) passed. Integration test: "Simulator: iPhone 17 Pro, iOS-26-5", "1 test passed" |
| #39 | `d680358` | Cancelled | Superseded by its formatting commit |
| #40 | `643f512`, `d680358` formatted | **Passed, every job** | Swift core: "Executed 228 tests, with 0 failures". `flutter analyze`: "No issues found!". `flutter test`: **836 passed**, on Ubuntu and on Windows. The unsigned iOS build and its bundle check passed (a 10,100,985-byte unsigned artifact). Integration test: "Simulator: iPhone 17 Pro, iOS-26-5", "1 test passed". Formatting, the structure check, the bridge check and the vector check passed |

What these runs established:

- **Everything in Phase 3 compiles**, in Swift 6.3.3 and Dart, including what no test reaches: the registration of limits, the monitor extension's threshold callback and the calendar reader.
- **The three implementations of the limit rules agree** (Swift, Dart, Python) on 357 shared cases.
- **A reached limit shields its list until midnight and no longer**, never lifts a schedule's shield, and goes away with the limit, in the reconciler's own tests with the recording fakes.
- **The screens behave as written against the simulated engine**: a limit is set at once and raising it waits; Home names a reached limit; patterns appear only with enough records and a suggested longer wait applies only after a confirmation; nothing is read from the calendar until access is allowed and a calendar chosen; protecting a day makes a one-day Focus vow; a deleted event leaves the protection in place, and ending it waits.

What they did not establish:

- **Anything about an iPhone.** Scenarios 36 to 42 in [docs/acceptance-tests.md](docs/acceptance-tests.md) were added for the parts automated tests cannot reach, and all 42 scenarios read "Not executed". In particular, whether iOS reports a reached limit promptly, and whether EventKit returns what the simulated calendar does, are unknown.
- **`AppEngine`, the monitor extension and the calendar reader at run time.** They compile; no test runs them.

Blocker for device validation, unchanged: a signed build needs a paid Apple Developer Program membership, and the project has none.

### Phase 4: behaviour

Built on the branch `claude/project-thread-uyudyf`, from `feature/scrollvow-next-generation` at `0d8e0e6`, in these commits: `b567df8` (VowReset), `c10c437` and `38ee973` (the VowKey ring, the lost-key reset and the gate, in the core), `53bd918` (the scanner, storage, bridge, change-flow gate and VowKeys screen), `594e0af` (documents) and `1f1f0e0` (VowPartner codes and the approval history). What was built:

- **VowReset.** Alternatives to scrolling in the user's own words, recorded only when the user taps "Did it". Counts for today, 7 and 28 days, days in a row and the one done most often. Flutter database schema 5. Nothing touches enforcement.
- **VowKey.** Up to three NFC tags or QR codes, kept as salted SHA-256 digests in the Keychain. Once one exists, a change that weakens active protection needs a key shown within two minutes, used once; the change still waits for its delay. Removing a key needs a key. Lost keys are forgotten after 72 hours on the wall clock and, until a restart, the monotonic clock. A native scanner (AVFoundation, Core NFC) behind six bridge calls (43 in all); no new runtime packages.
- **VowPartner.** The partner can approve with a six-digit code from their own authenticator app (RFC 6238 TOTP, SHA-1, 30 seconds), instead of typing a PIN on the owner's phone. The secret is made and shown natively, once, as a QR code and text, and is kept in the Keychain; it never crosses the bridge. Each 30-second step is accepted once. The PIN's rate limits, removal delay and 72-hour reset apply unchanged. An approval history keeps the last 100 checks (time, code or PIN, approved, wrong or locked out, kind of change) in the App Group. Two bridge calls (45 in all).
- **Why codes, not signed in-person QR approvals.** The roadmap planned signed QR approvals with nonces. The owner first asked to describe approvals, then asked for the rest of the app to be built without waiting. Partner codes were chosen because they work with no server and no network, the partner needs no ScrollVow and no iPhone (any authenticator app will do), approval can be given remotely by reading out six digits, and expiry and replay protection come from a published standard with published test vectors. Signed in-person approvals would have needed ScrollVow on the partner's phone.

#### Where each part stands

| Part | Written | Compiled | Tested by | Device-verified |
| --- | :-: | :-: | --- | :-: |
| VowReset: rules, storage, screen, schema 5 | Yes | Yes | Dart unit and widget tests; a test that upgrades a version 4 database | Not applicable: nothing native |
| The VowKey ring, the lost-key reset and the gate (`ScrollVowCore`) | Yes | Yes | Swift tests (`VowKeyTests`, 18) | No (scenarios 43, 46) |
| The scanner, the Keychain store, the gate in `AppEngine` | Yes | Yes, in the unsigned iOS build | Nothing reaches them | No (scenarios 43 to 45) |
| The bridge: six VowKey calls; the preview and both outcomes | Yes | Yes, on both sides | `bridge_consistency.py`, enum parity | No |
| The change flow and the VowKeys screen | Yes | Yes | Dart widget tests against the simulated engine | No |
| Partner codes (TOTP), replay, the vault's switch, the approval log (`ScrollVowCore`) | Yes | Yes | Swift tests (`PartnerCodeTests`, including the RFC 6238 vectors) | No (scenarios 47, 48) |
| The setup sheet and the approval file in the app | Yes | Yes, in the unsigned iOS build | Nothing reaches them | No (scenarios 47, 49) |
| Partner codes in the change flow, Settings and the approval history | Yes | Yes | Dart widget tests against the simulated engine | No |

#### CI runs for Phase 4

On 11 and 12 December 2026 (UTC), on `claude/project-thread-uyudyf`, started by hand (`workflow_dispatch`), since CI does not run on that branch by itself.

| Run | Commit | Result | What was observed |
| --- | --- | --- | --- |
| #43 | `b567df8`, VowReset | **Passed, every job** | Swift core 228/228. `flutter test`: **851 passed**, on Ubuntu and on Windows. The unsigned iOS build and the simulator test passed |
| #44 | `c10c437`, the VowKey ring | Swift core and the iOS build passed | Swift core: "Executed 237 tests, with 0 failures". The unsigned iOS build passed |
| #45 | `38ee973`, the lost-key reset and the gate | Cancelled in the simulator job by #46 | Swift core: "Executed 246 tests, with 0 failures". The unsigned iOS build, the Dart jobs and the static checks passed |
| #46 | `53bd918`, the scanner and the gate | **Passed, every job** | Swift core 246/246. `flutter test`: **863 passed**, on Ubuntu and on Windows. **The unsigned iOS build passed with the scanner**, with no compiler warnings. Integration test: "Simulator: iPhone 17 Pro, iOS-26-5", "1 test passed", at the first attempt. Formatting, the structure check and the bridge check (0 problems, 43 calls) passed |

| #47 | `1f1f0e0`, VowPartner | **Passed, every job** | Swift core: "Executed 260 tests, with 0 failures". `flutter test`: **869 passed** on Ubuntu and on Windows. The unsigned iOS build passed with the partner setup sheet. Formatting, the structure check and the bridge check (0 problems, 45 calls) passed |

What these runs did not establish: anything about an iPhone. Scenarios 43 to 49 were added; all 49 scenarios read "Not executed". The scanners, the Keychain store and the gate in `AppEngine` compile; no test runs them.

Blocker for device validation, unchanged: a signed build needs a paid Apple Developer Program membership, and the project has none.

### Phase 5: experience

Commits `0389a6b` (Shortcuts and Siri) and `aa3107a` (Today strip, the reason at onboarding, the accessibility review), on `claude/project-thread-uyudyf`.

| Part | Written | Compiled | Tested by | Device-verified |
| --- | :-: | :-: | --- | :-: |
| Today strip (`TodayPlan`, `TodayCard`) | Yes | Yes | Dart unit tests (6) and the accessibility review | No |
| Shortcuts and Siri (`ScrollVowShortcuts.swift`) | Yes | Yes, in the unsigned iOS build (CI run #49) | Nothing reaches them | No (scenarios 50 to 52) |
| The reason at onboarding | Yes | Yes | A Dart widget test of the whole flow | No |
| Accessibility review of newer screens | Yes | Yes | 28 Dart widget tests: tap targets, labels, text scale 1.3 and 2.0 on nine screens | No |

### Phase 6: release preparation

Commits `ba93c49` (dependency audit) and `6e2441e` (encrypted backup and restore), and the documents that follow them.

CI run #50 on `3eb0e51` (pull request #3): **every job passed**. Swift core: "Executed 269 tests, with 0 failures". `flutter test`: 910 passed on Ubuntu and on Windows. Dependency audit: "0 problem(s); 98 packages checked". The unsigned iOS build (with the App Intents, the backup sheets and the partner setup) and the simulator test passed.

| Part | Written | Compiled | Tested by | Device-verified |
| --- | :-: | :-: | --- | :-: |
| `BackupSeal` (`ScrollVowCore`) | Yes | Yes | Swift tests (`BackupSealTests`, 9): round trip, wrong passphrase, changed file, other files, bounded rounds and size, short passphrases | No |
| The share sheet and Files picker (`BackupFiles`), three bridge calls | Yes | Yes, in the unsigned iOS build | `bridge_consistency.py`; nothing reaches the sheets | No (scenarios 53, 54) |
| The backup document, Back up and Restore screens | Yes | Yes | Dart unit and widget tests (6), restore through activation included | No |
| Dependency audit | Yes | — | Runs in CI; a self-check of its rules was run by hand | — |
| Security and performance review, App Store preparation, Safari decision | Documents | — | — | — |

Blocker for device validation, unchanged: a signed build needs a paid Apple Developer Program membership, and the project has none.

## The five levels

| Level | Meaning |
| --- | --- |
| **Written** | Source code exists in the repository. |
| **Checked** | Verified by the Python tooling in `tool/` (structure, shared vectors, project file, offline guard) or by reading official documentation. No compiler involved. |
| **Compiled** | Built by the real toolchain: `flutter analyze`, `swift build`, `flutter build ios`. |
| **Tested** | Automated tests executed and passed. |
| **Device-verified** | Observed on a physical iPhone with a signed build carrying the Family Controls entitlement. |

Current state of the repository as a whole: **Written, Checked, Compiled (the unsigned iOS app builds in CI) and Tested as far as the automated suites reach: all of them have passed in CI, though the simulator test has also hung there once. They do not reach the native code in `ios/Runner`, the enforcement layer or the extensions. Not signed. Not Device-verified.**

## What stood in the way

| Blocker | Effect | What removes it |
| --- | --- | --- |
| No Flutter or Dart SDK on the development machine, and at the start about 2.4 GB of free disk space, too little to install one | No code generation (Pigeon, Drift), no `dart format`, no `flutter analyze`, no `flutter test` locally | **Worked around on 29 November 2026**: CI generates the code, analyses it and runs the tests on every push, and a manual workflow applies `dart format`. A local SDK (Flutter 3.50 or later, then `tool\bootstrap.ps1` and `tool\check.ps1`) would shorten each attempt from minutes to seconds; disk space has since been freed (about 17 GB) |
| No macOS, Xcode or Swift toolchain on the development machine | Nothing native can be compiled locally | **Removed on 29 November 2026**: the repository is on GitHub and `.github/workflows/ci.yml` runs on a `macos-26` runner |
| Signing not yet configured (16 Dec 2026: the owner has a membership; the `ios-signing` environment is not set up yet) | No App IDs registered, no Family Controls capability, nothing installed on a phone | Configure the environment, run the signing workflow, request Family Controls (Distribution). See `OVERNIGHT_RELEASE_REPORT.md` |
| No Family Controls distribution approval | No TestFlight or App Store build | The account holder requests it for the app and each of the four extensions; see `docs/family-controls-entitlement.md` |
| No physical iPhone | No acceptance test could be run. The iOS Simulator cannot enforce shields | Run `docs/acceptance-tests.md` on a device |

The specification asked for compilation to be validated at the end of Phase 1 before the rest was built, and for tests to be run after each phase. Neither was possible, so the later phases were written on top of unverified foundations. CI has since retired that risk as far as compiling and automated tests go. What remains is the part no CI can reach: whether iOS does what the code assumes.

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

All of these were fixed in the commit after this run (the class is now `AppDatabaseOpener`; the Flutter imports are narrowed; the switch has a plain `default`), and the iOS jobs now capture the verbose log and print the real errors. The second run confirmed the fixes.

## Second CI run

CI run #4, 29 November 2026, on commit `84dad62` (the fixes above, then `dart format` applied by the manual formatting workflow). Runs #2 and #3 were superseded before they finished.

| Job | Result | What was observed |
| --- | --- | --- |
| Structure, bridge, vectors, project file, offline guard | Passed | |
| Swift core (`swift test`) | Passed | 133 tests, 0 failures |
| Dart formatting | **Passed** | |
| Dart analysis and tests (Ubuntu, Windows) | Failed | `flutter analyze`: no errors or warnings, 5 style hints. `flutter test`: **343 passed, 2 failed**, the same two on both systems. Every test file now compiles and runs |
| iOS app (unsigned build) | **Passed** | `flutter build ios --release --no-codesign` exited 0. The bundle check found all four extensions embedded with the right identifiers and extension points, minimum iOS 17.0, and FoundationModels weak-linked. A 9.4 MB unsigned artifact was produced |
| Flutter UI on an iOS simulator | Failed | The app built for the simulator, installed and launched on iPhone 17 Pro (iOS 26.5), and the test connected to it. The test then failed part-way through onboarding |

What this run established:

- **The whole iOS app compiles and links**, including the code no compiler had seen before this run: the Swift side of the Pigeon bridge, `AppEngine`, the Screen Time services and the Foundation Models integration with its `@Generable` types. The project file written by `tool/xcodeproj/generate.py` works in Xcode 26.6, with both ways of embedding extensions.
- **Apple Intelligence is weak-linked automatically**, so the binary does not require the framework to exist. That it therefore launches on iOS 17 and 18 is still an inference: only an iOS 26.5 simulator has run it.
- **The two failing Dart tests were wrong, not the app.** They looked for the "Screen Time access" row, which is built but sits just below the visible part of the Home list at the test's screen size; finders skip such rows. The tests now scroll to it.
- **The integration test found a real flaw.** After apps were chosen during onboarding, a "Blocked list updated." snack bar covered the Continue button until it timed out, so the next tap landed on the snack bar. Onboarding no longer shows that snack bar (the step already displays the selection), a widget test covers it, and the integration test now waits for snack bars properly.

The third run confirmed both fixes.

## Third CI run

CI run #5, 29 November 2026, on commit `bc85588` (the two corrections above). **Every job passed, for the first time.**

| Job | Result | What was observed |
| --- | --- | --- |
| Structure, bridge, vectors, project file, offline guard | Passed | |
| Swift core (`swift test`) | Passed | "Executed 133 tests, with 0 failures" |
| Dart formatting | Passed | |
| Dart analysis and tests (Ubuntu, Windows) | **Passed** | `flutter analyze`: "No issues found!" `flutter test`: **346 passed, 0 failed** on each system (the 345 from the second run and one new onboarding test). On Ubuntu the offline guard passed over the dependency graph the real resolver produced, as it has in every run since the first: 56 runtime packages, 0 problems |
| iOS app (unsigned build) | Passed | The bundle check passed again, with the same findings as in the second run. 9.4 MB unsigned artifact |
| Flutter UI on an iOS simulator | **Passed** | `flutter test integration_test` exited 0 on an iPhone 17 Pro simulator. The job log did not show the test runner's own summary, because the workflow searched for the wrong wording; see run #6 below |

CI run #6, the same day, was on commit `73e778e`, which changed only the workflow so that the simulator job names the simulator it used and prints the test runner's summary. Every job passed again, and that job's log now reads "Simulator: iPhone 17 Pro, iOS-26-5" and "1 test passed."

What these runs established:

- **Both corrections hold.** The two dashboard tests pass now that they scroll to the row, and on the simulator onboarding gets past the step where apps are chosen.
- **The Flutter layer runs end to end on an iOS runtime.** The integration test starts at the first onboarding screen, reaches an activated dashboard and opens every tab, with a real SQLite database held in memory. That also shows that the SQLite library supplied by `package:sqlite3`'s build hook loads on an iOS simulator. The test replaces the native bridge with the simulated engine, and a simulator cannot shield anything, so it says nothing about the Swift side or about blocking.
- **The analyzer reports nothing at all.** The five style hints from the second run are gone.
- **The resolved dependency graph is the size that was estimated by hand**: 56 runtime packages, none from a forbidden family. The guard over that graph has passed in every run since the first; its numbers had not been recorded here before.

What they did not establish is unchanged. No job signs the app, runs the native code against Screen Time, or blocks anything.

## Fourth CI run

CI run #7, 29 November 2026, on commit `ef13dbe`, which changed only documentation. **It did not finish cleanly.**

| Job | Result | What was observed |
| --- | --- | --- |
| The six other jobs | Passed | |
| Flutter UI on an iOS simulator | **Cancelled** | The simulator booted. The test step then ran for six hours, GitHub's limit for a job, and was cancelled. In the two runs before, the same step took about 8 minutes |

What is and is not known:

- **It is a hang, not a failed test, and it is intermittent.** The code under test was identical to run #6, where the step passed.
- **The cause is unknown.** The step wrote its output to a file on the runner, and a cancelled job publishes nothing, so there is no record of whether it stopped while building, while waiting for the app to start, or inside the test. An integration test has no time limit of its own, and the job had none either.
- **What was changed in response.** Every job now has a time limit. The test runs through `tool/ci/run_integration_test.sh`, which gives each attempt 20 minutes and stops one that overruns, together with everything it started. It then keeps that attempt's log, a screenshot of the simulator and the app's device log as an artifact, restarts the simulator and tries once more. Only a hang is tried again, and it leaves a warning on the run; a test that fails still fails the job at once.

CI run #8, the same day, was on commit `75e4104`, which made those changes. Every job passed.

- **The deadline helper works on the runners.** Its own checks passed on Ubuntu and on the macOS runner: it returns a command's exit status, stops a command that overruns, stops the process that command had started, and stops a command that ignores the request.
- **The hang did not recur.** The integration test passed at the first attempt, in five and a half minutes: "Simulator: iPhone 17 Pro, iOS-26-5", "1 test passed."
- **The second attempt has therefore never been needed on a runner.** That path, and the collection of evidence, have only been exercised on the development machine with stand-ins for `flutter` and `xcrun`.

So the cause of the hang is still unknown. If the job hangs again, the run should say where.

## What "Checked" covered

These ran on the development machine and passed at the time of writing:

| Check | Command | What it establishes |
| --- | --- | --- |
| Source structure | `python tool/check/lint_structure.py` | Balanced brackets and strings, plausible imports in every Dart and Swift file. It is not a parser and proves nothing about types |
| Shared vectors | `python tool/vectors/generate_vectors.py` | A third, independent Python implementation of coverage, evaluation, strict-mode, validation and activity-planning rules produces the 104 cases in `test_vectors/` that both the Swift and Dart tests replay |
| Xcode project | `python tool/xcodeproj/generate.py --check` | The committed `project.pbxproj` is exactly what the generator produces, parses back, and is internally consistent (every reference resolves, every target has its files, embed phases precede the thin-binary phase). `xcodebuild` has built it in CI since the second run; nobody has opened it in the Xcode application |
| Offline guard | `python tool/check/offline_guard.py` | No networking API or URL in shipped source, no forbidden dependency family among the direct dependencies, no network-related Info.plist key |
| Bridge consistency | `python tool/check/bridge_consistency.py` | Against the Pigeon contract: all 30 host methods are implemented in the Swift bridge and called from the Dart gateway; all 32 Swift and 7 Dart DTO constructions use known fields, in declaration order, with every required field; all 11 domain enums match their DTO enums by name and order. A text-level check that knows nothing about types |
| Dependency closure | pub.dev metadata, by hand | An approximation of the runtime dependency closure (56 packages) contains nothing from the forbidden families. CI repeats the check on the graph the real resolver produces, and it has passed in every run since the first; the third run's log shows 56 runtime packages there too, 0 problems |
| PBKDF2 known answers | Python `hashlib` | The expected hashes in `PinVaultTests.swift` are correct for their inputs |

API usage was checked against current documentation rather than memory: Flutter 3.50, Riverpod 3.5, go_router 18, Drift 2.35, Pigeon 30, fl_chart 1.3, and Apple's FamilyControls, ManagedSettings, DeviceActivity, ManagedSettingsUI and FoundationModels references. That lowers the risk of compile errors; it does not replace compiling.

## Status by phase

| Phase | Scope | Written | Compiled | Tested | Device-verified |
| --- | --- | :-: | :-: | --- | :-: |
| 1. Technical feasibility | Flutter project, Pigeon bridge, five native targets, authorization, picker, ManagedSettings shield | Yes | Yes | Bridge contract only. Authorization, the picker and the shield applier have no automated tests | No |
| 2. Onboarding | Eight screens, privacy disclosure, authorization, hours, selection, review, activation | Yes | Yes | Widget tests pass. The simulator integration test (simulated engine) has passed three times and hung once | No |
| 3. Scheduling | DeviceActivity registration, App Group storage, per-kind shield stores, reconciliation | Yes | Yes | Rules, persistence and reconciliation pass (Swift). Registration with iOS is untested | No |
| 4. Strict mode | Delayed reductions, monotonic cooldown, clock conservatism, partner PIN, custom shield | Yes | Yes | Rules, clock, PIN and shield wording pass (Swift), mirrored rules pass (Dart). The Keychain store is untested | No |
| 5. Website protection | Web-domain tokens from the picker, shielded with the same stores | Yes | Yes | Nothing specific: tokens are opaque, so only a device can test it | No |
| 6. Apple Intelligence | Five on-device features, validation, fallbacks | Yes | Yes | Output validation (Swift) and availability handling (Dart) pass. The model itself has never been called | No |
| 7. Dashboard and analytics | Six dashboard states, weekly timeline, statistics, charts, report extension | Yes | Yes | Statistics, state and dashboard widget tests pass. The report extension is untested | No |
| 8. Quality and security | Accessibility, logging, offline guard, 133 Swift tests and 346 Dart tests | Yes | Yes | Accessibility tests and all guards pass, including the offline guard over the resolved dependency graph | No |
| 9. Distribution readiness | CI workflows, signing workflow template, documentation | Yes | Yes | Every CI job has passed (runs #5, #6 and #8); the simulator job hung once in between. The signing workflow has never run | No |

"Compiled" means the unsigned iOS build and `flutter analyze` succeed in CI (since the second run). "Tested" names what the automated suites cover, all of which have passed in CI (first in the third run); anything not named there is untested. Nothing is device-verified.

## Definition of done

| Criterion from the specification | State |
| --- | --- |
| A user can complete onboarding | In CI, yes: the onboarding widget tests pass, and the integration test completes onboarding on an iOS simulator, both against the simulated engine. Not tried on a device, where the authorization and app-selection steps are real |
| A user can authorize Screen Time access | Compiles; needs a signed build on a device |
| A user can select distracting applications | Compiles; needs a signed build on a device |
| A user can configure office and sleeping hours | Covered by widget tests that pass in CI |
| Selected applications are shielded during protected periods | Compiles; **unproven** until acceptance tests 1 and 2 pass |
| Restrictions continue without the main app running | Designed for (iOS holds the shields; the monitor extension handles boundaries); **unproven** until acceptance tests 3 and 5 pass |
| No instant override through normal controls | The bridge exposes no clear-shields call; `bridge_surface_test.dart` and the strict-mode tests pass in CI. Not checked by hand on a device |
| Overlapping schedules are handled correctly | Shared vectors and reconciler tests pass in CI, in Swift and in Dart. Not observed on a device |
| Core features operate offline | Enforced statically by the offline guard, which passes in CI. Runtime behaviour unproven |
| Apple Intelligence works locally on supported devices | Compiles and is weak-linked; **unproven**. The model has never been called. Needs iOS 26 on supported hardware |
| Unsupported AI devices retain full core functionality | Every AI feature has a deterministic fallback, and the availability tests pass in CI. Not launched on iOS 17 or 18 yet |
| Authorization failures are visible | Covered by widget tests that pass in CI. The mapping from iOS's real errors to those states is untested |
| Local data is protected | File protection, backup exclusion, Keychain for the PIN record. Compiles; not inspected on a device |
| Automated tests pass | **Yes, in CI runs #5, #6 and #8**: 133 Swift tests, 346 Dart tests on Ubuntu and on Windows, and the simulator integration test. In run #7 the simulator test hung instead of finishing, for a reason not yet known. The tests do not cover `ios/Runner`, the enforcement layer or the extensions |
| Physical-device acceptance tests are documented | Done: `docs/acceptance-tests.md`, all twenty marked "not executed" |
| Platform limitations are disclosed | Done: in the app, `docs/known-limitations.md`, `docs/threat-model.md` |
| The repository is ready for open-source contribution | Published on GitHub with documentation, licence, contribution rules and CI on every push. It has never run on a device |

## Risks retired by CI, and risks that remain

**Retired by the second CI run**

- The code generators run, and the two hand-written adapters match what they emit: `pigeon_protection_gateway.dart` against the generated Pigeon classes, `app_database.dart` against the generated Drift code.
- The Swift side of the bridge matches the protocol Pigeon generates, including the `Int64` and optional conversions.
- The Foundation Models integration compiles, `@Generable` and `@Guide` macros included, and the framework is weak-linked without any extra linker flag.
- `project.pbxproj`, written by a Python script on Windows, builds in Xcode 26.6 with both ways of embedding extensions (`PlugIns/` and ExtensionKit's `Extensions/`).
- `dart format` has been applied and `pubspec.lock` is committed.
- The offline guard holds for the dependency graph the real resolver produces, not only for the estimate made by hand. That step has passed in every run since the first.
- Riverpod 3, go_router 18, Drift 2.35 and the split-out Material package are used correctly enough for the analyzer to report no errors or warnings.

**Retired by the third CI run**

- Every automated test passes: the two dashboard tests that had looked for an off-screen row, and the integration test that had been stopped by a snack bar.
- The Flutter layer gets from first launch through onboarding to every tab on an iOS runtime, and SQLite loads there.

**Still open in automated testing**

- The simulator job hung once in four runs of code that passes, and nobody knows why: no log survived. It now has a deadline, keeps its evidence and tries a hang once more. The deadline is checked on the runner in every run; the second attempt has not been needed there yet, so that path is untested outside the development machine.
- Nothing in `ios/Runner`, `ios/Shared/Enforcement` or the extensions is exercised by a test. It compiles; that is all.
- The real bridge has never carried a call. The integration test swaps it for the simulated engine, so the generated Pigeon code compiles on both sides, but the two sides have never exchanged a message.
- The app has only been launched on an iOS 26.5 simulator, under the integration test's simulated engine. Launching on iOS 17 or 18 is untested.
- The signing workflow has never run.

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

Every automated check has passed in CI. One thing is left that needs no Apple developer account, and everything after it needs one.

1. Find out why the simulator job hung in run #7. It cannot be made to happen on request; the next time it does, the run will carry a warning and an artifact with the log and a screenshot. (It did, in run #18 on the feature branch: the test runner was waiting for the launched app's VM Service port. See "CI runs for Phase 1". Why the port is sometimes never reported is still open.)
2. Get access to a paid Apple Developer Program membership, your own or a team's that you are added to, and produce a development-signed build for one registered iPhone (`docs/ios-signing.md`). A free Apple ID cannot do this: Apple offers the Family Controls capability to programme members only.
3. Run acceptance tests 1 to 3 first: they show whether real blocking works at all. Record results in `docs/acceptance-tests.md`.
4. Run the remaining acceptance tests, fix what they reveal, and correct `docs/known-limitations.md` wherever observed behaviour differs from what is written there.
5. Request the Family Controls distribution entitlement for all five bundle identifiers.
6. Work through `docs/release-checklist.md`.

Useful at any point, and independent of the above: install the Flutter SDK locally (`tool\bootstrap.ps1`, `tool\check.ps1`), so that the Dart half can be checked in seconds instead of one CI run per attempt.

## Log

| Date | Entry |
| --- | --- |
| 28 November 2026 | Initial implementation written across all nine phases. Python checks pass. Nothing compiled, tested or run on a device. No commit, push or release was made |
| 28 November 2026 | Documentation set completed (contribution guide, security policy, recovery guide, release checklist). Added Dart tests for every Apple Intelligence availability state. Writing them exposed two defects, both fixed in code and neither yet run: the Apple Intelligence opt-in existed only in Settings, so "describe your routine" could never be offered during first-run onboarding (the switch is now also on the privacy step); and a failed call to the model discarded the assistant's plain-code answer (it now keeps it). Still nothing compiled or tested |
| 29 November 2026 | Published to GitHub as a public repository; first CI run (#1) on the first commit. Swift core: 133 tests pass. Dart: code generation works, 197 tests pass, 15 analyzer errors from three name clashes, nine test files not yet compiling. iOS app not yet built. Fixes written for everything the run reported; not yet confirmed by a second run |
| 29 November 2026 | Second CI run (#4) on `84dad62`, after the fixes and a first `dart format`. **The unsigned iOS app builds**, with all four extensions embedded and FoundationModels weak-linked. Swift core 133/133. Dart: analyzer clean, formatted, 343 of 345 tests pass. The app launched on an iOS 26.5 simulator; the integration test failed there and exposed a snack bar covering the Continue button in onboarding. That flaw and the two failing dashboard tests are corrected, not yet re-run |
| 29 November 2026 | Third CI run (#5) on `bc85588`: **every job passes for the first time.** Swift core 133/133. Dart: the analyzer reports no issues and all 346 tests pass, on Ubuntu and on Windows. The unsigned iOS app builds and passes the bundle check. The integration test passes on an iPhone 17 Pro simulator against the simulated engine. The offline guard passes over the resolved dependency graph (56 runtime packages). Run #6 (`73e778e`) changed only the workflow, so that the simulator job reports the simulator (iOS 26.5) and the test summary (1 test passed); every job passed again. Nothing has been signed or run on a device |
| 29 November 2026 | Fourth CI run (#7) on `ef13dbe`, a documentation-only commit: six jobs passed, and the simulator job **hung in its test step for six hours until GitHub cancelled it.** Same code as run #6, so the hang is intermittent; no log survived, so its cause is unknown. In response every job got a time limit, and the integration test now runs with a 20-minute deadline per attempt, keeps the log and a screenshot of an attempt that hangs, and tries a hang (never a failure) once more. Not yet confirmed by a run |
| 29 November 2026 | CI run #8 on `75e4104`, with those changes: every job passes. The deadline helper passes its own checks on Ubuntu and on the macOS runner. The integration test passed at the first attempt (iPhone 17 Pro, iOS 26.5, 1 test), so the hang did not recur, its cause is still unknown, and the second-attempt path has not yet run on a runner |
| 30 November 2026 | Branch `feature/scrollvow-next-generation`. Phase 0 (roadmap, audit, competitor analysis, feature matrix): CI run #10 on `b8eaf34`, every job passes |
| 30 November 2026 | Phase 1, native side (`d102698`): blocked lists, the integrity monitor and the policy simulator in the Swift core, with the app target and bridge rewritten around them. CI run #11: Swift core 187/187; the jobs that need the Dart side fail, as expected |
| 30 November 2026 | Phase 1, Flutter side (`6732533`, formatted as `46a64e2`). CI run #13: the unsigned iOS app builds with the new engine; Swift core 187/187; Dart 593 of 595, the two failures being faults in new accessibility tests. Corrected in `27bbe1d`; CI run #14: **every job passes**, Dart 595/595 on Ubuntu and on Windows. Nothing was signed or run on a device, and device scenarios 21 to 28 were added, all not executed |
| 30 November 2026 | Phase 1 documentation and in-app help (`858c541` to `68cfb28`). CI run #17: analyzer clean, Dart 595/595 on both systems, Swift core 187/187, the unsigned iOS build passes. The simulator job was not given a macOS runner by GitHub on two attempts and did not run; it last passed in run #14 |
| 30 November 2026 | CI run #18 on `e53fc78`: **every job passes.** The simulator job's first attempt hung and was stopped at its 20-minute deadline; the kept log shows the test runner waiting for the launched app's VM Service port, with no test started. The second attempt, on a restarted simulator, passed. First use of the retry path on a runner, and the first evidence of where the hang is |
| 30 November 2026 | Phase 2, commitment platform (`c5cc8c8` to `50357e0`): vows with modes, their own delays and calendar days; vow decisions on the conservative clock and bounded vow days (from the automated security review of `c5cc8c8`); the Dart mirror and database schema 3; the Vows tab and focus sessions; the change history; FutureMe, milestones and the journal. CI run #28: Swift core 219/219, the unsigned iOS build and the simulator test pass, Dart 773 of 774 with a test fault corrected in `50357e0`. CI run #29 on `50357e0`: **every job passes**, Swift core 219/219, Dart 774/774 on Ubuntu and on Windows, the analyzer reports no issues, and the simulator test passed at the first attempt. Nothing was signed or run on a device. Device scenarios 29 to 35 added, all not executed |
| 1 December 2026 | Phase 2 merged into `main` (pull request #1; CI run #32 on `main` passes every job). Phase 3, offline intelligence (`3d7de41` to `d680358`): daily limits through DeviceActivity threshold events, VowSense patterns over recorded history, calendar protection (LifeSync) through EventKit. CI run #38: Swift core 228/228, Dart 836/836 on Ubuntu and on Windows, the unsigned iOS build passes. CI run #40 on `643f512`: **every job passes**, the analyzer reports no issues, and the simulator test passed. Nothing was signed or run on a device. Device scenarios 36 to 42 added, all not executed |
| 12 December 2026 | Phase 4, behaviour, begun on `claude/project-thread-uyudyf`: VowReset (alternatives to scrolling, recorded only when the user says so) and VowKey (NFC tags and QR codes as friction before weakening protection, with a native scanner). CI run #43: every job passes, Dart 851/851. CI run #46: **every job passes**, Swift core 246/246, Dart 863/863 on Ubuntu and on Windows, the unsigned iOS build and the simulator test pass. VowPartner on hold at the owner's request. Device scenarios 43 to 46 added, all not executed |
| 13 December 2026 | VowPartner built without waiting, at the owner's request: partner codes from any authenticator app and an approval history (`1f1f0e0`). CI run #47: **every job passes**, Swift core 260/260, Dart 869/869 on Ubuntu and Windows, the unsigned iOS build and the simulator test pass. Scenarios 47 to 49 added, not executed. Phase 4 complete |
| 13 December 2026 | Phase 5 (experience) and Phase 6 (release preparation) written on the same branch: Today strip, Shortcuts and Siri, a reason at onboarding, an accessibility review; encrypted backup and restore, a dependency audit in CI, a security review, App Store preparation, the Safari decision. CI run #49 on `aa3107a`: **every job passes**. CI run #50 on `3eb0e51`: **every job passes**, Swift core 269/269, Dart 910/910 on Ubuntu and Windows, the new dependency audit (0 problems in 98 packages), the unsigned iOS build and the simulator test. Scenarios 50 to 54 added, not executed. Phases 4 to 6 complete in code; nothing has run on an iPhone |
