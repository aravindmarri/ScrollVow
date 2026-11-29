# Security policy

ScrollVow's security goal is narrow and a little unusual. It holds no account, talks to no server and stores little of value to a thief. What it has to protect is a **commitment**: the owner of the phone asked it not to let protection be weakened on impulse. A flaw that lets that happen is the kind of vulnerability this project cares about most.

The reasoning behind the design, and the limits iOS places on it, are in [docs/threat-model.md](docs/threat-model.md).

## Supported versions

The project is pre-release and has not yet been built or run on a device ([DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md)). Only the latest state of the default branch is supported. There are no released versions to patch.

## Reporting a vulnerability

**Please do not open a public issue for a security problem.**

Use GitHub's private vulnerability reporting on this repository: the **Security** tab, then **Report a vulnerability**. That creates a report only the maintainers can see.

If that option is not available on the copy of the repository you are looking at, open an ordinary issue that says only that you have a security report and would like a private channel — no details — and a maintainer will arrange one.

Helpful things to include:

- what an affected person could lose (protection, privacy, data);
- the steps, and what you expected instead;
- the ScrollVow version or commit, the iPhone model and iOS version, and how the build was signed;
- whether you have observed it on a device or are reasoning from the code. Both are welcome; say which.

This is a volunteer project and cannot promise response times. Reports will be read, acknowledged and handled on a best-effort basis, and you will be credited in the fix unless you prefer otherwise. Please give the project reasonable time to fix a problem before describing it publicly.

## What counts

In scope:

- **Reducing protection without the delay.** Any sequence of actions in the app, or calls across the Dart–Swift bridge, that removes or weakens a shield, a schedule, the selection, strict mode, the change delay or the removal guard sooner than the strict-mode rules allow.
- **Skipping or defeating the partner PIN**, including flaws in how it is derived, stored, compared or rate limited, and anything that causes it to be written to disk, a log or a diagnostics export in recoverable form.
- **The clock.** A way to make a pending change come due early, or a window end early, that the conservative-clock logic is meant to prevent. (One gap is known and documented; see below.)
- **Data leaving the device.** Any network request made by the app or its extensions, and any path by which schedules, selection tokens, history, typed text or model output leave the device without the user explicitly sharing them.
- **Sensitive data in logs or exports**: PINs, tokens, schedule names or times, user-typed text, model prompts or responses.
- **Failing open.** A state in which unreadable or inconsistent configuration causes shields to be cleared, or in which the app reports "protected" when it is not.
- **AI acting on protection.** Any way for model output to change the policy, the selection or a setting without an explicit user confirmation that goes through the strict-mode rules.
- **A shipped build using the simulated engine**, or presenting it as real protection.
- **The build and release pipeline**: a workflow that could expose signing credentials, run untrusted code with access to secrets, or publish something that was not reviewed.

## What does not count

These are limits of the platform or deliberate design decisions. They are documented, and the app tells users about them. Reports are still welcome if you find the documentation wrong or incomplete.

- The owner of the iPhone turning off ScrollVow's Screen Time access in the Settings app, or deleting the app. iOS guarantees the owner this control under individual authorization, and no public API lets an app prevent it.
- Changing the device clock **across a restart**. The monotonic reference is lost at boot, so a forward clock change cannot be told apart from the phone having been switched off. Pending changes still require real uptime.
- Anything requiring a jailbroken or otherwise compromised device, a modified build of the app, forensic access to the file system, or a debugger.
- Reaching blocked content through a domain or browser that was not selected, or through an app that was not selected.
- Someone who knows the device passcode and has the unlocked phone waiting out the forgotten-PIN recovery period. The delay is the control; it is not meant to be a lock.
- The strength of a four-digit PIN in the abstract. The Keychain and the attempt limiter are the control; reports about the limiter itself are in scope.

## How the project protects itself

- **No network code.** `tool/check/offline_guard.py` fails CI if networking APIs, URLs, tracker or back-end SDKs, or network-related Info.plist keys appear, checking the fully resolved runtime dependency graph.
- **A narrow bridge.** The Flutter layer can request changes; it cannot apply them. A test reads the bridge definition and fails if a method that clears shields or overwrites the policy, or any token type, is added.
- **One writer.** Only the app process writes the policy, always through the strict-mode engine. Extensions read it. Files are checksummed, written atomically, kept with a backup, protected at rest and excluded from backups.
- **The PIN is never stored.** A PBKDF2-HMAC-SHA256 derivation (600,000 iterations, random salt) is kept in the Keychain for this device only; comparison is constant-time; failures are rate limited using a clock the user cannot set.
- **No secrets in the repository.** Signing material and per-developer configuration are ignored by git, and CI fails if any is committed. The signing workflow runs only when started by hand, reads its credentials from a protected environment, and removes them from the runner afterwards.
- **Pinned automation.** Third-party GitHub Actions are pinned to commit hashes. Workflows request read-only repository permissions.

None of this has yet been exercised on a real device or audited by anyone other than its author. Treat it as a description of intent, and tell us where it falls short.
