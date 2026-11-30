# Changelog

Notable changes to ScrollVow. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). No version has been released: the app has never been signed or run on an iPhone, and nothing here has been observed on a device ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)).

Entries say what changed in the code. Whether a change has been compiled, tested or seen working is recorded in the status document, not here.

## Unreleased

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
