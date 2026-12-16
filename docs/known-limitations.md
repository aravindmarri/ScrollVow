# Known limitations

Three kinds of limit are listed here, and they should not be confused:

- **Platform limits** — what iOS does not allow any third-party app to do. These will not change unless Apple changes iOS.
- **Design limits** — choices ScrollVow made, usually to stay on the safe side.
- **Unverified behaviour** — things the code assumes about iOS that nobody has yet watched happen on a device.

The same limits are shown to users inside the app (Settings → What ScrollVow cannot do).

## Project status

At the time of writing the app builds in CI but has never been signed or run on a device ([DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md)). Every statement about behaviour in this document is therefore a statement of design or of Apple's documentation, not of observation.

## Platform limits

### The owner can always remove the blocking

ScrollVow uses *individual* Screen Time authorization: the person holding the phone authorises the app for themselves. iOS lets that person

- switch off the app's Screen Time access in the Settings app at any time, which lifts every shield immediately, and
- delete the app, which removes its shields.

No public API lets an individually authorised app prevent either. ScrollVow does not claim to be impossible to bypass. A barrier the owner cannot remove alone requires a second person to set a Screen Time passcode on the device.

### After access is revoked, the selection is gone

Apple voids the tokens the picker handed out when access is revoked. Granting access again does not bring them back; the user must choose their apps again. ScrollVow detects the revocation the next time it runs, says that access is needed and that nothing is being blocked, and asks for every list a schedule uses to be chosen again.

### ScrollVow cannot confirm that anything is blocked

iOS does the blocking and does not report it. An app can set a shield and read its own setting back; Apple's documentation says the system "doesn't guarantee that the settings you specify govern the device's behavior". There is no call that answers "is this app shielded right now?".

The one sign an app does get is that iOS asks its shield extension how to draw a shield. ScrollVow records the time of that request and nothing else. So the app says **Active** when its plan calls for a shield and its own settings agree, and turns the status green only once a shield has been drawn in the current stretch. Until someone opens a blocked app there is nothing to see, and the app says so. See [protection-integrity.md](protection-integrity.md).

### Blocking is all-or-nothing per app or domain

- An app is shielded or it is not. iOS cannot block one feature inside an app — Shorts, Reels, a feed — while leaving the rest usable.
- A website is shielded by domain. Other domains serving the same content are not covered.
- Shielded domains apply in Safari and in apps that use the system web view. Browsers and in-app browsers that do not are outside ScrollVow's reach unless the app itself is selected.

### ScrollVow cannot see what you chose, or what you do

- The picker returns opaque tokens. The app cannot read the names of the selected apps, categories or sites; it knows only how many there are. The names and icons on the shield are drawn by iOS.
- The app receives no usage data. It cannot know how long any app was used, how often it was opened, or whether a block "worked". Its statistics are limited to what it does know: when its own shields were up and when its shield button was pressed. It never estimates "time saved".
- Real Screen Time figures can be shown in the Insights tab by Apple's report extension. iOS draws that panel; ScrollVow cannot read its contents.

### Quantities

| Limit | Value | Source |
| --- | --- | --- |
| Apps that can be shielded at once | 50 | Apple documentation (ManagedSettings) |
| Categories that can be shielded at once | 50 | Apple documentation |
| Web domains that can be shielded at once | 50 | Apple documentation |
| Activities that can be monitored at once | 20 | Apple documentation (DeviceActivity) |
| Shortest interval that can be monitored | 15 minutes | Apple documentation |

The three limits of 50 are applied to each blocked list separately, because each list has its own shield store. ScrollVow refuses a selection or a schedule that would exceed these, with an explanation, instead of applying part of it. Choosing whole categories keeps you well inside the limits. The 20-activity limit is on *distinct start-and-end pairs*, not on schedules: five schedules that all run 09:00–17:00 on different days need one activity.

### Timing

- iOS delivers the start and end of a monitored interval when the device is next used, not at the exact second. A shield can appear or lift slightly late. In practice the phone must be in use for someone to open a blocked app, which is when the callback is due.
- Schedules follow the device's clock and time zone. See "The clock" below.

