# Changelog

Notable changes to ScrollVow. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). No version has been released: the app has never been signed or run on an iPhone, and nothing here has been observed on a device ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)).

Entries say what changed in the code. Whether a change has been compiled, tested or seen working is recorded in the status document, not here.

## Unreleased

### After Phase 6: widgets

#### Added

- **Widgets** for the Home Screen (small) and the Lock Screen (rectangular, circular, inline): protected now and until when, or free and what comes next. A new WidgetKit extension, `SVWidgetExtension`, reads the policy from the App Group and works it out with the evaluator that enforces (`WidgetSnapshot`); its timeline turns over at each boundary of the next day. Only the kind of protection is shown, never a schedule's or vow's own name. The app reloads the widgets after every change it saves.
- **Plan tomorrow**, from Vows and, after 18:00, from Home: up to four focus blocks for tomorrow and a line about what they are for. Saved as a one-day Focus vow made tonight, optionally held for an hour against weakening; the line is shown on the shield during the blocks. Adding time later applies at once; taking it away waits.
- **Week in review**, from Insights: the last seven days beside the seven before, in a few plain sentences and the counts behind them (time protected, days held, times you turned back from a blocked app, things done instead of scrolling, weakening changes cancelled during their wait, planned days kept). Counted from what the phone recorded; nothing is estimated or scored. Offered on Home on Sunday evening and Monday. One line for next week can be put on the blocked-app screen from there, and the summary can be copied as plain text, with no names in it, to send to someone who helps.
- **Live Activity** on the Lock Screen and in the Dynamic Island while a window that ends within eight hours is on: the kind of protection, its end, and a countdown that runs without the app. Drawn by the widget extension, started by the app the next time it is opened during the window (iOS allows no other way without a server), updated when the end moves and ended when nothing protects. Only the kind of protection is shown. It can be turned off for ScrollVow in iOS Settings.
- **Ready-made routines**, from Schedule: six starting points (phone-free first hour, deep work mornings, screen-free dinner, wind down before bed, study evenings, quiet Sunday), each opened in the schedule editor to adjust before anything is saved. Routines whose exact hours are already protected say so.
- **Step up gradually**, from a schedule's editor: the schedule grows by 10, 15 or 30 minutes a week, starting earlier or ending later, until each window reaches a length you choose (up to 12 hours). Each step only adds protection, so it applies at once through the engine and is recorded in the change history. Steps are taken when the app is opened, and missed weeks are caught up then. Plans are kept on the phone and are not part of the backup.
- Device scenarios 55 to 59.

#### Changed

- Six targets: the widget extension needs the App Group and not Family Controls; the bundle check and the signed workflow know this.

### Phase 6: release preparation

#### Added

- **Encrypted backup**, under Settings → Back up: the configuration sealed with a passphrase given twice (AES-256-GCM, key from PBKDF2-HMAC-SHA256 with 600,000 rounds), offered through the share sheet. It holds schedules, vows, list names, daily limits, settings, shield messages and alternatives to scrolling; never which apps are blocked, the partner PIN or codes, VowKeys or history.
- **Restore from a backup**, on the welcome screen: pick the file, enter the passphrase, see what it holds, allow Screen Time access, choose the apps again, confirm. Only before protection is active, and through the usual activation checks.
- **Dependency audit** in CI (`tool/check/dependency_audit.py`): a package with a security advisory, a retracted version or a discontinued package fails the build.
- [docs/security-review.md](docs/security-review.md) and [docs/app-store.md](docs/app-store.md).
- Device scenarios 53 and 54.

#### Changed

- The bridge has 48 calls: `exportBackup`, `pickBackup` and `openBackup` were added.
- The privacy policy lists the partner secret, VowKey digests, the approval history, alternatives to scrolling and the backup export.

#### Decided

- No Safari Web Extension: it would have to read the pages a person visits, and Screen Time already shields chosen domains in Safari.

### Phase 5: experience

#### Added

