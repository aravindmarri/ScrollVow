# iOS signing and provisioning

ScrollVow blocks nothing unless it is signed with the right entitlements. This page explains what those are and how to produce a build that can actually be installed.

> **Status (16 December 2026):** the project owner has an Apple Developer Program membership and App Store Connect access. The signing workflow below was rewritten for the TestFlight release on branch `release/scrollvow-testflight`; its `status` action has run, and the signing actions wait for the `ios-signing` environment to be configured. What has and has not been verified is recorded in [OVERNIGHT_RELEASE_REPORT.md](../OVERNIGHT_RELEASE_REPORT.md).

## Three kinds of build

Keep these apart. Only the third tells you whether ScrollVow works.

| Build | How it is made | What it proves |
| --- | --- | --- |
| **Unsigned** | `flutter build ios --no-codesign`, or the CI artifact `ScrollVow-UNSIGNED-not-installable` | The code compiles and the bundle is assembled correctly. Carries no entitlements. Cannot be installed |
| **Signed, installable** | Xcode, or `.github/workflows/ios-signed.yml`, with your team and profiles | iOS will install and launch it, and the entitlements are present in the signature |
| **Verified on a device** | A signed build, run through [acceptance-tests.md](acceptance-tests.md) on a physical iPhone | Blocking really happens |

## What you need

- **Apple Developer Program membership** (paid). Apple's capability table offers "Family Controls (development)" to programme members only; it is not available to free Apple accounts or to the Enterprise programme.
- **An iPhone on iOS 17 or later**, registered in your account, with Developer Mode switched on (Settings → Privacy & Security → Developer Mode) for development builds.
- **A Mac with Xcode 26**, or a GitHub repository whose macOS runners do the signing for you.
- For TestFlight or the App Store: **Apple's approval of the Family Controls distribution entitlement** for all five bundle identifiers. See [family-controls-entitlement.md](family-controls-entitlement.md).

## Identifiers

Everything derives from one build setting, `SV_BUNDLE_ID`. With `SV_BUNDLE_ID = com.example.scrollvow`:

| Target | Bundle identifier | Family Controls | App Group |
| --- | --- | :-: | :-: |
| Runner (the app) | `com.example.scrollvow` | Yes | Yes |
| SVMonitorExtension | `com.example.scrollvow.MonitorExtension` | Yes | Yes |
| SVShieldConfigurationExtension | `com.example.scrollvow.ShieldConfigurationExtension` | Yes | Yes |
| SVShieldActionExtension | `com.example.scrollvow.ShieldActionExtension` | Yes | Yes |
| SVReportExtension | `com.example.scrollvow.ReportExtension` | Yes | No |
| SVWidgetExtension | `com.example.scrollvow.WidgetExtension` | No | Yes |

App Group: `group.com.example.scrollvow` (`SV_APP_GROUP`, derived as `group.$(SV_BUNDLE_ID)`).

The app target alone also carries **NFC Tag Reading** (`com.apple.developer.nfc.readersession.formats` = `NDEF`), for VowKey tags; enable that capability on the app identifier too. No other capability is used. In particular there is no push notification entitlement (reminders are local), no iCloud, no Keychain sharing (only the app reads the PIN record), no associated domains and no network extension.

The entitlement files are `ios/Runner/Runner.entitlements` and one `.entitlements` file in each extension folder. The App Group identifier also travels to the code through the `SVAppGroupIdentifier` key in every Info.plist.

## Set your identity

Create `ios/Config/Local.xcconfig`. It is ignored by git; never commit it.

```text
SV_BUNDLE_ID = com.yourname.scrollvow
SV_DEVELOPMENT_TEAM = ABCDE12345
```

`SV_DEVELOPMENT_TEAM` is the ten-character Team ID from the Membership page of your developer account. All five targets use automatic signing with that team.

## Option A — a Mac with Xcode

1. `bash tool/bootstrap.sh`
2. `flutter build ios --config-only` so that Flutter writes its generated build settings.
3. Open `ios/Runner.xcworkspace` in Xcode and sign in to your account (Settings → Accounts).
4. For each of the five targets, open **Signing & Capabilities** and check that the team is yours, that **Family Controls** is listed, and (except for SVReportExtension) that **App Groups** lists `group.<your bundle id>`. With automatic signing, Xcode registers the identifiers, creates the App Group and creates development profiles as needed.
5. Connect the iPhone, select it as the run destination and run. Use a **Release** or **Profile** configuration for anything you intend to judge: debug builds of Flutter apps need the debugger attached to start.

Do not let Xcode's edits to `project.pbxproj` linger: that file is generated. If you had to change a build setting to make signing work, port the change into `tool/xcodeproj/generate.py` and regenerate.

## Option B — GitHub Actions, no Mac

`.github/workflows/ios-signed.yml` signs on a GitHub macOS runner with an App Store Connect API key and Xcode's automatic signing. It is started by hand, only from `main` or a `release/*` branch, and never by a push or a pull request, so code from a pull request never sees the signing secrets.

One-time setup:

1. App Store Connect → Users and Access → Integrations → **Team Keys**: create a key with the **Admin** role. Xcode's cloud-managed automatic signing needs it to register identifiers and create certificates and profiles. Download the `.p8` once.
2. GitHub → Settings → **Environments** → New environment `ios-signing`. A required reviewer makes every run wait for approval; leave it out if runs must proceed unattended. Restricting deployment branches to `main` and `release/*` is a good second guard.
3. Add to that environment (not to the repository's secrets):

   | Kind | Name | Value |
   | --- | --- | --- |
   | Secret | `APPLE_TEAM_ID` | Your Team ID (Membership details) |
   | Secret | `ASC_KEY_ID` | The API key's Key ID |
   | Secret | `ASC_ISSUER_ID` | The Issuer ID shown above the key list |
   | Secret | `ASC_PRIVATE_KEY_BASE64` | The `.p8` file, Base64-encoded on one line |
   | Variable | `SV_BUNDLE_ID` | Your bundle identifier, for example `com.yourname.scrollvow` |

   To encode the key in PowerShell:

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXXXXXXXX.p8")) | Set-Clipboard
   ```

Running it: Actions → **iOS signed build (manual)** → Run workflow, on `main` or a `release/*` branch.

| `action` | What it does | Needs |
| --- | --- | --- |
| `status` | Read-only report from the App Store Connect API: which of the six bundle identifiers are registered and with which capabilities, the app record, recent builds with their processing state, and beta groups. Runs on Linux in under a minute | The environment |
| `development` | Archives with development signing. The first run registers the six App IDs, the App Group and development profiles. Then `tool/ci/verify_signed_app.sh` checks every bundle's signature and embedded profile | At least one iPhone registered in the team (Apple will not create a development profile without one) |
| `app-store-connect` | As above, then exports for App Store Connect and verifies the **distribution** signature of every bundle. With `upload`, it then uploads, waits for Apple's processing and adds the build to internal TestFlight groups | Family Controls (Distribution) approved for the five Screen Time identifiers, and the app record created |

`build_number` may be left empty: the workflow then asks App Store Connect for the highest uploaded build number and uses the next one.

The verification refuses a build in which any of the five Screen Time bundles lacks the Family Controls entitlement, in its signature or in its provisioning profile; in which a bundle that shares state lacks the App Group; in which the app lacks NFC tag reading; or whose profiles belong to another team, have expired, or are of the wrong kind. Such a build installs and launches perfectly well — and blocks nothing. A missing distribution approval surfaces exactly here, with an error naming the identifier.

Nothing signed is kept as an artifact: this is a public repository, and a signed `.ipa` embeds its provisioning profile. Logs print identifiers and entitlement names only.

## Checking a signed build yourself

On a Mac, for the app and each `.appex` inside it:

```sh
codesign -d --entitlements - --xml Runner.app | plutil -p -
```

You should see `com.apple.developer.family-controls` set to true everywhere, and `com.apple.security.application-groups` containing your group for the app and three of the extensions.

On the phone, the app tells you when signing is wrong:

| What you see | Likely cause |
| --- | --- |
| Onboarding says the build was signed without the Family Controls entitlement and offers no retry | The app's provisioning profile lacks the capability |
| The dashboard reports a configuration error mentioning shared storage (`app_group_unavailable`) | The App Group is missing from the app's entitlements, or its identifier does not match `SVAppGroupIdentifier` |
| Access is granted and the picker works, but nothing is ever shielded | An extension is missing the entitlement or the App Group, or was not embedded. Run `tool/ci/verify_app_bundle.sh` on the `.app` |
| The shield appears with iOS's default wording instead of ScrollVow's | The shield configuration extension is not running: check its entitlement and embedding |

The first row relies on recognising a particular system error and is itself unverified.

## TestFlight

1. Obtain the distribution entitlement ([family-controls-entitlement.md](family-controls-entitlement.md)).
2. Create the app record in App Store Connect with your bundle identifier.
3. Run the signing workflow with `action = app-store-connect` and `upload = true`, or archive in Xcode and upload from the Organizer.
4. Export compliance: the app declares `ITSAppUsesNonExemptEncryption = false`. All of its cryptography comes from the operating system: CryptoKit (AES-256-GCM for encrypted backup files, HMAC for partner codes, SHA-256 fingerprints), CommonCrypto PBKDF2 and the Keychain. It makes no network connections at all. Apple treats encryption that is limited to what the operating system provides as exempt. That is the project's reading, not legal advice; whoever distributes a build is responsible for the answer.
5. Add testers and install through the TestFlight app.

Before any wider release, work through [release-checklist.md](release-checklist.md).

## What never goes into git

`.gitignore` blocks them, and CI fails if they appear:

- `ios/Config/Local.xcconfig`
- certificates and keys: `*.p12`, `*.cer`, `*.p8`, keychains
- provisioning profiles: `*.mobileprovision`, `*.provisionprofile`

If one is ever committed, treat it as compromised: revoke the certificate or key in the developer portal, then remove it from history.
