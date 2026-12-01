# Protection integrity (VowGuard)

VowGuard is the part of ScrollVow that says what state protection is in and what that statement rests on. In the app it is the **Protection health** screen, reached from Home.

> This page describes the code as written and as tested by the automated suites. Nothing on it has been observed on an iPhone: there is no signed build ([DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md)). The device scenarios that would check it are 24, 25 and 27 in [acceptance-tests.md](acceptance-tests.md).

## The problem it exists for

iOS does the blocking, and iOS does not tell an app whether it is blocking. An app can ask for a shield and can read back its own request. It cannot ask "is Instagram shielded right now?".

Before VowGuard, ScrollVow showed a green **Protected** as soon as its own request read back correctly. That showed the request was recorded. It did not show that iOS was shielding anything (finding A3 in [ROADMAP.md](../ROADMAP.md)).

## Three kinds of knowledge

Every report keeps three things apart, and the interface never turns the first two into a claim about the third.

| | What it is | Where it comes from | What it can show |
| --- | --- | --- | --- |
| **Intended** | The plan says something should be shielded now | The policy, evaluated at this moment | What ScrollVow wants |
| **Observed** | ScrollVow's own shield settings and schedule registrations read back as planned, or they do not | The named `ManagedSettings` stores, `DeviceActivityCenter.activities`, the run-time state file | That the request was recorded. Not that iOS acts on it |
| **Evidence** | iOS asked the shield extension how to draw a shield | A timestamp and a count written by the shield configuration extension | That a shield was drawn at that time. This is the only sign of enforcement an app gets |

Evidence has four levels:

| Level | Meaning | What the app says |
| --- | --- | --- |
| Seen in this stretch | A shield was drawn since the current protected stretch began | "iOS drew a shield at 10:05, during this protected stretch." Home turns green |
| Seen earlier | The last shield drawn was before this stretch began | Says when, and that none has been seen since |
| Never | No shield has been recorded | "That is normal until an app on a blocked list is opened. Open one to check for yourself." |
| Not applicable | Nothing should be shielded now | Nothing is expected |

**No evidence is not a fault.** A shield is only drawn when someone opens a blocked app, so a quiet phone produces none. VowGuard reports the absence and never treats it as a failure. For the same reason it never says "not blocked".

What the shield extension records is one file, `evidence.json`, holding the time of the last request and how many there have been. It records nothing about which app or site the shield was for.

## States

| State | Meaning | Home shows |
| --- | --- | --- |
| **Configured and active** | A protected stretch is under way and everything ScrollVow can check agrees with it | Active |
| **Scheduled** | Nothing should be shielded now; a window is coming | Scheduled |
| **Nothing scheduled** | Set up, with no schedule switched on | Not protecting |
| **Not set up** | Protection has not been activated | (onboarding) |
| **Awaiting authorization** | Screen Time access is off, so iOS will not shield anything for ScrollVow | Access needed |
| **Degraded** | Set up, but a critical finding stops it working fully | Needs attention |
| **Recovery required** | The saved configuration cannot be read. Shields that were up are left in place | Configuration problem |
| **Unavailable** | This build or environment cannot enforce anything (no App Group, no entitlement, the Simulator) | Needs attention, or Configuration problem when the shared storage itself is missing |

"Configured and active" is deliberately not "Protected". It means the plan calls for a shield and ScrollVow's records agree. Whether iOS is drawing one is the evidence line's business.

When the engine cannot be reached at all, the screen says **Unknown** and claims nothing.

## Findings

A report lists findings. Each has a severity and, where there is something to do, an action the screen offers as a button. Every action is a request to the engine; none of them changes protection on its own.

