# iOS signing and provisioning

ScrollVow blocks nothing unless it is signed with the right entitlements. This page explains what those are and how to produce a build that can actually be installed.

> **Nothing on this page has been carried out by the project.** No Apple developer account was available while ScrollVow was written. The identifiers, capabilities and build settings below are what the code and project file are configured for; the procedures are written from Apple's documentation. Please correct this page from experience.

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

`.github/workflows/ios-signed.yml` archives and exports a signed build on a macOS runner using an App Store Connect API key and Xcode's automatic signing. It is started by hand, never by a push. **It is an untested template.**

One-time setup:

1. In App Store Connect → Users and Access → Integrations, create an **API key** that is allowed to manage certificates, identifiers and profiles. Download the `.p8` file once and keep it somewhere safe.
2. In the developer portal, register your iPhone's identifier under Devices (needed for development-signed builds; no device is attached to the runner, so it cannot be registered automatically).
3. In the GitHub repository → Settings → Environments, create an environment named `ios-signing`. Consider adding yourself as a required reviewer so that every run needs your approval.
4. Add to that environment:

   | Kind | Name | Value |
   | --- | --- | --- |
   | Secret | `APPLE_TEAM_ID` | Your Team ID |
   | Secret | `ASC_KEY_ID` | The API key's Key ID |
   | Secret | `ASC_ISSUER_ID` | The Issuer ID shown above the key list |
   | Secret | `ASC_PRIVATE_KEY_BASE64` | The `.p8` file, Base64-encoded on one line |
   | Variable | `SV_BUNDLE_ID` | Your bundle identifier |

   To encode the key in PowerShell:

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXXXXXXXX.p8")) | Set-Clipboard
   ```

Running it: Actions → **iOS signed build (manual)** → Run workflow.

| Input | Meaning |
| --- | --- |
| `export_method` = `debugging` | A development-signed `.ipa` for registered devices. Needs only the development capability |
| `export_method` = `app-store-connect` | A distribution-signed build. Needs the approved distribution entitlement |
| `upload` | With `app-store-connect`, send the build to App Store Connect (TestFlight) instead of keeping an `.ipa` |
| `build_number` | Must be higher than any build already uploaded for this version |

The workflow refuses to finish if any of the five Screen Time bundles is signed without the Family Controls entitlement (the widget extension needs only the App Group), or if a bundle that needs the App Group lacks it. That check exists because such a build installs and runs perfectly well — and blocks nothing.

A signed `.ipa` contains its provisioning profile, which lists your team and device identifiers. The workflow keeps the artifact for one day only. Anyone who can view the repository's workflow runs can download it during that time, so for device builds prefer a private fork.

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
3. Run the signing workflow with `export_method = app-store-connect` and `upload = true`, or archive in Xcode and upload from the Organizer.
4. Export compliance: the app declares `ITSAppUsesNonExemptEncryption = false`, on the basis that it uses only the operating system's own hashing and Keychain facilities and performs no encrypted communication. That is the project's reading, not legal advice; whoever distributes a build is responsible for the answer.
5. Add testers and install through the TestFlight app.

Before any wider release, work through [release-checklist.md](release-checklist.md).

## What never goes into git

`.gitignore` blocks them, and CI fails if they appear:

- `ios/Config/Local.xcconfig`
- certificates and keys: `*.p12`, `*.cer`, `*.p8`, keychains
- provisioning profiles: `*.mobileprovision`, `*.provisionprofile`

If one is ever committed, treat it as compromised: revoke the certificate or key in the developer portal, then remove it from history.
