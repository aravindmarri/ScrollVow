# Changelog

Notable changes to ScrollVow. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). No version has been released: the app has never been signed or run on an iPhone, and nothing here has been observed on a device ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)).

Entries say what changed in the code. Whether a change has been compiled, tested or seen working is recorded in the status document, not here.

## Unreleased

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
