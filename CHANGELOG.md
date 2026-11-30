# Changelog

Notable changes to ScrollVow. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). No version has been released: the app has never been signed or run on an iPhone, and nothing here has been observed on a device ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)).

Entries say what changed in the code. Whether a change has been compiled, tested or seen working is recorded in the status document, not here.

## Unreleased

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