### The shield is Apple's

- The shield's layout is fixed by iOS. An app supplies an icon, a title, a subtitle, colours and up to two buttons. ScrollVow supplies one button.
- The shield button can close the app or defer. It cannot navigate into ScrollVow.

### Authorization details

- iOS authenticates the user (passcode, Face ID or Touch ID) when access is granted, and may need a network connection the first time. Both are done by iOS.
- Authorization can fail because Screen Time is restricted on the device, because another app or a family organiser already manages it, or because the Apple Account cannot authorise itself. ScrollVow reports each case in words.

### Apple Intelligence

Requires iOS 26 or later, supported hardware, Apple Intelligence switched on, the model downloaded and a supported language. Entirely optional. See [apple-intelligence.md](apple-intelligence.md).

### Distribution

Apple offers the Family Controls capability to paid Apple Developer Program members only, and requires a separate approval — for the app and for each extension — before the app can be distributed. See [family-controls-entitlement.md](family-controls-entitlement.md).

## Design limits

### Delayed changes apply when the app is next opened

A change that reduces protection waits for the delay, and is then applied **the next time ScrollVow is opened** (a local notification says when it is ready, if notifications are allowed). The background extension never edits the policy. The consequence is that protection can last longer than the nominal delay; it can never be shorter.

### The clock

- The delay on a pending change counts time the phone is **switched on**. It is measured with a monotonic clock, and powered-off time is not credited.
- If the device clock jumps relative to the monotonic clock, shields are held for up to 24 hours at both the old and the new reading.
- After a time-zone change, windows are honoured in both zones for 24 hours. Travellers are over-protected for a day, on purpose.
- **Known gap:** after a restart the monotonic reference is lost. A clock moved forward across a restart cannot be told apart from the phone having been off for that long. Pending changes still need their uptime, but which windows are active follows the device clock.
- iOS's own interval callbacks follow the device clock. If neither the app nor its extension runs after a clock change, ScrollVow has no opportunity to react.

### Selection changes are judged conservatively

Removing any token from a list that a schedule uses counts as a reduction, even when the same edit adds a category that contains it. Tokens of different types cannot be compared. Removing something from a list that no switched-on schedule uses shields nothing less, so it applies at once.

### Blocked lists

- There is the main list and up to eight more. Each has its own system shield store, and the set of stores is fixed so that all of them can be checked and cleared on every run.
- Moving a schedule to a different list counts as removing protection, and waits, unless the new list contains every token of the old one. An empty list contains nothing.
- A list cannot be deleted while any schedule uses it, including a paused one.
- ScrollVow knows a list by its name and by how many items it has. It cannot show what is on it; only Apple's picker can.

### Vows

- **A vow's days follow the calendar, read cautiously.** Whether a vow has started, has finished or may be deleted is decided on the earliest day any believable reading gives: the device clock, the time implied by the monotonic clock while the two disagree, and the previous time zone for a day after a zone change. Moving the date forward therefore does not end a vow at once.
- **Known gap: a clock moved forward is believed after a day.** After 24 hours of monotonic time the device clock is accepted, for vows as for shields. A vow whose last day then appears to have passed counts as finished, its schedules stop, and it can be deleted. Across a restart a clock moved forward cannot be told apart from the phone having been off, the same gap as for schedules. Turning off Screen Time access in Settings remains the quicker way round any vow, and nothing can prevent that.
- **Ending a vow early waits for the vow's delay, and then takes effect from that day.** Windows that started earlier on that day, or the evening before, run to their end.
- **A vow starts at most a year ahead and names at most 365 days**, or is open-ended. There can be twelve vows, drafts and finished ones included; finished focus sessions are cleared when a new session starts.
- **A vow's schedules use iOS's monitoring slots** from the moment the vow is made until two days after it ends, when they are filed away with the vow. They count towards the limit of 20 distinct start and end times even before the vow's first day.
- **A vow in Vow mode keeps its delay when strict mode is off.** The policy's own schedules follow strict mode as before. A schedule cannot be moved from a stricter vow into a gentler one, or out of a vow into the policy's own rules while strict mode is off, without the stricter delay.
- **Focus sessions start at the current minute** and end at their scheduled time. A session is a one-day Focus vow. With "Hold me to it", ending it early waits an hour, so a shorter session runs to its end.
- **Mindful mode is deliberately small.** It makes no change wait, and its shield adds a reflection question. It cannot let an app open after a pause. The shield's buttons can close the app, redraw the shield (`defer`) or, from iOS 26.5, open ScrollVow; letting one app through for a few minutes would mean lifting a shield from the shield extension, which must never undo a stricter vow or schedule on the same list, and how `defer` behaves has not been seen on a device. Pauses are deferred to a later phase. Daily limits (below) work in every mode.
- **The shield never shows a vow's name or reason.** It says "Day 12 of your 30-day vow." Lines written for a vow (FutureMe) are shown only while that vow's schedules are blocking, and only lines the user added are ever shown.
- **The change history is a record, not a safeguard.** It keeps the latest 200 entries on the phone. It cannot record Screen Time access being turned off in Settings or the app being deleted, and deleting the app deletes it.

