# Feature matrix

What the next-generation plan asks for, what the repository already has, what stands between the two, and whether Apple's public APIs allow it.

This page is the feature-gap analysis from Phase 0 of [ROADMAP.md](../ROADMAP.md). It is updated at the end of every phase; last at the end of Phase 3, on 1 December 2026. [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md) remains the record of what was actually run.

## How to read the status column

| Status | Meaning |
| --- | --- |
| **Proposed** | Described in the roadmap. No code |
| **Implemented** | Source code exists in the repository |
| **Compiled** | Built by the real toolchain in CI (`flutter analyze`, `swift build`, the unsigned iOS build) |
| **Tested** | Automated tests for it ran and passed in CI. The cell says which |
| **Device-verified** | Observed on a physical iPhone with a signed build. **Nothing has this status**: no signed build exists |

A feature is listed at the highest level that all of its parts have reached. "Tested" never means "works on an iPhone".

## Features

| # | Feature | Already in the repository | Gap | Phase | Status |
| --- | --- | --- | --- | --- | --- |
| 5 | **Vow Engine**: commitments with a duration, a motivation and a state machine | Vows with a name, a private reason, a first and last day (1 to 365 days, or open-ended), a mode, a delay and schedules of their own (each on any blocked list); seven states; weakening waits for the vow's delay, strengthening applies at once; removal judged per owner; settling two days after the end; vow days read with the conservative clock; restore carries vows; a Vows tab | Device behaviour of vow days, early ends and settling is unobserved (scenarios 29 to 31, 34). An accountability partner per vow is Phase 4 | 2 | **Tested**: the rules by Swift tests and the shared vectors (20 vow cases, vow cases in the other files), replayed by the Dart mirror; the screens by Dart widget tests against the simulated engine. Compiled into the unsigned iOS build |
| 6 | **Mindful mode**: pauses, reflection, budgets | A vow mode that makes no change wait and puts a reflection question on the shield. Daily limits work in every mode (row 15) | Opening after a pause: deferred, because letting one app through would mean lifting a shield from the shield extension. See "pause before opening" under Apple APIs | 2, 3 | Phase 2 part **Tested**: the shield copy by Swift tests. Pauses: deferred |
| 6 | **Focus mode**: schedules, instant sessions, per-schedule selections | Recurring schedules of five kinds; website blocking through the same picker; Focus vows with an optional delay; **Focus now** sessions of 25 minutes to 3 hours from the current minute | Whether a session's shield appears at once and lifts at its end is unobserved (scenario 32) | 1, 2 | **Tested**: sessions by Dart widget tests against the simulated engine; their rules are the vow rules. Per-schedule selections: see 6a |
| 6a | Per-schedule selections (named blocked lists) | The main list and up to eight named ones; a shield store per list; a list chooser in the schedule editor; a Blocked lists screen | Device behaviour of several stores is unobserved (scenarios 21 to 23) | 1 | **Tested**: the rules by Swift tests and shared vectors, the screens by Dart widget tests against the simulated engine. Compiled into the unsigned iOS build. The store-per-list code that talks to ManagedSettings is compiled only |
| 6 | **Vow mode**: no immediate override, mandatory cooldown, change history | A vow mode with a mandatory delay of one hour to seven days that holds whatever strict mode says; the change history | Trusted-person approval per vow: Phase 4 | 2 | **Tested**: Swift tests and shared vectors; the history by Swift and Dart tests. Device: unobserved (scenarios 30, 35) |
| 7 | **VowGuard**: protection integrity monitoring | One report with eight states, three separate levels of knowledge and 26 findings, with a remedy wherever the app can offer one; a Protection health screen; evidence recorded by the shield extension; a count of missed boundaries. See [protection-integrity.md](protection-integrity.md) | Whether the evidence is recorded on a device is unobserved (scenarios 24, 25, 27) | 1 | **Tested**: the judgement by Swift tests and 40 shared vectors, the screens by Dart widget tests. Compiled. Gathering the facts from real stores, and the extension's write, are compiled only |
| 8 | **Policy simulator** | The next seven days by the rules that enforce: segments per schedule and list, pending changes, clock changes, overlaps, short gaps, redundant schedules, empty lists, monitoring capacity; a preview of an unsaved edit | Agreement with what a phone does is unobserved (scenario 26). The simulated engine used off iOS has no clock changes | 1 | **Tested**: Swift tests and 21 shared vectors; Dart widget tests. Compiled |
| 9 | **VowSense**: offline intelligence | Routine suggestion with a deterministic validator; weekly summary; assistant; plain-code fallbacks for all of them. **Patterns**: counting over four weeks of recorded Go Back taps, the change history and protected days, five kinds, each with its numbers; two suggestions (a longer wait, a vow) that change nothing until chosen | Reflection prompts drawn from patterns; on-device wording of them. Conflicts and diagnostics are explained only by the preview's notes and Protection health's remedies | 3 | **Tested**: patterns and suggestions by Dart unit tests and widget tests against the simulated engine. Compiled |
| 10 | **LifeSync**: calendar-aware protection | Chosen calendars read through EventKit (full access) while the Calendar screen is open; protection planned around events for seven days, with buffers, merging, overlap detection, exclusions and rules for all-day, short and long events; a day protected as a one-day Focus vow, optionally locked; calendar changes shown and never applied by themselves | Following a calendar in the background, which iOS does not allow dependably. Device behaviour is unobserved (scenarios 39 to 42) | 3 | **Tested**: the planner by Dart unit tests, the screen by widget tests against the simulated engine's calendar. Compiled. The EventKit reader is compiled only |
| 11 | **VowReset**: alternatives to scrolling | Nothing | Everything | 4 | Proposed |
| 12 | **FutureMe**: personal motivation | Approved shield messages for any time, and up to three per vow shown only while that vow is blocking; "Day N of your M-day vow" on the shield, never the vow's name; milestones; a private journal per vow | Whether the shield shows them on a device is unobserved (scenario 33) | 2 | **Tested**: the shield copy by Swift tests, the controller, journal and screens by Dart tests |
| 13 | **VowPartner**: offline accountability | Partner PIN in the Keychain (PBKDF2, rate limited); delayed removal; forgotten-PIN recovery after at least 72 hours | No approval history; no signed in-person approval | 4 | Proposed |
| 14 | **VowKey**: NFC and QR | Nothing | Everything | 4 | Proposed |
| 15 | **Usage budgets** | Daily limits per blocked list (5 to 720 minutes) through one DeviceActivity activity with a threshold event per list; the list shielded from iOS's report until midnight; new or lower limits at once, raising or removing them waits; time already spent counted on iOS 17.4 and later; Home and the Daily limits screen name a reached limit | Whether iOS reports a reached limit promptly is unobserved (scenarios 36 to 38). No usage figures: iOS gives none to apps | 3 | **Tested**: the rules by Swift tests and shared vectors, the reconciler's handling by Swift tests, the screens by Dart widget tests. Compiled. The registration with DeviceActivity and the monitor extension's callback are compiled only |
| 16 | **Interface redesign** | "Obsidian and Copper" theme with design tokens; five tabs, Vows among them; Home links to Protection health | New palette; a Today tab; a prominent protection status | 5 | Proposed |
| 17 | **Onboarding** | Eight steps: welcome, privacy, access, office hours, sleep, selection, strict mode, review | Goals, mode choice, a first commitment, a schedule preview | 5 | Proposed |
| 18 | **Widgets, Live Activities, App Intents** | Nothing | New extension targets and a read-only view of the shared state | 5 | Proposed |
| 19 | **Apple Watch companion** | Nothing | A watchOS target | 5 | Proposed |
| 20 | **Privacy, security, recovery** | Atomic, checksummed policy file with a backup; cross-process lock; Keychain; log redaction; offline guard; fail-closed reconciliation that consults the shield stores when the run-time state is lost; policy changes that decide and save without waiting in between; recovery that restores blocked lists and vows as they were; vow decisions on the conservative clock; a remedy for every finding the app can act on | Encrypted local backup and restore | 1, 6 | Phase 1 part: **Tested** where it lives in the core (the reconciler), compiled where it lives in the app (`AppEngine`). Backup and restore: Proposed |
| 21 | **Safari distraction filtering** | Nothing | An investigation, then perhaps a Safari Web Extension | 6 | Proposed |
| 22 | **Tests** | 228 Swift tests, 836 Dart tests, 357 shared vector cases, one simulator integration test, forty-two documented device scenarios | Coverage for every new feature; native enforcement code that no test reaches | every phase | Ongoing |