- **Today** on Home: a 24-hour strip with the protected stretches of the day and a marker for now, and in words "Protected now, until 17:00", "Free until 21:00" and the protection left today. Read out as one sentence by VoiceOver.
- **Shortcuts and Siri**: *Start a focus session* (5 to 240 minutes on the main list) and *Check protection* (yes or no, with a sentence). Both work from automations, for example when arriving somewhere or when a Focus turns on. There is no action that weakens protection. Explained under Settings → Shortcuts and Siri.
- **Your reason**, on onboarding's review: why this matters, in the user's words, kept as a shield message once activated.
- An accessibility review of every screen added since Phase 2: the iOS tap target and label guidelines, and layout at text scales 1.3 and 2.0 (28 new tests).
- Device scenarios 50 to 52.

#### Not done

- Widgets, Live Activities and an Apple Watch app: each is a new target that cannot be tried without a signed build.

### Phase 4: behaviour

#### Added

- **VowReset**, from Home → Instead of scrolling: a list of things to do instead, in the user's own words, with six starters offered once and up to 12 in all. "Did it" records an entry, with an undo; nothing is recorded by itself. The screen counts today, the last 7 and 28 days, days in a row and the alternative done most often. Entries keep the label they were recorded with and are kept for 90 days.
- **VowKey**, under Settings → VowKeys: up to three NFC tags or printed QR codes as physical friction. Once one is registered, every change that weakens active protection, taking items off a list in use included, asks for a key to be scanned within two minutes; a showing counts for one change, and the change still waits for its delay. Removing a key needs a key. "I lost my VowKeys" forgets every key after 72 hours. Only a salted SHA-256 digest of what a tag or code holds is kept, in the Keychain.
- A native scanner: AVFoundation for QR codes, Core NFC (`NFCNDEFReaderSession`) for tags. No new runtime packages.
- **VowPartner codes**, under Settings → Partner codes: instead of a PIN, the partner can approve with the six-digit code from their own authenticator app (standard RFC 6238 TOTP). Set up offline: the secret is created and shown natively, once, as a QR code and text, and is kept only in the Keychain; setup finishes only when the partner types a matching code. Each 30-second code is accepted once. The PIN's rate limits, removal delay and 72-hour forgotten-credential reset all apply.
- **Approval history**, under Settings: the last 100 partner checks with their time, method, result and kind of change. No code or PIN is kept.
- Device scenarios 43 to 49 in [docs/acceptance-tests.md](docs/acceptance-tests.md).

#### Changed

- The bridge has 45 calls: six VowKey calls and two VowPartner calls were added; the accountability status says whether codes are in use. A change preview says whether a VowKey is needed, and change and selection outcomes include "VowKey required".
- The Flutter database is at schema version 5 (alternatives and resets) and upgrades in place.
- The Info.plist carries `NSCameraUsageDescription` and `NFCReaderUsageDescription`; the app's entitlements name the NDEF reader format.

#### Not done

- Signed in-person QR approvals with nonces, as first planned, were replaced by partner codes: they need the partner to have ScrollVow, and codes from any authenticator app give the same expiry and replay protection with nothing to install. Several partners and per-vow partners are not built.

### Phase 3: offline intelligence

#### Added

