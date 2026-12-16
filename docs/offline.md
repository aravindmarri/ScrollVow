# Offline operation

ScrollVow has no server. It makes no network requests, and it needs none to block apps.

> The guarantee below is enforced statically (by a check that reads the source and the dependency list). It has not yet been confirmed by watching a running build's network traffic; that is item 4 and item 18 of [acceptance-tests.md](acceptance-tests.md) and a line in [release-checklist.md](release-checklist.md).

## What works with no connection

| Feature | Offline | Why |
| --- | :-: | --- |
| Blocking apps and websites on schedule | Yes | Shields are held by iOS; boundaries are delivered by iOS |
| Blocking after the app is closed or the phone restarts | Yes | Same |
| Editing schedules, strict mode, the partner PIN | Yes | All state is local |
| Statistics and charts | Yes | Computed from ScrollVow's own records |
| Daily limits | Yes | iOS counts the time and reports the limit on the phone |
| Patterns and suggestions | Yes | Counted from ScrollVow's own records |
| Calendar protection | Yes | Reads the calendar database on the phone. Syncing an online calendar to the phone is done by iOS, not ScrollVow |
| The shield and its messages | Yes | Read from a local file |
| Apple Intelligence features | Yes, once iOS has the model | On-device inference |
| Local notifications | Yes | Scheduled on the device; there is no push service |
| Diagnostics export | Yes | Produces a file; what you do with it is up to you |

## What needs a connection, and who makes it

Two things can involve the network. Both are done by iOS, not by ScrollVow, and neither carries ScrollVow's data.

| Moment | What happens | Who talks to the network |
| --- | --- | --- |
| Granting Screen Time access for the first time | iOS verifies the request. Apple documents a "network error" outcome for it, and the app explains that outcome if it occurs | iOS |
| Getting or updating the Apple Intelligence model | iOS downloads model assets in the background | iOS |

After access has been granted, protection continues in aeroplane mode. If you install ScrollVow somewhere with no connection at all, you may not be able to finish onboarding until you have one.

App Store and TestFlight installation and updates are Apple's own delivery mechanism and are outside the app.

## How the guarantee is kept

`tool/check/offline_guard.py` runs locally and in CI and fails the build when it finds:

- **Networking in shipped source.** Dart: `HttpClient`, sockets, `package:http`, `package:dio`, `NetworkImage`, `Image.network`, any URL literal. Swift: `URLSession`, `URLRequest`, Network.framework, `WKWebView`, `SFSafariViewController`, CloudKit, iCloud key-value storage, MultipeerConnectivity, a Private Cloud Compute model type, any URL literal. Comments are ignored; code is not.
- **A runtime dependency from a forbidden family.** HTTP and socket clients, Firebase and other back-ends, crash reporters, analytics, advertising, sign-in, purchases, web views, remote fonts and images, connectivity probes, and hosted AI SDKs. In CI the check walks the fully resolved dependency graph from the app's regular dependencies, so a transitive package is caught too, while build-time tools are not counted.
- **Network-related Info.plist keys.** App Transport Security exceptions, local-network usage, Bonjour services, tracking usage, ad-network identifiers.

The app's direct runtime dependencies are deliberately few: Flutter, `material_ui`, `cupertino_ui`, `flutter_riverpod`, `go_router`, `drift`, `fl_chart`, and three small utility packages. There are no Flutter plugins with native iOS code other than what Drift's SQLite binding needs.

The guard is a tripwire, not a proof. It cannot see what Apple's frameworks do internally, and a determined contributor could defeat a pattern match. Its job is to make adding network access a visible, reviewed decision instead of an accident — and such a change should be refused.

## Build time is not run time

Building ScrollVow does use the network, on the developer's or CI machine: `flutter pub get` downloads packages, and `package:sqlite3`'s build hook obtains the SQLite library it bundles. None of that happens on a user's phone, and the resulting app contains no code that could repeat it.

## Things ScrollVow does not have

- No account, sign-in or user identifier.
- No analytics, telemetry, crash reporting or "anonymous usage statistics".
- No advertising or tracking, and no advertising identifier access.
- No remote configuration, feature flags or update checks.
- No cloud backup or sync. The app's files are excluded from iCloud and computer backups; reinstalling starts fresh.
- No links that open a browser.

## Checking it yourself

- Read `tool/check/offline_guard.py` and run it.
- Search the Swift sources for `URLSession` and the Dart sources for `http`.
- On a device: put the phone in aeroplane mode after onboarding and use every feature. Or run the app behind a proxy that logs connections and confirm that ScrollVow's processes open none. If you do, please record the result in [acceptance-tests.md](acceptance-tests.md).


## Exports the user starts

Two files can leave the app, each only through the iOS share sheet and only when the user chooses a destination: **Share diagnostics** and **Back up** (sealed with the user's passphrase). Restoring reads a file the user picks in Files. ScrollVow itself opens no connection for either.
