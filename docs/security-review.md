# Security and performance review (Phase 6)

Made on 13 December 2026 on `claude/project-thread-uyudyf`, by reading the code added in Phases 3 to 6 and re-checking the findings of the audit in [ROADMAP.md](../ROADMAP.md). Nothing here was observed on a device: there is no signed build.

## What was checked

| Area | What was looked at | Result |
| --- | --- | --- |
| Secrets at rest | Partner PIN, partner-code secret, VowKey digests | Keychain only, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: not in backups, not migrated to another phone, cleared on the first launch after a reinstall |
| Secrets in transit | The bridge | The PIN, a partner code and a backup passphrase cross the Pigeon bridge in memory, as before. The partner secret never does: it is made, shown and stored natively |
| Secrets in logs | Dart `AppLogger` calls, Swift `log(…)` calls, the diagnostics exporter | No PIN, code, passphrase, secret, reason, vow name or message is logged. Only events ("accountability PIN set", "restored") and counts |
| Files at rest | App Group state files | Written atomically with `completeFileProtectionUntilFirstUserAuthentication`; excluded from backups |
| Backup files | `BackupSeal` | AES-256-GCM with associated data naming the format; key from PBKDF2-HMAC-SHA256, 600,000 rounds, 16-byte random salt. A changed file and a wrong passphrase both fail the same way. Files over 2 MB and round counts outside 100,000 to 2,000,000 are refused before any work. The share sheet's temporary copy is written with complete file protection and deleted when the sheet closes |
| Restore | `RestoreScreen`, activation | Offered only before activation, so it cannot replace a stricter running configuration. It goes through the same activation checks as onboarding (Screen Time access, a chosen main list, validation) |
| Partner codes | `PartnerCode`, `PinVault` | Constant-time comparison; ±1 step; a step is accepted once (`lastCounter`); the vault's rate limiting applies; RFC 6238 vectors in the tests |
| Shortcuts | `ScrollVowShortcuts.swift` | Two intents: one adds protection through `AppEngine.submit` like the app, one reads. No intent can weaken anything |
| Dependencies | `pubspec.lock` | 10 direct runtime dependencies, exact versions. The new CI step fails on advisories, retractions and discontinued packages; on 13 December 2026 it found none among 98 packages. Nothing new was added in Phases 4 to 6 |
| Network | Offline guard | 0 problems over sources, Info.plist files and the resolved dependency graph |

## Findings

| # | Finding | Severity | State |
| --- | --- | --- | --- |
| R1 | A partner-code secret can be copied by whoever sets it up, since setup shows it on the owner's phone | Design limit | Documented ([known-limitations.md](known-limitations.md#vowpartner-codes)); every check is in the approval history |
| R2 | A weak backup passphrase can be guessed offline by someone who has the file | Low | Eight characters minimum; PBKDF2 slows guessing. A strength meter was not added |
| R3 | Repeated "Start a focus session" runs can fill the policy's vow and monitoring limits for the rest of a day | Low | Each run only adds protection; the engine refuses further runs with its message. Finished sessions are cleared before a new one |
| R4 | Writes of the run-time state and settings files report failure only through return values that callers do not check (audit A6) | Low | Still open. None of them can lift a shield: the reconciler re-evaluates from the policy file |
| R5 | `WeekCoverage` rebuilds a 10,080-entry array per schedule per evaluation (audit A10) | Low | Still open: to be measured on a device first; the extension's memory limit is the concern |
| R6 | The real bridge has never carried a call; the integration test uses the simulated engine (audit A8) | Medium | Still open; needs a signed build |

## Performance notes

- Home's Today strip asks the engine for a two-day simulation when the policy changes, not on every frame. The simulator already handles seven days for the preview.
- Key derivation for a backup (600,000 rounds) runs off the main thread, in a detached task, on both sealing and opening.
- Nothing new runs in the extensions, whose memory limits are the tightest.

## What this review could not do

Run anything on an iPhone, profile memory in the extensions, or try the share sheet, the Files picker, the Shortcuts actions or the NFC reader. Scenarios 43 to 54 in [acceptance-tests.md](acceptance-tests.md) cover them and wait for a signed build.