## Apple APIs: what is possible

Checked against Apple's developer documentation on 29 November 2026. "Verified" means the documentation says so. It does not mean the behaviour was observed.

| Need | API | Availability | Verified facts | Consequence for ScrollVow |
| --- | --- | --- | --- | --- |
| Block apps and sites | `ManagedSettingsStore.shield` | iOS 15 | "Your app can shield up to 50 application tokens at once." Setting a value to `nil` removes the app's configuration. "The system doesn't guarantee that the settings you specify govern the device's behavior" | Lists are limited to 50 tokens of each type. An app can read back what it set, never what iOS enforces |
| Separate shields per source | `ManagedSettingsStore(named:)`, `clearAllSettings()` | iOS 16 | Stores with the same name share settings | One named store per blocked list. Clearing one cannot lift another |
| Find stores left behind | `ManagedSettingsStore.stores`, `deleteStore()`, `isActive` | **iOS 26.5** | Lists every store the app configured | Not usable on iOS 17 to 26.4, so store names come from a fixed set of slots that can be swept in full |
| Run at schedule boundaries | `DeviceActivityCenter.startMonitoring` | iOS 15 | Callbacks arrive "when the device is in use". Monitoring too many, or too tightly scheduled, activities throws. A new registration for the same name overwrites the old one | Boundaries are wake-up calls; the whole policy is re-evaluated each time |
| Usage budgets | `DeviceActivityEvent(threshold:)`, `eventDidReachThreshold` | iOS 15; `includesPastActivity` iOS 17.4 | Activity "accumulates based on the time zone of the scheduled start date". The app is told a threshold was reached, not how much was used | Budgets are feasible as "shield when iOS says the threshold was reached". No usage figure reaches the app |
| Text on the shield | `ShieldConfiguration` | iOS 15 | Icon, title, subtitle, a primary and a secondary button; submenu items for the secondary button on newer systems | FutureMe messages fit. Nothing interactive beyond buttons |
| A pause before opening | `ShieldActionResponse.defer`, `.close`, `.none` | iOS 15 | `defer` redraws the shield so the extension can change its appearance | A "wait, then decide" shield is possible. Whether a countdown can be shown is **unverified**: iOS does not refresh a shield on its own |
| Open ScrollVow from the shield | `ShieldActionResponse.openParentalControlsApp` | **iOS 26.5** | Opens the app responsible for the shield | Reflection prompts can open in the app on iOS 26.5 or later; earlier systems need a fallback |
| Individual authorization | `AuthorizationCenter.requestAuthorization(for: .individual)` | iOS 16 | The person authenticates themselves | Unchanged. The owner can always revoke it |
| On-device language model | `FoundationModels.SystemLanguageModel` | iOS 26 | Three model versions so far, changing with system updates | Output must stay validated by code; wording can change between systems |
| Calendar | `EKEventStore.requestFullAccessToEvents` | iOS 17 | The system asks once | LifeSync can read events while the app runs. Background refresh is at the system's discretion |
| NFC | `NFCNDEFReaderSession` | iOS 11 | One session at a time, started by the app | VowKey is a foreground scan. Tag contents can be copied, so a tag is friction, not authentication |
| Live Activities | `ActivityKit.Activity` | iOS 16.1 | "You can only start a Live Activity while the app is in the foreground" unless it is started remotely | A focus-session countdown can start from the app, not from the monitor extension |
| Siri and Shortcuts | `AppIntent` | iOS 16 | Intents can require authentication and confirmation | Only actions that strengthen protection or read status will be exposed |
| Apple Watch | `WCSession` | watchOS 2 | Family Controls lists iOS, iPadOS and Mac Catalyst only | The watch can show status and start a session on the phone. It cannot block anything itself |
| Widgets | WidgetKit | iOS 14 | Timelines are refreshed on the system's budget | Widgets show the plan (next window, progress), not live enforcement |

## What is not possible, and what ScrollVow does instead

| Asked for | Why not | Closest legitimate alternative |
| --- | --- | --- |
| Preventing the owner from revoking Screen Time access or deleting the app | No public API under individual authorization | State it plainly; record the loss of access; require re-selection afterwards |
| Confirming that an app is blocked right now | iOS does not report enforcement | VowGuard's three levels: intended, observed in the app's own stores, and "a shield was drawn at this time" recorded by the shield extension |
| Blocking Reels or Shorts inside a native app | Shields cover whole apps and whole domains | Block the app; a Safari extension for the same sites on the web is under investigation (Phase 6) |
| Exact usage time per app | The host app receives no usage data | Thresholds from iOS; Apple's own report view for figures the app cannot read |
| Remote partner approval | Would need a server | A PIN entered on the device; signed approvals exchanged in person |
| Instant calendar-driven protection while the app is closed | Background execution is not guaranteed | Calendar-derived windows are registered ahead of time and refreshed when the app runs |
| Applying a delayed change at the exact second | The monitor extension must not edit the policy, and the app may not be running | The change applies when the app is next opened; protection can only last longer |
