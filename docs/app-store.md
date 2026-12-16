# App Store and TestFlight preparation

What has to be true, and what has to be done, before ScrollVow can reach testers and then the App Store. Written on 13 December 2026. Apple's requirements change; check each item against App Store Connect at the time.

## Blockers, in order

1. **A paid Apple Developer Program membership.** Nothing below is possible without it. A free Apple ID cannot use the Family Controls capability.
2. **The Family Controls (Distribution) entitlement**, requested from Apple for each of the five bundle identifiers: the app, the shield configuration, the shield action, the device activity monitor and the device activity report extensions. The widget extension needs only the App Group. Development builds can use the development entitlement; TestFlight and the App Store need the distribution one. See [family-controls-entitlement.md](family-controls-entitlement.md).
3. **A signed build run on an iPhone** against scenarios 1 to 54 in [acceptance-tests.md](acceptance-tests.md), at least 1 to 3 first. See [ios-signing.md](ios-signing.md).

## App Store Connect record

| Field | Proposed value | Notes |
| --- | --- | --- |
| Name | ScrollVow | Check availability |
| Subtitle | Keep the promise you made to yourself | Under 30 characters |
| Category | Productivity (primary), Health & Fitness (secondary) | |
| Price | Free, no in-app purchases | |
| Age rating | 4+ | No user-generated content shared with others, no web access of its own |
| Privacy policy URL | The repository's `PRIVACY.md` | Must be a public URL |
| Support URL | The repository's issues page | |

## App Privacy ("nutrition label")

**Data Not Collected.** ScrollVow has no server and sends nothing; the two exports (diagnostics and backups) go only where the user sends them through the share sheet, which Apple does not count as collection by the developer. The offline guard in CI keeps this true.

## Export compliance

ScrollVow uses encryption: AES-GCM and PBKDF2 for backups, HMAC for partner codes and SHA-256 digests for VowKeys, all through Apple's CryptoKit and CommonCrypto, and only to protect the user's own data on the device. That is very likely exempt. Answer App Store Connect's export compliance questions when uploading; once the answer is settled, set `ITSAppUsesNonExemptEncryption` in `ios/Runner/Info.plist` to match, so that it is not asked again for every build. It is deliberately not set yet.

## Notes for App Review

- No account or sign-in; nothing to set up on a server.
- Screen Time access is requested for the individual (`.individual`), for self-control, not parental control.
- How to see it work: open the app, allow Screen Time access, choose an app such as Safari, keep the default office hours, tick the confirmation and activate; open the chosen app during the hours to see the shield. Or run the Shortcuts action "Start a focus session" with 5 minutes.
- Camera and NFC are used only to scan the user's own VowKey tags and codes, and only when the user taps Scan.
- Apple Intelligence features are optional, off by default and on-device only.

## Screenshots

Take them from a signed build on a device or the simulator at the sizes App Store Connect asks for. Suggested set: Home with the Today strip; the weekly preview; a vow; the shield; Partner codes; Back up. The shield can only be captured on a device.

## TestFlight

1. Archive a signed release build with the distribution entitlement; upload with Xcode or `xcodebuild -exportArchive`.
2. Internal testing (up to 100 people on the team) needs no review.
3. External testing needs Beta App Review; reuse the review notes above.
4. Ask testers to run scenarios 1 to 3 and report through the repository's issues.

## Before submitting

Work through [release-checklist.md](release-checklist.md).
