# Architecture

This document describes how ScrollVow is put together and why. It describes the design as written; see [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md) for what has been compiled, tested and observed on a device (at the time of writing: it builds unsigned in CI and its automated tests pass, but nothing has run on a device).

## The one idea to keep in mind

**iOS does the blocking. ScrollVow only tells iOS what to block and when.**

Shields are system restrictions held by iOS in `ManagedSettings` stores. Window boundaries are delivered by iOS through `DeviceActivity`. Neither depends on ScrollVow's process being alive, on a timer, on a background task or on the Flutter engine. Everything else in the design follows from that:

- the rules that decide what should be shielded have to be available to a tiny native extension, so they are written in Swift and have no Flutter dependency;
- the Flutter app is a control panel. It can ask for changes; it can never apply or remove a shield itself.

## Components

```mermaid
flowchart TB
    subgraph Dart["Flutter app — lib/"]
        direction TB
        Screens["presentation<br/>screens + Riverpod controllers"]
        Domain["domain<br/>schedule maths, strict-mode preview, statistics"]
        Repo["data<br/>ProtectionRepository"]
        Gateway["ProtectionGateway<br/>(interface)"]
        Drift[("Drift / SQLite<br/>mirror, history, preferences")]
        Screens --> Domain
        Screens --> Repo
        Repo --> Gateway
        Repo --> Drift
    end

    subgraph Runner["Runner app — ios/Runner"]
        direction TB
        Bridge["ProtectionBridge<br/>Pigeon host API"]
        Engine["AppEngine"]
        Services["AuthorizationService · ActivityPickerPresenter<br/>MonitoringScheduler · NotificationService"]
        AI["AIService<br/>on-device model, no tools"]
        Bridge --> Engine
        Engine --> Services
        Bridge --> AI
    end

    subgraph Core["ScrollVowCore — ios/Shared/Sources"]
        direction TB
        Strict["StrictModeEngine"]
        Reconciler["ProtectionReconciler"]
        Clock["ConservativeClock"]
        Eval["ScheduleEvaluator · WeekCoverage"]
        Integrity["IntegrityMonitor · PolicySimulator"]
        Pin["PinVault"]
        Store["PolicyStore · EventJournal"]
    end

    subgraph Extensions["Extensions"]
        Monitor["SVMonitorExtension"]
        ShieldUI["SVShieldConfigurationExtension"]
        ShieldAct["SVShieldActionExtension"]
        Report["SVReportExtension"]
    end

    subgraph Shared["App Group container"]
        Files[("policy.json · ledger.json · runtime.json<br/>events.jsonl · evidence.json · selection*.plist")]
    end

    Keychain[("Keychain<br/>PIN record")]
    iOS["iOS: FamilyControls · DeviceActivity · ManagedSettings"]

    Gateway <-. "Pigeon" .-> Bridge
    Engine --> Core
    Monitor --> Core
    ShieldUI --> Files
    ShieldAct --> Files
    Core --> Files
    Pin --> Keychain
    Services --> iOS
    Core -- "ShieldApplying" --> iOS
    iOS -- "boundaries" --> Monitor
    iOS -- "draws / button taps" --> ShieldUI
    iOS --> ShieldAct
    iOS --> Report
```

| Component | Where | Responsibility |
| --- | --- | --- |
| Flutter app | `lib/` | Onboarding, dashboard, schedule editing, insights, settings. Holds no authority over enforcement |
| Pigeon contract | `pigeons/protection_api.dart` | The only channel between Dart and Swift. Typed, versioned by the generator, 32 asynchronous calls |
| `ProtectionBridge` | `ios/Runner/Bridge` | Translates bridge calls into engine calls and results into DTOs |
| `AppEngine` | `ios/Runner/Platform` | The only writer of the policy. Owns authorization, the picker, monitoring registration, notifications |
| `ScrollVowCore` | `ios/Shared/Sources/ScrollVowCore` | Pure rules: schedules, blocked lists, strict mode, clock, PIN, persistence, reconciliation, the integrity monitor and the policy simulator. A Swift package with its own tests |
| Enforcement glue | `ios/Shared/Enforcement` | The real `ShieldApplying` (ManagedSettings) and the store for selection tokens |
| Monitor extension | `ios/DeviceActivityMonitor` | Runs the reconciler when iOS reports a window boundary |
| Shield configuration extension | `ios/ShieldConfiguration` | Supplies the look and wording of the shield, and records the time iOS asked for it |
| Shield action extension | `ios/ShieldAction` | Handles the single "Go Back" button and records that it was pressed |
| Report extension | `ios/DeviceActivityReport` | Lets iOS draw real Screen Time figures in a panel the app cannot read |

