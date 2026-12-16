# The Family Controls entitlement

Everything ScrollVow does to block an app goes through three Apple frameworks — FamilyControls, ManagedSettings and DeviceActivity — collectively the Screen Time API. iOS only lets an app use them if its code signature carries the entitlement `com.apple.developer.family-controls`. Without it the app installs and runs, and nothing is ever blocked.

> As of 16 December 2026 the project has not requested or received the distribution entitlement; the owner's membership makes the development capability available. This page summarises Apple's published process as read on 28 November 2026. Apple changes these pages; follow theirs where they differ.

## Two stages

| Stage | What it allows | How you get it |
| --- | --- | --- |
| **Development** | Building and running on your own registered devices | Included with Apple Developer Program membership. Add the Family Controls capability to each target; with automatic signing Xcode does the rest. Apple's capability table lists it for programme members only, marked "development only" |
| **Distribution** | TestFlight, the App Store, ad hoc builds | Must be requested from Apple and approved |

So a paid membership is enough to start testing on your own phone. You need Apple's approval before anyone else can install the app.

## Requesting distribution

According to Apple's article *Requesting the Family Controls entitlement*:

- The request must be made by the **Account Holder** of the developer account.
- It is made through the "Family Controls distribution" request form, or from the **Capability Requests** tab in Certificates, Identifiers & Profiles.
- If the app includes Screen Time app extensions — Device Activity Monitor, Device Activity Report, Shield Action or Shield Configuration — the same request has to be submitted **for each extension**.
- Apple reviews the app. When a request is approved the capability shows as assigned in Certificates, Identifiers & Profiles, where you can also check which distribution methods it covers.
- If the project already has the capability for development and uses automatic signing, Xcode picks up the distribution capability without project changes.

ScrollVow has all four kinds of extension, so that is **five requests**:

| Bundle identifier | Target |
| --- | --- |
| `<your bundle id>` | The app |
| `<your bundle id>.MonitorExtension` | Device Activity Monitor |
| `<your bundle id>.ShieldConfigurationExtension` | Shield Configuration |
| `<your bundle id>.ShieldActionExtension` | Shield Action |
| `<your bundle id>.ReportExtension` | Device Activity Report |

Register the identifiers first (building once with automatic signing does that), then file the requests. Apple does not publish a turnaround time; plan for it to take a while and do your device testing with the development capability in the meantime.

## What to say in the request

Describe the app as it is. The points that matter for ScrollVow:

- It is a self-control tool. The person using it is the device owner restricting **their own** phone.
- It asks only for **individual** authorization (`AuthorizationCenter.requestAuthorization(for: .individual)`). It never requests child authorization and never claims to act for a parent or guardian.
- It uses the picker Apple provides (`FamilyActivityPicker`) and stores only the opaque tokens that picker returns. It cannot see which apps or sites were chosen and makes no attempt to find out.
- It collects nothing. There is no server, account, analytics or advertising, and the privacy manifest declares no collected data.
- It shields only what the user selected, during hours the user set, and is open about the fact that the owner can always revoke its access in Settings.
- The source is public under the MIT licence.

## What individual authorization means for this app

This is the honest core of ScrollVow's limits, and it follows directly from the kind of authorization it uses:

- The person who grants access can take it away. In the Settings app, under Screen Time, apps with Screen Time access are listed with a switch. Turning it off removes every shield at once.
- They can also delete the app, which removes its shields. ScrollVow offers an optional setting that asks iOS to refuse app deletion during protected hours (`denyAppRemoval`); whether iOS honours that under individual authorization is unverified, and the app says so.
- After access is revoked, the tokens the picker handed out are void. Granting access again is not enough; the user has to choose their apps again. ScrollVow detects this, says so, and never reports itself as protecting while it is in that state.
- iOS asks for the device passcode, Face ID or Touch ID when access is granted, and the first grant may need a network connection, because iOS performs the check — not the app.

A barrier the owner cannot remove alone needs a second person: someone else sets a Screen Time passcode on the phone. ScrollVow recommends this in the app and cannot do it for you.

## Signs that the entitlement is missing

| Symptom | Meaning |
| --- | --- |
| The authorization request fails immediately and onboarding reports a build signed without the entitlement | The app target's profile lacks Family Controls |
| Authorization succeeds, a schedule is active, nothing is shielded | An extension lacks the entitlement or the App Group — commonly the monitor extension |
| The shield shows iOS's default text | The shield configuration extension is not running |
| The Insights tab's Screen Time panel is empty | The report extension is not running, or there is simply no usage data yet |

`.github/workflows/ios-signed.yml` (through `tool/ci/verify_signed_app.sh`) inspects the signature and the embedded provisioning profile of all five Screen Time bundles and fails if the entitlement is absent from any of them; with `action = app-store-connect` it does so on the distribution export, which is where a missing approval shows up. The widget extension (`WidgetExtension`) reads the shared policy only and needs no Family Controls entitlement, so it needs no request to Apple.

## References

- Apple Developer Documentation: *Requesting the Family Controls entitlement* (FamilyControls)
- Apple Developer Documentation: *Configuring Family Controls*
- Apple Developer Help: *Supported capabilities (iOS)*
- Apple Developer Documentation: *Screen Time Technology Frameworks*