### Daily limits

- **A limit counts the combined time spent in everything on its list**, as iOS measures it, from midnight in the time zone the day began in. It is not a limit per app.
- **ScrollVow is told only that a limit was reached**, never how much time was used. There is no usage figure anywhere in the app, and none in the diagnostics file.
- **Once reached, the list is shielded until midnight.** The midnight callback lifts it. If iOS does not run the extension then, the shield lifts the next time the extension or ScrollVow runs on the new day.
- **Before iOS 17.4, registering the limits again restarts the day's count.** ScrollVow registers them again only when a limit, or the apps on a limited list, change. On iOS 17.4 and later it asks iOS to count the time already spent that day (`includesPastActivity`), so a change does not restart the count.
- **All limits share one of the 20 monitoring slots**, and a list with a limit cannot be deleted.
- **A new or lower limit applies at once. Raising or removing one, or taking apps off its list, waits** for the policy's change delay, as any weakening change does. Limits follow strict mode and the policy's delay, not a vow's.
- **A limit only ever adds shielding.** It never lifts a schedule's shield, and a schedule ending never lifts a limit's.
- **Limits run from 5 to 720 minutes a day**; the screen offers 5 to 180.
- **A reached limit is recorded on the device clock's day.** While the clock disagrees with the monotonic clock, limits are judged at both times, as schedules are, so moving the clock forward does not lift one early.
- **The preview cannot show when a limit runs out.** It names each limit instead.
- Whether iOS reports a reached limit promptly and reliably is unverified (scenarios 36 to 38).

### Patterns

- **Counted from what this phone recorded in the last four weeks**: taps on Go Back on the shield, the change history and protected days. Nothing is estimated, and no model is involved. A pattern appears only with enough to count: six taps, two requests to weaken protection, or two weeks of intact protection.
- **A Go Back tap is not a launch attempt.** iOS reports the tap, not every time a shield appeared or an app was opened.
- **The change history keeps its latest 200 entries**, so on a phone with many changes the four weeks may not all be there.
- **Times are read in the phone's current time zone.** Travel can split a pattern across hours.
- **Suggestions change nothing until chosen.** There are two: a longer wait for weakening changes (offered only with strict mode on and a wait under a day, never a shorter one, and applied only after a confirmation) and making steady schedules into a vow, which opens the vow editor.

### Calendar

- **The calendar is read only while the Calendar screen is open.** iOS gives apps no dependable way to follow a calendar in the background, so a new or moved event is noticed the next time the screen is opened, never sooner.
- **Nothing is protected until you choose Protect for a day**, and only the next seven days are offered. Each protected day is a Focus vow for that day and uses one of the twelve vows; finished calendar vows are cleared the next time a day is protected.
- **Each distinct start and end time uses a monitoring slot**, as any schedule does. A week of many different meetings can run out of the 20; the engine then refuses the change and says why.
- **A calendar change never removes protection by itself.** When an event moves, gets shorter or is deleted, the screen says so. Updating the day to less time, or ending it, waits an hour if the day was locked and applies at once if it was not.
- **Windows follow the clock on the wall**, so an event across a daylight-saving change is protected by its start and end times as shown.
- **All-day events are not protected**, nor anything that lasts a day or more with its buffers. Events shorter than 15 minutes are lengthened to 15, the shortest interval iOS monitors. A day holds at most 8 windows; events beyond that are listed as not protected. An event already under way is protected from the current minute.
- **Full calendar access is needed** (iOS 17). Write-only access is not enough. Turning access off in Settings leaves protection already set up in place.
- **Event titles are shown on the Calendar screen and never stored.** The policy names no event: a day's schedule is called "Calendar events".
- Whether shields follow calendar windows on a device is unverified (scenarios 39 to 42).