The Swift core is compiled directly into the Runner target and into the three extensions that need it. There is one implementation of every rule, not one per target.

## The Flutter side

The app is organised feature-first, with each feature split along Clean Architecture lines:

```text
lib/
  app/          bootstrap, router, top-level providers
  core/         database, platform gateway, theme, logging, utilities
  features/
    onboarding/      domain · presentation
    schedules/       domain · presentation   (schedules, blocked lists, the preview)
    protection/      domain · data · presentation
    dashboard/       domain · presentation
    health/          domain · presentation   (protection health)
    accountability/  presentation
    insights/        domain · presentation
    ai_assistant/    presentation
    settings/        presentation
  shared/widgets/
```

- **domain** is plain Dart with no Flutter imports: schedule validation, week coverage, the strict-mode preview, statistics. It is what the unit tests and the shared vectors exercise.
- **data** talks to the gateway and the database. `ProtectionRepository` is the only class that writes the policy mirror.
- **presentation** follows MVVM: a screen watches a Riverpod `AsyncNotifier` (the view model) and calls methods on it. Navigation is declared in one place with GoRouter (`lib/app/router.dart`).

### The gateway seam

`ProtectionGateway` is an interface with two implementations:

- `PigeonProtectionGateway` forwards to the native engine. It is the only file that imports generated Pigeon code.
- `FakeProtectionGateway` is an in-memory engine with the same rules, used by tests and by debug builds on platforms other than iOS.

`selectGateway()` picks between them. A release build always gets the real gateway, and so does any build on iOS; the fake can never be shipped as protection. Whenever the fake is in use, `enforcesProtection` is false and the UI shows a permanent "Nothing is being blocked" banner.

What the interface leaves out matters as much as what it contains: there is no call to clear shields, disable protection or overwrite the policy. A test (`test/core/platform/bridge_surface_test.dart`) reads the Pigeon definition and fails if such a method, or any token type, appears in it.

### The database is a mirror

The Drift database (`lib/core/database/app_database.dart`) stores:

- a **mirror** of the native policy (schedules, windows, blocked lists by name and size, policy flags, pending changes), tagged with the native policy version;
- **history**: protection events imported from the native journal, the sessions derived from them, and daily summaries;
- **preferences** and approved shield messages, AI insight cache, schema migration records.

Truth flows one way, native to Dart. The mirror is only written from a readable native policy, inside a transaction. If the database file is damaged it is set aside and recreated, and the mirror is rebuilt on the next sync; enforcement is unaffected. In the other direction, the mirror is what the app offers to restore from if the *native* policy file becomes unreadable — and that restore goes through the normal activation path, with the user confirming it.

## The native side

### State files

All enforcement state lives in the App Group container, under `Library/Application Support/ScrollVow/`, so the app and its extensions see the same files:

| File | Contents | Written by |
| --- | --- | --- |
| `policy.json`, `policy.backup.json` | The policy: schedules, blocked lists (name and counts), strict-mode flags, pending changes. Checksummed; the previous version is kept as a backup | App only |
| `selection.plist`, `selection.pending.plist`, `selection.draft.plist` | Apple's opaque selection tokens for the main list: enforced, waiting for the delay, waiting for the PIN | App only |
| `selection.<n>.plist` and its `.pending` and `.draft` forms | The same three files for the blocked list in slot `n` (1 to 8) | App only |
| `evidence.json` | When iOS last asked the shield extension to draw a shield, and how often it has. Nothing about which app | Shield configuration extension |
| `ledger.json` | Clock observations and the time credited to each pending change | App and monitor |
| `runtime.json` | What is currently shielded, last reconcile, monitoring report, authorization memory | App and monitor |
| `events.jsonl` | Append-only journal of observed events, drained by the app into the database | All |
| `settings.json`, `shield-messages.json` | Reminder lead time, AI switch, approved shield messages | App only |
| `diagnostics.log`, `diagnostics.1.log` | Opt-in developer log, bounded and rotated | All |
| `state.lock` | Advisory `flock` lock around read-modify-write sequences | — |

Files are written atomically with `completeUntilFirstUserAuthentication` protection — encrypted at rest, yet readable by the monitor extension when a boundary passes while the phone is locked — and the directory is excluded from backups.

The partner PIN is the one thing not stored here. Its salted derivation lives in the Keychain (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, not synchronised).

