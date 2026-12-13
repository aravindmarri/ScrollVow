<p align="center">
  <img src="docs/assets/logo.png" alt="ScrollVow" width="128">
</p>

<h1 align="center">ScrollVow</h1>

<p align="center"><em>Keep the promise you made to yourself.</em></p>

ScrollVow is a free, open-source iPhone app that blocks the apps and websites you choose during the hours you choose — office hours, sleeping hours, study or gym time — and does not give you a quick way out. There is no "Ignore Limit", no snooze and no instant unlock. Blocking is done by iOS itself through Apple's Screen Time frameworks, so it keeps working when ScrollVow is closed and after the phone restarts.

Everything stays on the device. There is no account, no server, no analytics, no advertising and no subscription.

> [!IMPORTANT]
> **Project status: it builds and its automated tests pass; it is not yet proven.** The code in this repository was written on a Windows machine without Flutter, Xcode or an iPhone available. In CI the unsigned iOS app builds with its five extensions, the Swift rule engine and the Dart code pass all of their tests, and the interface runs through onboarding on an iOS simulator against a simulated engine. It has never been signed or run on an iPhone, so whether it blocks anything is still unproven. [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) says exactly what exists, what has been checked and what still has to be proven. Do not rely on ScrollVow to block anything until the acceptance tests in [docs/acceptance-tests.md](docs/acceptance-tests.md) have passed on a real iPhone.

## How it works

1. You allow Screen Time access for yourself, pick apps, categories and websites in Apple's own picker, and set the hours you want protected.
2. ScrollVow stores that as a policy and registers the start and end of every window with iOS (`DeviceActivity`).
3. At each boundary iOS wakes a small extension, which re-evaluates the whole policy and raises or lowers system shields (`ManagedSettings`). Each blocked list owns its own shield store, so one schedule ending cannot release what another still blocks.
4. A shielded app shows ScrollVow's shield with one button: **Go Back**.
5. With strict mode on, any change that would reduce protection — deleting a schedule, shortening a window, unblocking an app, turning strict mode off — waits for a delay (24 hours by default) before it takes effect. Changes that add protection apply immediately.
6. A **vow** is a commitment for a number of days with schedules of its own. Its mode decides how weakening it is treated: Mindful applies changes at once, Focus can make them wait, Vow always does, for the vow's own delay, whether or not strict mode is on.

```mermaid
flowchart LR
    subgraph Flutter["Flutter UI (Dart)"]
        UI["Screens<br/>Riverpod · GoRouter"]
        DB[("Drift / SQLite<br/>mirror + history")]
    end
    subgraph App["Runner app (Swift)"]
        Bridge["ProtectionBridge<br/>Pigeon"]
        Engine["AppEngine<br/>only writer of the policy"]
    end
    subgraph Group["App Group container"]
        Policy[("policy.json<br/>source of truth")]
        Tokens[("selection tokens")]
    end
    subgraph Ext["Extensions (Swift)"]
        Monitor["Device Activity Monitor"]
        Shield["Shield Configuration<br/>Shield Action"]
    end
    iOS["iOS Screen Time<br/>DeviceActivity · ManagedSettings"]

    UI <--> Bridge --> Engine
    UI <--> DB
    Engine --> Policy
    Engine --> Tokens
    Engine -- "register windows" --> iOS
    iOS -- "window starts / ends" --> Monitor
    Monitor --> Policy
    Monitor -- "raise / lower shields" --> iOS
    iOS -- "draws" --> Shield
```

The same Swift rules (`ios/Shared/Sources/ScrollVowCore`) are compiled into the app and its extensions, and are unit-tested as a plain Swift package. The Dart side re-implements the read-only parts for previews and is held to the same answers by shared test vectors. More in [docs/architecture.md](docs/architecture.md).

## What it cannot do

iOS gives the owner of an iPhone the last word, and ScrollVow does not pretend otherwise:

- You can always turn off ScrollVow's Screen Time access in the Settings app, or delete the app. Either removes every shield at once.
- Schedules follow the device clock. ScrollVow is deliberately conservative when the clock or time zone changes, but it cannot make iOS ignore them.
- iOS applies a window's start and end when the phone is next used, not on the exact second.
- It cannot block one part of an app (Shorts, Reels) while leaving the rest usable, and it cannot see how long you use anything.