### VowKey

- **A VowKey is friction, not a password.** A tag can be cloned and a QR code photographed. Its only job is to make weakening protection need a walk to wherever the key is kept. Every change still waits for its delay.
- **Only a salted SHA-256 digest of what a tag or code holds is kept**, in the Keychain, on this iPhone. What it holds never reaches the Flutter side, the diagnostics file or a log.
- **An NFC tag must already hold an NDEF record.** ScrollVow reads tags with `NFCNDEFReaderSession` and does not write to them; a blank tag cannot be read. The tag's serial number is not used.
- **A key is asked for every change that weakens active protection**, once at least one key exists: deleting or shortening a schedule, ending a vow early, raising a limit, turning strict mode off, removing the partner PIN, taking items off a list in use, and removing a VowKey. Strengthening never asks. Cancelling a waiting change never asks.
- **One showing counts for one change, within two minutes.** It lives only in memory, so quitting ScrollVow forgets it.
- **At most three keys.** Adding one never waits.
- **Lost keys**: "I lost my VowKeys" forgets every key after 72 hours. The wait must pass on the wall clock and, until the phone restarts, on the monotonic clock too. After a restart only the wall clock is left, so moving the date forward after a restart shortens the wait.
- **The partner PIN and a VowKey stack**: when both are set, both are asked for.
- Whether the scanners work on a device is unverified (scenarios 43 to 46).

### VowPartner codes

Partner codes are standard time-based one-time passwords (RFC 6238: SHA-1, 30 seconds, six digits), so any authenticator app can produce them and the partner needs neither ScrollVow nor a network. The trade-offs:

- **Setup happens on the owner's phone.** The secret is shown once, as a QR code and as text, for the partner to scan. Someone setting it up alone could scan it into their own authenticator. Partner codes are an honesty system with a witness, not proof that another person approved: the partner should set it up with the phone in their hands.
- **The phone's clock decides.** A code is accepted for the current 30-second step and one either side. A phone clock set far wrong refuses every code until it is corrected; moving the clock to reuse an old code fails, because a step is never accepted twice.
- **One partner.** Codes replace the PIN; there is one secret and one partner. Several partners, or approval by more than one person, are not built.
- **The approval history is a record, not evidence.** It keeps the last 100 checks on this device (approved, wrong, locked out) with their time and kind of change. Deleting the app deletes it.
- **Forgotten codes.** Losing the authenticator app is handled like a forgotten PIN: the reset takes at least 72 hours, and the codes stay in force meanwhile.

### VowReset

- **Alternatives to scrolling are recorded only when you tap "Did it".** Nothing is inferred from the shield, Screen Time or anything else. The counts are what you said, not a measure.
- Entries are kept for 90 days, in the local database only, and never enter the diagnostics file.

### The preview is the plan, not a report

Schedule → Preview the next 7 days is worked out from the rules, by the code that enforces them. It says what should happen. It cannot say what the iPhone did or will do, and a waiting change is drawn from the earliest moment it *may* apply: it is applied when ScrollVow is next opened after that.

### Conservative daylight-saving behaviour

Windows are defined in local wall-clock time and evaluated against what the clock shows. On the night clocks go forward, a window that begins in the skipped hour begins as soon as the clock shows a time inside it (a window lying entirely inside the skipped hour does not occur that night), and end times keep their wall-clock meaning. On the night clocks go back, the repeated hour is covered both times.

### Backup is a file you keep; there is no sync