| Code | Severity | When | Action |
| --- | --- | --- | --- |
| `app_group_unavailable` | Critical | The build cannot reach its shared storage | None (a build problem) |
| `environment_simulator` | Critical | Running in the iOS Simulator | None |
| `authorization_required` | Critical | Access was never granted, or was declined | Allow Screen Time access |
| `authorization_revoked` | Critical | Access was granted and has been turned off | Allow Screen Time access |
| `authorization_restricted` | Critical | Screen Time is restricted on the device | Open Settings |
| `authorization_unavailable` | Critical | iOS reports that access is not available | None |
| `entitlement_missing` | Critical | Signed without the Family Controls capability | None (a build problem) |
| `environment_unsupported` | Critical | The environment cannot enforce shields | None |
| `policy_corrupt` | Critical | The policy file and its backup are unreadable | Restore configuration |
| `policy_missing` | Critical | The policy is gone while a shield is up | Restore configuration |
| `policy_recovered_from_backup` | Info | The main file was damaged; the backup is in use | None |
| `selection_voided` | Critical | iOS cleared a list a schedule uses, when access was revoked | Choose what to block (for that list) |
| `selection_empty` | Critical | A list a schedule uses has nothing in it | Choose what to block (for that list) |
| `shield_not_applied` | Critical | A list should be shielded now and its store is not set | Apply protection again |
| `shield_unexpected` | Warning | A store is set although no schedule calls for it | Apply protection again |
| `legacy_shield` | Warning | A store from an earlier version is still set | Apply protection again |
| `monitoring_missing` | Critical | iOS is not watching a window the plan needs | Register schedules again |
| `monitoring_failed` | Critical | iOS refused a registration | Register schedules again |
| `monitoring_outdated` | Warning | The registrations were made from an earlier version of the plan | Register schedules again |
| `monitoring_stale` | Warning | iOS still watches a window the plan no longer has | Register schedules again |
| `monitor_not_running` | Warning | Three or more boundaries in a row at which the background check was not seen to run | Register schedules again |
| `monitor_late` | Info | One or two such boundaries | None |
| `pending_not_applied` | Warning | A change has finished waiting and has not been applied | Apply protection again |
| `clock_suspicious` | Info | The device clock jumped; shields are held conservatively | None |
| `time_zone_grace` | Info | The time zone changed within the last day | None |
| `extension_errors` | Warning | The background check reported an error in the last day | Export diagnostics |

Two more are found by the Flutter layer, about its own database, and are added to the report on the screen: `app_history_rebuilt` (the history file was damaged and rebuilt) and `app_mirror_behind` (the copy of the plan kept for recovery is out of date).

Findings about one list carry its slot, so the screen can name the list and the button opens the picker for that list.

Stores and registrations are only judged where enforcement is possible: with shared storage, outside the Simulator, with a readable and activated policy and with access granted. Otherwise "observed" is reported as unknown.

Home shows the findings that stop protection, and a few worth knowing. The health screen shows all of them.

## Missed boundaries

iOS wakes the monitor extension at the start and end of every window. If the extension does not run, shields change late: when the phone is next used, or when ScrollVow is next opened.

The app cannot see the extension directly, so it checks afterwards. Every time the app reconciles, it works out the most recent start or end of a registered window. If that boundary passed at least two minutes ago and the last reconciliation by anyone was more than two minutes before it, the boundary was missed and a counter goes up. A boundary callback from the extension resets the counter.

One or two misses are reported as information: iOS delivers boundaries when the phone is in use, so a phone left on a desk produces them. Three in a row is a warning, with the offer to register the schedules again.

Opening ScrollVow always brings protection up to date first, so a missed boundary is repaired by the time it is reported.

## What it cannot know

- **Whether iOS is enforcing.** Apple's documentation says the system "doesn't guarantee that the settings you specify govern the device's behavior". Reading a store back shows what was asked for.
- **Whether a shield is up when nobody opens a blocked app.** There is no evidence either way.
- **Whether iOS calls the shield extension every time.** The system may cache a shield's appearance. That would make the evidence older than the truth, never newer, which is why it is reported as "last seen at".
- **Whether access was revoked while the app was closed**, until the app or the monitor extension next runs.
- **Anything about a bypass.** The owner of the phone can turn off Screen Time access or delete the app. VowGuard reports that it happened, afterwards.

## Privacy

The report is worked out on the device and stays there. The diagnostics file, which is only ever produced when the user asks for it, carries states, counts and codes: how many shields were drawn, which slots are shielded, how many boundaries were missed. It carries no list names, no schedule names or times and no tokens.

## Where the code is

| Part | File |
| --- | --- |
| The judgement (a pure function from facts to a report) | `ios/Shared/Sources/ScrollVowCore/Integrity/IntegrityMonitor.swift` |
| Collecting the facts in the app | `IntegrityFacts.gather`, called from `AppEngine.makeStatus` |
| Recording that a shield was drawn | `ShieldEvidence.recordShown`, called from the shield configuration extension |
| The missed-boundary check | `BoundaryAudit` in `ProtectionReconciler.swift` |
| The Dart mirror, used by the simulated engine | `lib/features/protection/domain/integrity.dart` |
| Wording | `lib/features/health/domain/health_presentation.dart` |
| The screen | `lib/features/health/presentation/health_screen.dart` |

## How it is tested

- `test_vectors/integrity_cases.json`: 40 cases written by the Python reference implementation and replayed by the Swift tests and the Dart tests, so the judgement is the same in both languages.
- `IntegrityMonitorTests.swift` and the reconciler tests cover gathering the facts from a reconciliation, the evidence levels and the missed-boundary count, with recording fakes for the shield stores.
- `health_presentation_test.dart` checks that every code has wording and that the plan and the records are never worded as something iOS did.
- `health_screen_test.dart` and `dashboard_screen_test.dart` drive the screens against the simulated engine.

None of this reaches `ManagedSettings`, `DeviceActivity` or the real shield extension. Those need a signed build on an iPhone.
