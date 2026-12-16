# Privacy policy

_Last updated: 13 December 2026._

ScrollVow collects nothing. It has no server, no account, no analytics, no advertising, no crash-reporting service and no cloud sync, and it makes no network requests. Everything it stores stays on your iPhone.

This describes the app as written. See [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md) for what has been verified on a device (at the time of writing: nothing).

## What is stored on your device

| Data | Where | Purpose |
| --- | --- | --- |
| Your schedules, strict-mode settings and pending changes | App Group container (files) and the app's database | Deciding what to block and when |
| The selections you made in Apple's picker, one for each blocked list | App Group container | Telling iOS what to shield. These are opaque tokens: ScrollVow cannot read which apps or sites they stand for |
| The names you give your blocked lists, and how many items each holds | App Group container and the app's database | Telling the lists apart. The names are not written to the diagnostics file |
| The time iOS last drew a ScrollVow shield, and how many times it has | App Group container | Showing you whether a shield has been seen. Nothing about which app or site it was for |
| When ScrollVow's shields were applied, and when the shield button was pressed | The app's database | Your statistics |
| Shield messages you approved, your goal text, appearance and reminder preferences | The app's database and the App Group container | Showing them back to you |
| Your vows: their names, the reason you gave, their days, mode and delay | App Group container and the app's database | Deciding when a vow's schedules apply and what waits. The reason is shown only on the vow's own page; it is never written to the diagnostics file and never shown on a shield unless you add it as a line yourself |
| Lines you wrote for a vow (FutureMe) | The app's database and the App Group container | Showing one on the blocked screen while that vow is blocking |
| Your journal entries | The app's database only | Showing them back to you on the vow's page. They are never shown on a shield, written to a log or sent anywhere |
| A history of the changes made to your protection (the latest 200), including the names of the schedules, lists and vows they concerned | App Group container | Showing you what was changed, what waited and what was cancelled. Only the number of entries goes into the diagnostics file |
| A salted, deliberately slow one-way derivation of the partner PIN, if you set one | iOS Keychain, this device only | Checking the PIN. The PIN itself is never stored or logged |
| A secret shared with your partner's authenticator app, if your partner approves with codes | iOS Keychain, this device only | Checking their codes. Shown once, on this phone, during setup; never logged or sent anywhere |
| Salted digests of your VowKeys (NFC tags or QR codes), if you register any | iOS Keychain, this device only | Recognising a key. The tag's or code's contents are not stored |
| The last 100 times your partner's approval was asked for: when, by PIN or code, the result and the kind of change | App Group container | The approval history. No PIN or code |
| Alternatives to scrolling you wrote, and when you did one (kept 90 days) | The app's database | Showing them back to you |
| A developer log, only if you turn diagnostics on | App Group container, limited in size | Troubleshooting. It records states and counts, never schedule names or times, tokens, PINs or anything you typed |

The app's files are encrypted at rest by iOS file protection and are excluded from iCloud and computer backups. Short, developer-written status messages (no personal details) are also written to the system log on the device.

## What ScrollVow cannot see

- Which apps or websites you chose to block.
- How long you use any app, or anything else about your activity. The Screen Time figures shown in the Insights tab are drawn by iOS in a panel the app cannot read.

## What leaves your device

Nothing, unless you send it yourself. There are two exports, and both open the iOS share sheet, where you choose where the file goes, or cancel:

- **Share diagnostics**, a text file.
- **Back up**, a file sealed with a passphrase you choose. It holds your schedules, vows, list names, daily limits, settings, shield messages and alternatives to scrolling. It holds no PIN, partner secret, VowKey, history or journal, and nothing about which apps you block.

Shortcuts and Siri can start a focus session or ask whether you are protected; they run on your device like the app.

## Apple services

- **Screen Time.** iOS, not ScrollVow, authorises and enforces blocking. Granting access may involve iOS contacting Apple.
- **Apple Intelligence** (optional, off by default). Requests are handled by Apple's on-device model. ScrollVow does not use Private Cloud Compute or any remote model, and does not store or log what you type or what the model writes, except shield messages you choose to keep. iOS downloads the model itself.
- **Widgets and the Live Activity.** They are drawn by iOS on the Home Screen, the Lock Screen and the Dynamic Island, where anyone holding the phone can see them. They show only the kind of protection (for example "Sleep") and its times, never a schedule's or vow's name or what is blocked. The Live Activity is local: it is started by the app and never by a push from a server. You can remove the widgets, and turn Live Activities off for ScrollVow in iOS Settings.
- **App Store and TestFlight.** If you install through them, Apple's own terms apply, including any diagnostics you have agreed to share with developers in iOS settings.

## Deleting your data

Delete the app. Its files and database are removed by iOS; the Keychain record is cleared the next time the app is installed, before it is used.

## Children

ScrollVow is a self-control tool for the owner of a device. It requests Screen Time access for an individual only and is not a parental-control product.

## Changes and contact

Changes to this policy are made in this file and are visible in the repository's history. Questions and reports can be raised as an issue in the project's repository.