- **Daily limits** (usage budgets), under Schedule → Daily limits: a number of minutes a day, 5 to 180 on the screen and up to 720 in the engine, for any blocked list. iOS counts the combined time spent in everything on the list and tells ScrollVow when the day's total reaches the limit; the list is then shielded until midnight. ScrollVow never learns how long anything was used. A new or lower limit applies at once; raising or removing one, or taking apps off its list, waits like any weakening change. Home names a list whose limit was reached. All limits share one DeviceActivity activity, `sv.b.daily`, with a threshold event per list, and count time already spent that day on iOS 17.4 and later.
- **Patterns** (VowSense), on the Insights tab: plain counting over the last four weeks of what the phone recorded. The three hours and the weekday holding most Go Back taps on a shield, requests to weaken protection made late at night, requests cancelled while they waited, and two weeks or more of intact protection, each with the numbers it rests on. Two suggestions follow from them, a longer wait for weakening changes and making steady schedules into a vow; neither changes anything until the user chooses it.
- **Calendar** (LifeSync), under Schedule → Calendar: protection around events in the calendars the user chooses, read through EventKit only while the screen is open. Buffers of up to 30 minutes, events that touch merged, overlapping events pointed out, short events lengthened to 15 minutes, all-day events and events the user leaves out skipped, with the reason shown for each. Protect makes a Focus vow for that day only, optionally locked for an hour. A change in the calendar is shown, never applied by itself.
- Shared vector cases for limits in the strict-mode, validation, planner and simulation files (22 new cases).
- Device scenarios 36 to 42 in [docs/acceptance-tests.md](docs/acceptance-tests.md).

#### Changed

- The policy file is at schema version 4 (budgets); earlier files are read unchanged. The Flutter database is at schema version 4 and upgrades in place.
- A list with a daily limit cannot be deleted, and taking apps off it waits.
- The bridge has 37 calls: four read-only calendar calls were added. Policy snapshots, change requests and activation carry budgets; the status says which lists are shielded because of a limit.
- The diagnostics file lists limits by list number and minutes, and which were reached, never names or tokens.
- The Privacy page says what daily limits and the calendar can and cannot see.
- The Info.plist carries `NSCalendarsFullAccessUsageDescription`.

#### Not done