If you need a barrier you cannot remove yourself, have someone you trust set a Screen Time passcode on your phone and hold the ScrollVow partner PIN. The full list is in [docs/known-limitations.md](docs/known-limitations.md) and the reasoning in [docs/threat-model.md](docs/threat-model.md).

## Features

| Area | What is implemented in code |
| --- | --- |
| Onboarding | Eight steps: welcome, privacy, Screen Time access, office hours, sleeping hours, what to block, strict mode, review and activate, with your reason kept for the shield. Or restore from an encrypted backup |
| Today | A strip of the day on Home: protected stretches, now, and what is left |
| Schedules | Office, sleep, study, gym and custom schedules; several windows each; overnight windows; weekly timeline; overlap handling |
| Ready-made routines | Six common ways to protect time, from a phone-free first hour to a quiet Sunday, each opened in the editor to fit your day before it is saved |
| Step up gradually | A schedule that grows a little every week until it reaches the length you choose, for anyone who has tried going cold turkey and given up |
| Blocked lists | The main list and up to eight named ones, so different hours can block different things. Only names and counts are kept outside Apple's picker |
| Vows | Commitments of 1 to 365 days or open-ended, each with its own schedules, mode (Mindful, Focus or Vow) and change delay. Weakening a vow waits for its delay; strengthening applies at once. Milestones, a private journal, and lines to your future self (FutureMe) shown on the shield while that vow is blocking |
| Focus now | A session from this minute for 25 minutes to 3 hours, held to by default |
| Plan tomorrow | Tonight, choose tomorrow's focus blocks and what they are for; they become a one-day vow, and your line is shown on the shield during them |
| Week in review | The last seven days beside the seven before, in plain sentences: time protected, times you turned back, delays that changed your mind, plans kept. Then one line for next week, shown on the shield |
| Change history | A record on the phone of every change requested, what waited, what was cancelled and what applied |
| Preview | The next seven days, hour by hour, with waiting changes, overlaps, short gaps and clock changes, worked out by the rules that enforce. Also for an edit that has not been saved yet |
| Enforcement | A native shield store per blocked list, daily DeviceActivity wake-ups, whole-policy reconciliation, fail-closed when configuration is unreadable |
| Protection health | One report that keeps apart what the plan intends, what the app's own settings read back, and whether iOS has been seen to draw a shield, with a remedy wherever the app can offer one |
| Strict mode | Delayed reductions measured with a monotonic clock, one pending change per target, cancel at any time, conservative handling of clock and time-zone changes |
| Partner PIN or codes | Optional accountability held by someone else: a PIN typed on this phone, or six-digit codes from the partner's own authenticator app (RFC 6238, offline, each accepted once), so they can approve from anywhere without installing ScrollVow. Rate limiting, delayed recovery, and an approval history. It gates requests; it never unlocks anything |
| VowKey | Up to three NFC tags or printed QR codes; once registered, weakening protection needs one scanned within two minutes |
| Instead of scrolling | Alternatives in your own words; "Did it" records one, with counts and days in a row |
| Shortcuts and Siri | Start a focus session or check protection, from an automation if you like. No action can weaken protection |
| Widgets | Home Screen and Lock Screen: protected now and until when, or what comes next. Only the kind of protection is shown, never a schedule's name |
| Live Activity | While protection is on, the Lock Screen and Dynamic Island count down to its end. Started when you open ScrollVow during a window; only the kind of protection is shown |
| Backup | A file sealed with your passphrase (AES-256-GCM), kept wherever you choose; restored only as a first activation |
| Shield | Custom shield with a single "Go Back" button and messages you approved |
| Websites | Domains chosen in Apple's picker, shielded by iOS |
| Insights | Local statistics from ScrollVow's own records, charts, Apple's Screen Time report panel |
| Apple Intelligence | Optional, on-device only, read-only: describe a routine, summaries, suggestions, shield messages, a question-and-answer assistant. Deterministic fallbacks everywhere |
| Diagnostics | Opt-in local log, user-initiated export, database integrity check |

"Implemented in code" is not "working". See [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md).

## Requirements