### Enforcement

Each blocked list owns a **named** `ManagedSettingsStore`: `scrollvow.list.0` for the main list and `scrollvow.list.1` to `scrollvow.list.8` for the lists the user creates. iOS computes the effective restriction from all stores together. A list can therefore only add shields, and clearing the store of a list that is no longer needed cannot lift what another list still holds. One more store, `scrollvow.guard`, carries the optional "refuse app deletion" setting.

The names come from a fixed set of slots on purpose. Before iOS 26.5 an app cannot ask which stores it has configured, so a store under a name nobody remembers could shield for ever. With nine fixed names the reconciler visits every store on every run: the lists that should be shielded are applied, every other store is cleared. Stores from the earlier design, one per kind of schedule (`scrollvow.office`, …), are never written any more; they are cleared once the list stores have been applied.

`ProtectionReconciler` is the only code that raises or lowers a shield. It never reacts to a single event; it always re-derives the answer from the whole policy:

```mermaid
sequenceDiagram
    participant iOS
    participant M as Monitor extension
    participant R as ProtectionReconciler
    participant F as App Group files
    participant MS as ManagedSettings stores

    iOS->>M: intervalDidStart / intervalDidEnd
    M->>R: reconcile(trigger)
    R->>F: lock, read policy + ledger + runtime
    alt policy unreadable while shields are up
        R-->>M: fail closed — change nothing, record the problem
    else policy readable
        R->>R: ConservativeClock.observe()
        R->>R: evaluate every schedule at every required instant
        loop each list slot, 0 to 8
            R->>MS: apply the list's shield, or clear its store
        end
        R->>F: write runtime + ledger, append events, unlock
    end
```

The app runs the same reconciler on launch, when it returns to the foreground, and after every change.

Two details make boundary handling robust:

- **Lookahead.** DeviceActivity callbacks can arrive slightly before the wall clock reaches the boundary. For interval callbacks the reconciler also evaluates 90 seconds ahead, so a start callback finds its window open. An end callback evaluates *only* the lookahead instant, so a callback that arrives a second early does not leave the shield up with no further callback coming. Windows are at least 15 minutes long, so 90 seconds can never skip one.
- **Fail closed.** If the policy cannot be read while shields are up, nothing is cleared. The app reports a configuration error and offers recovery the next time it is opened. "Shields are up" is read from the stores themselves, not only from the run-time state file, so losing that file as well does not make the engine take the phone for a fresh install.
- **One writer at a time.** `AppEngine` is the only writer of the policy and runs on the main actor. A method that changes the policy does all of its waiting first (authorization, the PIN check, Apple's picker) and only then reads the policy, decides and saves, with nothing awaited in between. A change can therefore not be built on a copy of the policy that another change has replaced. A save that fails is reported; it is never swallowed.

### Scheduling

DeviceActivity allows at most 20 monitored activities, each at least 15 minutes long. Rather than one activity per schedule per weekday, `ActivityPlanner` registers one **daily repeating** activity for each distinct start-and-end pair in the policy, named `sv.w.<start>.<end>` (for example `sv.w.0900.1700`). The activity is only a wake-up; whether a window actually applies today is decided by the reconciler from the policy. A policy that needs more than 20 distinct pairs is rejected at validation time, with an explanation, instead of being silently truncated.

Registration is idempotent. An activity whose schedule is already what the policy needs is left alone, because re-registering makes iOS replay its callbacks.

### Strict mode

`StrictModeEngine` is a pure function of the policy, the requested operation and the time. Its rules:

1. Before protection is activated, every change applies immediately.
2. A change that keeps or increases protection always applies immediately.
3. A change that reduces protection becomes a pending change and applies no sooner than the longest delay among the owners it weakens: the policy's own (strict mode and its delay, 24 hours by default, one hour to seven days) for schedules outside any vow, and each vow's own for that vow. With no vows this is exactly "with strict mode on, wait for the delay".
4. Forgotten-PIN recovery always waits at least 72 hours once protection is active, whether or not strict mode is on.
5. At most one change waits per target (a schedule, strict mode, the delay, the removal guard, the selection of each list, the PIN). A newer request replaces the older one.
6. Cancelling a pending change keeps protection, so it is always allowed.

"Reduces protection" is decided mechanically. Protection is a set of pairs: a minute of the week and a list. A schedule change is a reduction if any pair that was covered is no longer covered. A minute that list A covered counts as still covered only if, afterwards, a schedule covers it with A itself or with a list known to contain everything in A. The engine cannot look inside a list (tokens are opaque), so the app, which can compare tokens, states which lists contain which; a list that is about to lose items counts as what it will be afterwards. With nothing stated, lists are treated as unrelated, which is the cautious reading.

A selection change is a reduction if any token is dropped **and** a schedule that is switched on uses the list. Naming a list shields nothing, and a list can only be deleted once no schedule, paused or not, uses it; neither is a reduction.

```mermaid
stateDiagram-v2
    [*] --> Requested
    Requested --> Applied: not a reduction,<br/>or strict mode off
    Requested --> NeedsPin: reduction and a partner PIN is set
    NeedsPin --> Requested: correct PIN
    NeedsPin --> [*]: wrong PIN (rate limited)
    Requested --> Pending: reduction with strict mode on
    Pending --> Cancelled: user cancels (always allowed)
    Pending --> Pending: replaced by a newer request<br/>for the same target (wait restarts)
    Pending --> Applied: wall clock reached AND<br/>monotonic time credited,<br/>next time the app reconciles
    Applied --> [*]
    Cancelled --> [*]
```

A pending change is due only when **both** the wall clock has reached its effective time **and** enough monotonic time has been credited to it. Only the app applies due changes; the monitor extension never edits the policy.

### Vows

A vow is part of the policy document (schema version 3): a name, a private reason, a first and last day as `LocalDay` numbers (days since 1 January 1970), a mode (Mindful, Focus or Vow) and a change delay. A schedule belongs to a vow through its `vowId`; the others follow the policy's own rules.

- **When a vow's schedules count.** A window belongs to the day it starts. A vow's window is in force if the vow has been made, the day is within its period and before any early end. Evaluation therefore works on calendar days (`ScheduleEvaluator.activeSources(_:day:minuteOfDay:)`); for a schedule outside any vow the calendar answer is the weekly answer, and the shared vectors check that on every weekly case.
- **What weakening a vow means.** Removal is compared on the calendar from today until a week after the last vow ends, as (minute, list) pairs, per owner. A pair an owner loses is still covered only by the same owner or one whose changes wait at least as long, so a schedule cannot be moved from a strict vow to a gentle one to dodge the wait. Shortening a vow, ending it early, a gentler mode and a shorter delay are reductions in their own right.
- **States** are worked out, never stored: draft, scheduled, active, change pending, completed, recovery pending (an early end is waiting), interrupted (ended early). `VowEngine.state`.
- **Settling.** Two days after a vow's last day nothing of it can still be running, so its schedules are filed away with it (`VowEngine.settling`), freeing their monitoring slots. The app does this when it reconciles.
- **Which day it is.** Every vow decision uses `ConservativeClock.decisionDay`: the earliest day any believable reading gives (the device clock, the monotonic time while they disagree, the previous zone during the grace). A vow therefore never ends early because the date was moved; the remaining gap is that a moved clock is believed after a day, as for shields.
- **Bounds.** A vow starts at most a year ahead and names at most 365 days, every day number lies between 1970 and 2243, and no calendar search looks further than the longest vow the operations can create, so a corrupt or hostile document cannot make the monitor extension allocate without bound.
- **Focus sessions** are one-day Focus vows with one schedule from the current minute, made in three requests. **FutureMe** lines are approved shield messages with a `vowId`; the shield extension shows one only while that vow is shielding, with "Day N of your M-day vow" and never the vow's name. **The change history** is a bounded file (`history.json`) written by `AppEngine` after every request, cancellation, due change and activation, and read through `getChangeHistory`.

### Time

The wall clock and the time zone can be changed by the user, so `ConservativeClock` believes neither on its own:

- **Delays are measured monotonically**, with `CLOCK_MONOTONIC_RAW`, which keeps counting while the phone sleeps and cannot be set by hand. After a restart only the time since boot is credited, so time spent switched off can lengthen a delay and never shorten it.
- **A wall clock that jumps is not believed straight away.** While the device clock disagrees with the time implied by the monotonic clock by more than two minutes, protection is evaluated at both times and shields stay up if either says a window is active. The device clock is accepted again after 24 hours of monotonic time.
- **A time-zone change does not lift protection.** For 24 hours after the zone changes, schedules are honoured in both the old zone and the new one.

The dashboard says so in words ("Shields are being held while the clock or time zone settles") instead of presenting it as ordinary protection. The remaining gap is documented in [threat-model.md](threat-model.md).

### Protection integrity

`IntegrityMonitor` turns observable facts into one report: a state, three separate statements (what the plan intends, whether the app's own stores and registrations read back as planned, and whether iOS has been seen to draw a shield), and a list of findings, each with something to do about it. It is a pure function in the core with its own vectors. `AppEngine` only gathers the facts. The whole design is in [protection-integrity.md](protection-integrity.md).

### The policy simulator

`PolicySimulator` works out what the policy will do over a number of consecutive days: which schedules and lists are active in each stretch, where one schedule ends while another carries on, short gaps, schedules that add nothing, lists that are empty, how close the plan is to DeviceActivity's limit of twenty, and the effect of each pending change from the earliest moment it may apply. Days on which the clocks change are supplied by the caller, which reads them from the time zone. It uses `StrictModeEngine.applying` and `WeekCoverage`, the same code that enforces, and it writes nothing. Its answer is a statement about the rules. It is never evidence of what a device does, and the screen says so.

### The partner PIN

`PinVault` stores a PBKDF2-HMAC-SHA256 derivation (600,000 iterations, 16-byte random salt) in the Keychain, never the PIN. Wrong attempts are rate limited, with lockouts counted in monotonic time: one minute after the third, rising to four hours from the seventh. The derivation runs off the main thread.

The PIN does one thing: it must be supplied before a reduction can be *requested*. It does not shorten the wait and nothing else is unlocked by it.

### On-device AI

`AIService` wraps Apple's `SystemLanguageModel`. The session is created with an empty tool list, and the service holds no reference to the policy store, the strict-mode engine, ManagedSettings, the PIN vault or the authorization centre — it has nothing to act with. Its outputs are treated as untrusted: generated schedules pass through `RoutineValidator`, and generated prose is discarded if it contains a number that is not in the facts it was given (`NumericGrounding`). A suggested schedule is only ever a proposal that the user must confirm, and confirming it goes through the same strict-mode path as any manual edit. See [apple-intelligence.md](apple-intelligence.md).

## A change, end to end

```mermaid
sequenceDiagram
    actor User
    participant UI as Flutter screen
    participant B as ProtectionBridge
    participant E as AppEngine
    participant S as StrictModeEngine
    participant F as App Group files

    User->>UI: shorten "Office hours"
    UI->>B: previewPolicyChange
    B->>E: preview
    E->>S: assess
    S-->>UI: reduction, 240 min/week removed, waits 24 h, PIN needed
    UI->>User: explain the wait, ask to confirm, ask for the PIN
    User->>UI: confirm + PIN
    UI->>B: requestPolicyChange(pin)
    B->>E: submit
    E->>E: verify PIN (rate limited)
    E->>S: submit
    S-->>E: scheduled(PendingChange)
    E->>F: save policy (current schedule unchanged)
    E-->>UI: scheduled, effective at …
    Note over UI,F: Protection is exactly as it was.<br/>The change applies when the app next reconciles after the wait.
```

## Testing seams

| Seam | Real | In tests |
| --- | --- | --- |
| `ShieldApplying` | `ManagedSettingsShieldApplier` | `FakeShields` records calls, per list slot |
| `SystemClock` | `DeviceClock` | `FakeClock` sets wall, monotonic and zone independently |
| `SecureStore` | `KeychainStore` | `InMemorySecureStore` |
| `StateDirectory` | App Group container | a temporary directory |
| `ProtectionGateway` | `PigeonProtectionGateway` | `FakeProtectionGateway` |
| `Clock` (Dart) | system clock | a fixed clock |

Rules that exist in more than one language are pinned together by **shared vectors**: `tool/vectors/generate_vectors.py` contains a third, independent implementation that writes expected answers to `test_vectors/`, and both the Swift and the Dart test suites replay them. See [testing.md](testing.md).

## Build

`ios/Runner.xcodeproj/project.pbxproj` is generated by `tool/xcodeproj/generate.py` — the project is developed on Windows, where there is no Xcode to maintain it. The generator describes six targets (Runner and five extensions: four for Screen Time and one for widgets and the Live Activity, whose attributes file is also compiled into Runner), discovers Swift files by directory, keeps the identifiers of the stock Flutter template so the Flutter tool treats it as an ordinary project, and verifies its own output. CI fails if the committed project differs from what the generator produces.

Bundle identifiers, the App Group and the development team are build settings (`ios/Config/Identity.xcconfig`), overridden per developer in a git-ignored `Local.xcconfig`. See [ios-signing.md](ios-signing.md).