- Pauses before opening in Mindful mode are deferred: see [docs/known-limitations.md](docs/known-limitations.md#vows).

### Phase 2: commitment platform

#### Added

- **Vows**, on a new Vows tab. A vow has a name, an optional private reason, a first day, a length (1, 7, 14, 30, 60 or 90 days, any length up to 365, or open-ended), a mode and a change delay of its own, and schedules that belong to it and shield only on its days. It is written as a draft, given schedules, and made after a confirmation that says what will wait. States: draft, starting later, in force, change waiting, ending early, completed, ended early.
- **Modes.** Mindful makes no change wait and puts a reflection question on the shield. Focus may make weakening changes wait for a delay of 1 hour to 7 days, or not at all. Vow always makes them wait, whatever strict mode says.
- **Focus now**: a session from the current minute for 25 minutes to 3 hours, on any blocked list, held to by default (ending early waits an hour).
- **FutureMe**: up to three lines per vow, written by the user, chosen from their reason, or suggested on device and then approved, shown on the shield only while that vow is blocking. The shield also says which day of the vow it is, without the vow's name.
- **Milestones** (days 1, 7, 14, 30, 60, 90, 180 and 365, as far as the vow goes) and a **private journal** on each vow's page.
- **Change history**: the native engine records every request and what became of it (applied, waiting, cancelled, applied after the wait, dropped, activation), the latest 200, shown in Settings and, per vow, on its page. Read-only over the bridge.
- Shared vectors for vows (20 cases) and vow cases in the strict-mode, validation, evaluation, planner and simulation vectors.
- Device scenarios 29 to 35 in [docs/acceptance-tests.md](docs/acceptance-tests.md).

#### Changed

- Shields are evaluated on calendar days, so that a vow's schedules count only within its period. For schedules outside any vow every answer is the same as before.
- A change that weakens protection waits for the longest delay among the owners it weakens: the policy's own rules for schedules outside any vow, each vow's own for that vow. Removing protection is judged per owner, so moving a schedule from a strict vow to a gentler one is not a way around the delay.
- Restoring a configuration from the app's own copy brings its vows back as they were.
- The policy file is at schema version 3 (vows); version 2 files are read unchanged. The Flutter database is at schema version 3 and upgrades in place.
- Approved shield messages can belong to a vow; messages saved by earlier versions are read as messages for any time.
- The Schedule tab names the vow a schedule belongs to, and opens a vow's schedules from the vow.
- The diagnostics file gives the number of vows by state and the number of history entries, never names or reasons.

#### Fixed

- Whether a vow had finished would have been read from the device clock alone, so moving the date forward could have ended and deleted a vow at once. Vow decisions now use the earliest believable day (found by the automated security review of the first native commit, before anything shipped).
- A vow far in the future could have made the engine and the monitor extension allocate without bound. Vows now start at most a year ahead and every calendar search is capped.
- The schedule editor rebuilt a schedule without its vow, so saving a vow's schedule from the Schedule tab would have moved it out of the vow.

### Phase 1: reliability

#### Added

- **Blocked lists.** Besides the main list there can be up to eight named lists, and each schedule blocks one of them. Schedule → Blocked lists creates, fills, renames and deletes them; the schedule editor chooses between them. Each list has its own system shield store.
- **Protection health** (VowGuard), reached from Home. One report that keeps apart what the plan intends, what ScrollVow's own settings read back, and whether iOS has been seen to draw a shield, with a remedy for every finding the app can act on. See [docs/protection-integrity.md](docs/protection-integrity.md).
- **Preview of the next seven days**, on the Schedule tab and, for an unsaved edit, in the schedule editor. Worked out by the rules that enforce, and labelled as expected behaviour.
- The shield extension records when iOS last asked it to draw a shield, and how often. Nothing about which app.
- A count of schedule boundaries at which the background check was not seen to run.
- Device scenarios 21 to 28 in [docs/acceptance-tests.md](docs/acceptance-tests.md).
- Shared vectors for the simulator (21 cases) and the integrity monitor (40 cases); list cases added to the strict-mode, validation and evaluation vectors.

#### Changed

- Home says **Active** where it said "Protected", and is green only for a stretch in which iOS has been seen to draw a shield.
- A change that reduces protection is now judged per list: the same hours on a list with less on it do not stand in for the hours that were removed.
- Taking items off a list waits only when a schedule that is switched on uses the list.
- Shield stores are named after list slots (`scrollvow.list.0` to `scrollvow.list.8`). The earlier one-per-kind stores are cleared on the first run.
- The policy file is at schema version 2 (blocked lists); version 1 files are read as they are. The Flutter database is at schema version 2 and upgrades in place.
- The status the app shows is worked out in the tested core, not next to UIKit.
- The diagnostics file lists blocked lists by slot and size, never by name, and includes how many shields were drawn and how many boundaries were missed.

#### Fixed

- A policy change could be built on a copy of the policy read before a wait (authorization, the PIN check, Apple's picker) and overwrite a change made in between. Changes now decide and save without waiting in between.
- If the policy file, its backup and the run-time state file were all missing, the engine took the phone for a fresh install and cleared every shield store, even one that was shielding. It now looks at the stores first and leaves them alone.
- A failure to save the policy is reported and no longer ignored.

### Phase 0: audit and planning

#### Added

- [ROADMAP.md](ROADMAP.md): the six-phase plan, the audit of the existing code and the risk register.
- [COMPETITOR_ANALYSIS.md](COMPETITOR_ANALYSIS.md): eight products, what they leave undone, and what ScrollVow does about it.
- [docs/feature-matrix.md](docs/feature-matrix.md): every planned feature against the repository and against Apple's documentation.
- This changelog.

#### Changed

- CI also runs on pushes to `feature/**` branches.

## Before the changelog

Work up to commit `93a0b3b` (29 November 2026), summarised:

- The first implementation: Flutter interface, Swift protection engine, four extensions, schedules of five kinds, strict mode with a delayed change queue, a partner PIN, optional on-device AI, an insights tab, and the documentation set.
- Three implementations of the schedule and strict-mode rules (Swift, Dart, Python) held together by shared test vectors.
- CI on Ubuntu, Windows and macOS: static checks, formatting, analysis, 346 Dart tests, 133 Swift tests, an unsigned iOS build with bundle verification, and an integration test on an iOS simulator.
- A deadline, evidence collection and a single retry for the simulator job after one run hung.
