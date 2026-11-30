# Release checklist

A release of ScrollVow is a promise to people who are trusting it with their self-control. Nothing ships on the strength of "it should work".

**Current state: no release has been prepared, so nothing here is ticked.** Section 1 is what CI checks on every push; [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md) records how the latest runs went. Everything from section 2 onward needs a signed build on an iPhone, which does not exist yet. Tick an item only when it has actually been done for the build being released, and note where the evidence is (a CI run, a filled-in acceptance record).

Publishing — pushing a tag, uploading to TestFlight, submitting to the App Store, creating a GitHub release — is always a deliberate, manual step taken by a maintainer. No workflow in this repository does it automatically.

## 1. The build is real

- [ ] `tool/bootstrap` succeeds from a clean checkout; `pubspec.lock` is committed.
- [ ] `dart format` reports no changes; `flutter analyze --no-fatal-infos` is clean.
- [ ] `flutter test` passes on Windows and Linux.
- [ ] `swift test --package-path ios/Shared` passes.
- [ ] `flutter build ios --release --no-codesign` succeeds and `tool/ci/verify_app_bundle.sh` passes: four extensions embedded, correct extension points, FoundationModels weak-linked.
- [ ] The integration test passes on an iOS simulator.
- [ ] All CI jobs are green on the commit being released.
- [ ] The Python checks pass: structure, shared vectors, Xcode project up to date, offline guard over the resolved dependency graph.

## 2. It blocks

- [ ] A signed build carries the Family Controls entitlement on all five bundles and the App Group on four (the signing workflow checks this; so does `codesign -d --entitlements`).
- [ ] All twenty-eight scenarios in [acceptance-tests.md](acceptance-tests.md) have been run on a physical iPhone with this build, and the run record is filled in.
- [ ] Scenarios 1, 2, 3 and 5 — shields appear, and persist with the app closed and across a restart — pass without qualification. If any of them does not, there is no release.
- [ ] Every other scenario either passes or its actual behaviour is written into [known-limitations.md](known-limitations.md) and, where users are affected, into the in-app "What ScrollVow cannot do" screen.
- [ ] Tested on the oldest supported iOS (17) and the newest, and on at least one device without Apple Intelligence.
- [ ] The "Unverified behaviour" table in [known-limitations.md](known-limitations.md) has been updated from what was observed.

## 3. It keeps its promises

- [ ] There is no control anywhere in the app that removes or pauses protection during a window. Checked by hand, screen by screen.
- [ ] Every reduction listed in [threat-model.md](threat-model.md) was attempted on a device and was delayed.
- [ ] The partner PIN: wrong entries lock out; the lockout survives a restart; a correct PIN does not shorten a delay; forgotten-PIN recovery waits at least 72 hours.
- [ ] Clock and time-zone changes hold shields as documented; the known restart gap behaves as documented and no worse.
- [ ] With Screen Time access revoked, the app shows "Access needed" and never "Active".
- [ ] At the start of a window, before any blocked app has been opened, Home says "Active" and is not green; it turns green only after iOS has drawn a shield (scenario 24).
- [ ] The seven-day preview is headed "Expected, not observed" wherever it appears.
- [ ] With the policy files deliberately corrupted while a shield is up, the shield stays and recovery works.
- [ ] `bridge_surface_test.dart` passes and the Pigeon contract has been read once more for anything that could clear a shield or overwrite the policy.

## 4. It is private

- [ ] The offline guard passes, and the network activity of a full day's use on a device was observed: no connection from the app or its extensions.
- [ ] Everything works in aeroplane mode after onboarding.
- [ ] A diagnostics export from a real session was read line by line: no schedule names or times, no tokens, no PIN, no typed text, no model output.
- [ ] The system log was inspected for the same.
- [ ] The app's files are excluded from backup and have file protection set (checked on a device).
- [ ] The Keychain item is device-only and is cleared on a fresh install.
- [ ] `PrivacyInfo.xcprivacy` matches what the app does, in the app and in each extension that ships one. Required-reason API declarations have been checked against Apple's current list.
- [ ] [PRIVACY.md](../PRIVACY.md) and the in-app privacy screen say the same thing and are both still true.

## 5. Apple Intelligence stays optional

- [ ] On a supported device with the model present, all five features work offline.
- [ ] On an unsupported device and on iOS 17/18, the app launches, every AI entry point explains itself, and nothing else is affected.
- [ ] A suggested routine cannot reach the policy without the user accepting it, and an accepted suggestion that reduces protection is delayed.
- [ ] No Private Cloud Compute or remote model type appears in the binary (the offline guard checks the source; inspect the linked frameworks too).

## 6. It is usable by everyone

- [ ] VoiceOver through onboarding, the dashboard, schedule editing and settings: every control named, state changes announced.
- [ ] Largest Dynamic Type size: no clipped or overlapping text on the smallest supported screen.
- [ ] Light and dark appearance, Reduce Motion, Increase Contrast.
- [ ] Brand colours meet contrast requirements where they carry text (obsidian `#101114` / `#1C1E23`, copper `#C98B63`, sand `#EDE5DC`, slate `#96989F`).

## 7. Distribution

- [ ] Apple has approved the Family Controls distribution entitlement for the app and all four extensions ([family-controls-entitlement.md](family-controls-entitlement.md)).
- [ ] Version and build number are set (`pubspec.yaml`); the build number is higher than any uploaded before; all five bundles carry the same version.
- [ ] The app icon, launch screen, display name and bundle identifiers are final.
- [ ] App Store Connect: app record, privacy "nutrition label" (data not collected), age rating, export-compliance answer, support and privacy-policy links.
- [ ] The App Store description states the limits plainly: the owner can always revoke access; it is not a parental control; it cannot block parts of apps. No claim that blocking cannot be bypassed. No "time saved" claims.
- [ ] App Review notes explain individual authorization, the delayed-change design, and how a reviewer can see a shield quickly (create a schedule covering the present moment).
- [ ] A TestFlight build was installed from TestFlight — not from Xcode — and re-run through acceptance scenarios 1, 3 and 5, since distribution signing differs from development signing.

## 8. The repository

- [ ] No certificate, key, provisioning profile or `Local.xcconfig` is in the repository or its history (CI checks the tree).
- [ ] Third-party GitHub Actions are pinned to commit hashes; workflow permissions are read-only; the signing workflow's environment requires approval.
- [ ] [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md) reflects reality for this release: what is compiled, tested and device-verified, and on what.
- [ ] README, known limitations, threat model, recovery guide and acceptance record are current.
- [ ] `LICENSE` is present; third-party licences are reachable from the app (Settings → Open-source licences).
- [ ] A changelog entry describes what changed and, above all, anything that changes how protection behaves.

## 9. After release

- [ ] Install the released build on a clean device and complete onboarding.
- [ ] Watch for reports of shields not appearing or not lifting; those take priority over everything else.
- [ ] If a release weakens protection by mistake, say so publicly and promptly, and ship the fix before anything else.
