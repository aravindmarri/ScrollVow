# ScrollVow overnight release report — 15/16 December 2026

## 1. Executive summary

**Release status: LEVEL 1, code ready.** The release candidate builds and every automated check passes. Nothing has been signed, uploaded or installed yet.

**Can ScrollVow be installed from TestFlight now? No.** Two things block it, and only the owner can do them:

1. **Signing credentials.** The `ios-signing` GitHub environment has no secrets yet. A `status` run at 04:23 UTC reported all five values missing.
2. **Family Controls (Distribution).** Apple has to approve it for each of the five Screen Time bundle identifiers, and only the Account Holder can request it. The identifiers have to be registered first. Apple publishes no turnaround time, so expect days rather than hours.

Everything that could be done without those is done. The signing pipeline was rewritten so that it verifies the real signatures before anything is uploaded. After the owner's setup, each later step is a single workflow run.

## 2. Commits

| | |
| --- | --- |
| Starting commit | `82b48aa` (main, the merge of PR #3) |
| Release branch | `release/scrollvow-testflight` |
| Pull request | See the PR opened from the release branch to `main` |

## 3. Branch audit

`feature/scrollvow-next-generation` and `claude/project-thread-uyudyf` have no commits that are missing from `main`: PRs #2 and #3 merged everything. No other pull requests were open, so the release branch starts from `main` with nothing to integrate.

## 4. Changes made tonight

| Change | Why |
| --- | --- |
| Rewrote `.github/workflows/ios-signed.yml` with three actions: `status`, `development` and `app-store-connect` | The earlier version had never run and could not check the distribution signature or Apple's processing |
| `tool/ci/asc.py`, an App Store Connect API client that uses only the standard library and signs its JWT with `openssl` | It reports registered identifiers and capabilities, the app record, builds and beta groups. It also picks the next build number, waits for processing and adds builds to internal groups. Nothing is installed from a package index on the signing runner |
| `tool/ci/verify_signed_app.sh` | It checks all six bundles: the bundle ID, `codesign --verify`, the entitlements in the signature and the entitlements the embedded profile allows (Family Controls, App Group, NFC), the team, the profile's expiry and its kind (development or distribution), and `get-task-allow` in distribution builds. It runs on the archive, and again on the App Store export before any upload |
| Signing runs only from `main` or `release/*`, one at a time, and never from a pull request | Code from a pull request must never reach the signing secrets |
| The signed `.ipa` artifact was removed | The repository is public, and a signed `.ipa` embeds its provisioning profile |
| NFC entitlement changed from `NDEF` to `TAG` | App Store Connect rejects `NDEF` with ITMS-90778. `NFCNDEFReaderSession` works under `TAG` |
| Version changed from `0.1.0+1` to `1.0.0+1` | This is the first beta |
| CI also runs on pushes to `release/**` | So that the release branch is tested |
| Docs updated: `docs/ios-signing.md`, `docs/family-controls-entitlement.md`, `DEVELOPMENT_STATUS.md` | They no longer claim there is no Apple account, and they describe the new workflow |

## 5. Security and privacy checks (targeted, not a full re-audit)

| Area | Finding |
| --- | --- |
| Network | The app's Swift and Dart sources contain no network client. The offline guard passes, with 10 direct dependencies |
| Privacy manifest | No tracking and no collected data. It declares File timestamp (C617.1) and System boot time (35F9.1), which matches `ConservativeClock`'s use of `CLOCK_MONOTONIC_RAW`. No UserDefaults use was found |
| Persistence | Shared state is written with `.atomic` and `completeFileProtectionUntilFirstUserAuthentication`. Backups are written with `.completeFileProtection` |
| Logging | Messages are sanitized before os_log. The diagnostics export file is deleted after sharing |
| Cryptography | All of it comes from the operating system: CryptoKit AES-256-GCM for backups, HMAC-SHA1 TOTP for partner codes, SHA-256, CommonCrypto PBKDF2 and the Keychain |
| Signing pipeline | No secrets are echoed, and the key file is removed with `always()`. Logs print identifiers only, with no device lists or tester emails |

No critical or high-severity issue was found in the areas checked. The Vow Engine lifecycle, UI polish and every feature listed in the brief (VowGuard, VowSense, VowPartner, VowKey, VowReset, FutureMe, LifeSync, Policy Simulator) were **not re-audited tonight**. They rely on the existing test suites and on the earlier phase reports in `docs/security-review.md` and `docs/acceptance-tests.md`.

## 6. Automated test results (CI run on `6f76c26`)

Run: https://github.com/aravindmarri/ScrollVow/actions/runs/49717794385

| Check | Result |
| --- | --- |
| Dart formatting | PASS |
| Structure, bridge consistency (48 methods), behaviour vectors, project file, offline guard | PASS |
| Dart analysis and tests, ubuntu-latest | PASS (939 tests) |
| Dart analysis and tests, windows-latest | PASS |
| Swift core (`swift test`) | PASS (279 tests, 0 failures) |
| iOS app, unsigned Release build + bundle structure check (`1.0.0 (1)`) | PASS |
| Flutter UI on an iOS simulator (simulated engine) | PASS |
| Signed archive and signature verification | BLOCKED: no signing credentials yet |
| Real Screen Time blocking | BLOCKED BY PHYSICAL DEVICE |

A passing simulator run uses the simulated engine. It does not show that iOS applies a shield.

## 7. Apple capability status per target

Suggested `SV_BUNDLE_ID`: `com.aravindmarri.scrollvow`. Use another prefix if TallySeam uses one.

| Target | Identifier | Capabilities | Registered | Distribution requested | Distribution granted | Profile |
| --- | --- | --- | --- | --- | --- | --- |
| App | `<id>` | Family Controls, App Groups, NFC Tag Reading | No | No | No | No |
| Device Activity Monitor | `<id>.MonitorExtension` | Family Controls, App Groups | No | No | No | No |
| Shield Configuration | `<id>.ShieldConfigurationExtension` | Family Controls, App Groups | No | No | No | No |
| Shield Action | `<id>.ShieldActionExtension` | Family Controls, App Groups | No | No | No | No |
| Device Activity Report | `<id>.ReportExtension` | Family Controls | No | No | No | No |
| Widgets | `<id>.WidgetExtension` | App Groups only | No | not needed | not needed | No |

"No" in the Registered column means no credential was available to check. The first `development` run registers these identifiers automatically.

## 8. Signing, upload, TestFlight

| | |
| --- | --- |
| Signed build | NOT EXECUTED, no credentials |
| App Store Connect upload | NOT EXECUTED |
| Apple processing | NOT EXECUTED |
| Internal testers | NOT EXECUTED |
| Version / build | 1.0.0. The build number is chosen automatically at upload (the next free one) |

## 9. What the owner needs to do, in order

1. **Signing environment (5 min).** In GitHub, go to Settings → Environments → New environment `ios-signing`. Add the secrets `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_PRIVATE_KEY_BASE64`, and the **variable** `SV_BUNDLE_ID`. The API key is a Team Key with the **Admin** role. `docs/ios-signing.md` has the steps, including the PowerShell line that encodes the key.
2. **A registered iPhone.** Developer portal → Devices. Your TallySeam iPhone is probably already registered; Apple won't create the development profiles without one.
3. **Run the workflow** (or ask Claude to): Actions → *iOS signed build (manual)* → `development` on `release/scrollvow-testflight`. This registers the six identifiers and verifies the signatures.
4. **Family Controls (Distribution), Account Holder only.** File one request per identifier (5) at https://developer.apple.com/contact/request/family-controls-distribution. Text to use, which matches the code:

   > ScrollVow is a free, open-source (MIT) self-control app. The device owner voluntarily restricts their own access to apps and websites they choose, on schedules they set. It requests only individual authorization (`AuthorizationCenter.requestAuthorization(for: .individual)`), never child authorization. It uses FamilyActivityPicker and stores only the opaque tokens it returns. It uses FamilyControls, ManagedSettings and DeviceActivity, with a Device Activity Monitor, Shield Configuration, Shield Action and Device Activity Report extension. It has no accounts, servers, analytics or advertising, makes no network connections, and its privacy manifest declares no collected data. The owner can revoke access at any time in Settings → Screen Time.

5. **App Store Connect app record.** Go to My Apps → + → New App: iOS, name ScrollVow, the bundle ID from step 3, any unique SKU (for example `scrollvow-ios`). Then create an internal TestFlight group and add yourself. Apple's API can't do this step.
6. **Export compliance (your decision).** The app declares `ITSAppUsesNonExemptEncryption = false` because all of its cryptography is provided by iOS and it makes no network connections. Confirm that you accept that reading.
7. Once Apple approves step 4, run `app-store-connect` with `upload` on. The workflow verifies the signatures, uploads, waits for processing and adds the build to the internal group.

## 10. Physical device checklist (Level 5, not started)

Onboarding · Screen Time authorization · selecting apps · creating a Vow · the selected app is actually shielded · scheduled protection starts and ends on time · Strict Mode refuses early removal · VowGuard health and missed-callback reporting · VowPartner TOTP approval · VowKey NFC and QR enrolment and unlock, plus the recovery path · reboot during an active Vow · revoking authorization in Settings and the app's recovery guidance · airplane mode throughout · the minimum iOS version (17.0).

## 11. Known limitations

- Shields can't be verified on a simulator.
- `denyAppRemoval` under individual authorization is unverified.
- Widgets and the Live Activity have never run on a device.
- The Watch app is deferred.

## 12. Recommended next priorities

1. Steps 1 to 4 above, today. The Family Controls approval is the longest wait.
2. While Apple reviews it, run development-signed tests on your own iPhone through Xcode on a Mac, if one is available. A Windows machine can't install a development build without one.
3. After approval: upload, then work through the physical device checklist from TestFlight.