App data is excluded from iCloud and computer backups, and nothing is synchronised between devices. Settings, Back up seals the configuration into a file with a passphrase (AES-256-GCM, PBKDF2-HMAC-SHA256); where it is kept is the user's choice.

- **What comes back:** schedules, vows as they were, list names, daily limits, strict mode, shield messages, alternatives to scrolling.
- **What does not:** which apps are blocked (iOS ties those tokens to the install), the partner PIN or codes, VowKeys, history and the journal. The partner and the keys are set up again, in person.
- **Only on a fresh setup.** A restore is offered on the welcome screen, before protection is active. It cannot replace a running configuration, so it cannot be used to swap a strict setup for a looser one.
- **A forgotten passphrase cannot be recovered.** Nobody, including ScrollVow, can open the file without it.

### Shortcuts and Siri can only add protection

**Start a focus session** and **Check protection** are the only actions. There is no action to stop or weaken anything, by design. Each run of Start a focus session adds a session on the main list; a policy holds a limited number of vows and monitored windows, so many runs in one day can be refused until earlier sessions finish. Check protection reads the rules, not what iOS is showing.

### Today on Home

The strip shows what the rules protect from midnight to midnight, merged across schedules and lists. It is the plan, like the preview, not a report of what iOS shielded. A day on which the clocks change is still drawn as 24 hours.

### The partner PIN is a speed bump

Partner codes ([above](#vowpartner-codes)) share its limits. Four to eight digits, rate limited, stored as a slow salted derivation in the Keychain. It prevents a reduction from being requested without the partner. It is not encryption of anything and does not protect against someone with forensic access to the device.

### English only

The interface and the shield text are in English.

### iPhone only

There is no iPad layout and no Mac build.

## Unverified behaviour

Each of these is an assumption that an acceptance test is meant to settle.

| Assumption | If it is wrong | Test |
| --- | --- | --- |
| Shields held in named ManagedSettings stores persist across force-quit and restart | Protection would lapse until the app is opened | 3, 5 |
| The monitor extension is woken at boundaries while the app is not running, including when the phone is locked | Shields would start or end late | 1, 2, 3 |
| A daily repeating interval whose end is earlier than its start is accepted as overnight | Overnight windows would need to be split at midnight in the planner | 13 |
| Starting an activity mid-interval delivers `intervalDidStart` at once | A schedule created during its own window would not start until the app reconciles (which it does immediately anyway) | 1 |
| `AuthorizationCenter` reports the persisted status on relaunch without prompting | The app might briefly show "authorization required", or prompt | 15, 16 |
| `denyAppRemoval` is honoured under individual authorization | The optional removal guard does nothing. The app already says it may not | 6 |
| The shield configuration extension can read the App Group quickly enough to show custom copy | iOS's default shield text would appear | 1 |
| A build without the entitlement fails authorization with the error the app recognises | The app would show a generic "unavailable" message instead of the specific one | — |
| FoundationModels behaves as documented, and is weak-linked on older systems | AI features would fail, or the app would not launch on iOS 17–18. CI checks the linking | 17, 18 |
| Web-domain shields apply in the browsers people actually use | Website protection would be narrower than described | 19 |
| iOS combines the shield settings of an app's named stores, so each blocked list adds to the others | Lists would not add up: overlapping schedules on different lists would not both shield | 21, 22 |
| The limit of 50 tokens applies to each store, not to all of an app's stores together | Several long lists shielded at the same time could be refused or cut short by iOS | 21, 22 |
| Clearing every store in a fixed set of nine names leaves no shield behind, including after an update from the earlier one-store-per-kind design | Something could stay shielded with no schedule asking for it | 23 |
| iOS asks the shield configuration extension each time it draws a shield, and the extension may write to the App Group | The evidence in Protection health would be missing or older than the truth. It is worded as "last seen" for that reason, and its absence is never reported as a fault | 24 |
| The monitor extension is woken at every boundary while the phone is in use | "Schedule boundaries it missed" would count misses that are normal, and the warning from three in a row would be noise | 27 |

When a test settles one of these, move it out of this table: into "Platform limits" if it is a real limit, or delete it if the assumption held.