- iPhone with iOS 17 or later. The Apple Intelligence features need iOS 26 or later on a supported device and are entirely optional.
- To build: Flutter 3.50 or later. The iOS app itself can only be built on macOS with Xcode 26; this repository's GitHub Actions workflow does that for you.
- To install on a phone: an Apple Developer Program membership. Apple offers the Family Controls capability to paid members only, for development; distributing through TestFlight or the App Store additionally needs Apple's approval for the app and each of its four Screen Time extensions (the widget extension does not use Family Controls). See [docs/family-controls-entitlement.md](docs/family-controls-entitlement.md).

## Getting started

On Windows (PowerShell), with the Flutter SDK installed:

```powershell
powershell -ExecutionPolicy Bypass -File tool\bootstrap.ps1
```

```powershell
powershell -ExecutionPolicy Bypass -File tool\check.ps1
```

On macOS or Linux:

```sh
bash tool/bootstrap.sh
flutter analyze --no-fatal-infos
flutter test
```

`bootstrap` fetches packages and generates the two pieces of code that are not committed: the Pigeon bridge and the Drift database classes. `check` runs every check that works on your platform.

- [docs/development-setup.md](docs/development-setup.md) — toolchain, code generation, project layout
- [docs/windows-development.md](docs/windows-development.md) — what you can and cannot do from Windows
- [docs/ios-signing.md](docs/ios-signing.md) — bundle identifiers, App Group, signing, getting a build onto a phone

## Repository layout

```text
lib/                     Flutter app (feature-first: app, core, features, shared)
pigeons/                 The typed contract between Dart and Swift
ios/Runner/              App target: bridge, engine, Screen Time services, on-device AI
ios/Shared/              ScrollVowCore Swift package (rules + tests) and enforcement glue
ios/DeviceActivityMonitor, ShieldConfiguration, ShieldAction, DeviceActivityReport
                         The four extension targets
test/, integration_test/ Dart unit, widget, accessibility and integration tests
test_vectors/            Cases replayed by both the Swift and the Dart tests
tool/                    Bootstrap, checks, and generators (Xcode project, vectors, icons)
docs/                    Architecture, setup, signing, privacy, limits, testing
```

## Documentation

| Document | Contents |
| --- | --- |
| [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) | What is written, checked, compiled, tested and still unverified |
| [ROADMAP.md](ROADMAP.md) | Where the project is going, phase by phase, and the audit behind the plan |
| [docs/feature-matrix.md](docs/feature-matrix.md) | Every planned feature: what exists, what is missing, what Apple's APIs allow |
| [COMPETITOR_ANALYSIS.md](COMPETITOR_ANALYSIS.md) | Eight similar products and what ScrollVow does differently |
| [CHANGELOG.md](CHANGELOG.md) | What changed |
| [docs/architecture.md](docs/architecture.md) | Components, data flow, enforcement and strict-mode design |
| [docs/testing.md](docs/testing.md) | Test layers and how to run them |
| [docs/acceptance-tests.md](docs/acceptance-tests.md) | Fifty-nine scenarios to run on a physical iPhone |
| [docs/protection-integrity.md](docs/protection-integrity.md) | Protection health: what the app can and cannot know about its own blocking |
| [docs/known-limitations.md](docs/known-limitations.md) | What iOS does not allow, and what is unverified |
| [docs/threat-model.md](docs/threat-model.md) | What ScrollVow defends against, and what it does not |
| [docs/offline.md](docs/offline.md) | The offline guarantee and how it is enforced |
| [docs/apple-intelligence.md](docs/apple-intelligence.md) | The optional on-device AI features and their guard rails |
| [docs/recovery.md](docs/recovery.md) | Getting out of every stuck state |
| [docs/release-checklist.md](docs/release-checklist.md) | What must be true before a release |
| [docs/app-store.md](docs/app-store.md) | App Store and TestFlight preparation |
| [docs/security-review.md](docs/security-review.md) | The Phase 6 security and performance review |
| [PRIVACY.md](PRIVACY.md) · [SECURITY.md](SECURITY.md) · [CONTRIBUTING.md](CONTRIBUTING.md) | Policies |

## Privacy

ScrollVow makes no network requests and contains no analytics, advertising, crash-reporting or sign-in code; a check in CI fails the build if any is added. Screen Time authorization and Apple Intelligence model downloads are performed by iOS, not by the app. Details in [PRIVACY.md](PRIVACY.md).

## Licence

[MIT](LICENSE). ScrollVow is not affiliated with or endorsed by Apple. Screen Time, Apple Intelligence, iPhone and iOS are trademarks of Apple Inc.
