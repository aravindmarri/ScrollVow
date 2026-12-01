# Recovery

A tool that refuses to give way must also be honest about how to get out when something goes wrong. This page lists every stuck state ScrollVow can be in, what the app shows, and what to do. The short version is in the app under Settings → Recovery and help.

> These procedures describe the app as written. None has been exercised on a device yet ([DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md)).

## The exit that always works

**Open the Settings app → Screen Time, find ScrollVow among the apps with Screen Time access, and turn it off.** Every shield lifts immediately.

iOS guarantees this to the owner of the phone, whatever state ScrollVow is in — crashed, misconfigured, or working exactly as designed. ScrollVow cannot prevent it and does not try to. It is deliberately a step outside the app: the point of ScrollVow is that there is no button for this *inside* it.

Deleting ScrollVow also removes its shields. (If you turned on "Refuse app deletion during protected hours", iOS may decline to delete apps during a protected window; turning off Screen Time access first removes that as well.)

If someone else set a Screen Time passcode on your phone as part of your setup, iOS will ask for that passcode. That is the arrangement working; you will need them.

Emergency calls are never affected by ScrollVow.

## What the Home tab is telling you

| Home shows | Meaning | What to do |
| --- | --- | --- |
| **Active** | A protected stretch is under way and ScrollVow's own records agree with it. The status turns green once iOS has been seen to draw a shield in this stretch | Nothing. To see for yourself, open an app on your blocked list |
| **Scheduled** | Nothing is blocked now; the next window is named | Nothing |
| **Not protecting** | No enabled schedule | Add or enable a schedule |
| **Access needed** | Screen Time access is off; nothing is being blocked | See "Access needed" below |
| **Needs attention** | Set up, but something stops it working fully | Read the listed issue; each has a button |
| **Configuration problem** | The saved configuration cannot be read; shields already up were left in place | See "Configuration problem" below |
| **Status unknown** | The app could not reach its own engine, so it claims nothing | Tap Try again; if it persists, restart the app |

A banner reading "Preview build: the protection engine is simulated. Nothing is being blocked." means you are not running a real iOS build.

Under the status, **Protection health** says how many things there are to look at. That screen shows what the status rests on: what the plan calls for, whether ScrollVow's own settings read back as planned, and whether iOS has been seen to draw a shield. A problem that can be put right from the app has a button for it, and **Check again** re-reads everything. See [protection-integrity.md](protection-integrity.md).

## Situations

### A change I asked for has not happened

Changes that reduce protection wait for the delay you chose (24 hours unless you changed it), and are applied **the next time ScrollVow is opened** after the wait. The Schedule tab lists everything that is waiting, with the time each becomes effective.

- The wait counts time the phone is switched on. A phone that was off overnight waits correspondingly longer.
- Requesting the same change again replaces the earlier request and restarts its wait.
- Cancelling a waiting change is always allowed and immediate.
- Entering the partner PIN lets a change be requested. It does not shorten the wait.

### I blocked something I genuinely need

During a protected window there is no override in the app. Your options are:

1. Wait for the window to end. Home shows when.
2. Request the change (remove the app from the blocked list, or shorten the schedule). It will take effect after the delay — so this helps for next time, not for now.
3. Use the exit that always works, above. That removes all protection, and afterwards you will need to grant access and choose your apps again.

To avoid this, leave out anything you rely on to reach people. Onboarding warns about this before you choose.

### The partner PIN has been forgotten

Settings → Forgotten PIN. The reset needs no PIN, but takes **at least 72 hours** (longer if your change delay is longer), during which the existing PIN stays in force. It can be cancelled. When the wait is over, open ScrollVow and the PIN is removed; set a new one if you want.

### Too many wrong PIN attempts

After three wrong attempts PIN entry locks: one minute, then five, fifteen, an hour, and four hours for every attempt after that. The remaining time is shown. Restarting the phone does not clear it. A correct entry resets the count.

### "Access needed"

Screen Time access for ScrollVow was turned off (or was never granted).

1. Tap **Allow Screen Time access** and approve the iOS prompt.
2. iOS discards an app's blocked list when its access is removed, so Home will then show **Needs attention** with "iOS cleared your blocked list…". Tap **Choose what to block** and select your apps again.
3. Protection resumes with your existing schedules and strict-mode settings. You do not repeat onboarding.

If the request fails, the app says why: Screen Time is restricted on the device, another app or a family organiser manages it, the Apple Account cannot authorise itself, a passcode is not set, or iOS needed a connection for the first grant. A message that the build was signed without the Family Controls entitlement is a build problem, not something a user can fix — see [ios-signing.md](ios-signing.md).

### "Needs attention"

| Issue shown | Cause | Fix |
| --- | --- | --- |
| Nothing is selected to block | The main list is empty | Choose what to block |
| “Social” is empty, so the schedules that use it block nothing | A list that a schedule uses has nothing in it | Choose what to block, which opens the picker for that list |
| iOS cleared your blocked list when Screen Time access was turned off | Access was revoked and restored | Choose what to block again |
| iOS did not accept every schedule, so protection may not start on time | DeviceActivity refused a registration | Tap **Register schedules again**. If it keeps failing, share diagnostics: the log records the reason iOS gave |
| “Main list” should be shielded now, but its shield settings are not in place | ScrollVow's own shield settings do not read back as planned | Tap **Apply protection again**; if it persists, share diagnostics |
| The background check has not been seen to run lately | The extension iOS wakes at each start and end of a window was not seen at the last few of them | Tap **Register schedules again**. Opening ScrollVow has already brought protection up to date |
| The iOS Simulator cannot enforce shields | Running in the Simulator | Use a physical iPhone |
| This build cannot reach its shared storage (App Group) | The build lacks its App Group entitlement | A build problem — see [ios-signing.md](ios-signing.md) |

Two notices are informational and need no action: "The device clock changed unexpectedly…" and "The time zone changed…". They mean shields are being held conservatively and will settle within a day.

### "Configuration problem"

The native engine keeps its policy in a checksummed file with a backup. If the main file is damaged it uses the backup and tells you. If both are unreadable it stops trusting them, **leaves every shield that was up exactly as it was**, and waits for you.

Tap **Restore configuration**:

- If ScrollVow has its own copy of your schedules (it normally does, in its database), it shows how many schedules it will restore and asks you to confirm. The copy is restored exactly as last saved; it cannot be edited first. Restoring is not a way to choose a weaker setup.
- If there is no copy, it offers **Set up again**, which takes you through onboarding.

Pending changes that were waiting when the files were lost are not restored. Request them again if you still want them.

### A shield did not appear, or did not lift, on time

iOS delivers the start and end of a window when the phone is next used, so a few moments' lag is normal. If it is more than that:

1. Open ScrollVow once. It re-evaluates the schedule and applies whatever is due.
2. Check Home for **Needs attention**, and open **Protection health**. "Schedule boundaries it missed in a row" counts the starts and ends at which the background check was not seen to run.
3. If it keeps happening, turn on Settings → Developer diagnostics, reproduce it, and use **Share diagnostics**. The file contains states and counts, not your schedules or selections.

### Shields are up outside my schedule

If the clock or the time zone changed recently, this is deliberate: for up to 24 hours ScrollVow honours the schedule at both the old and the new reading, and Home says "Shields are being held while the clock or time zone settles". It ends without any action. Travellers will see this for a day after landing.

### History or statistics disappeared

The app's database holds history and a copy of the configuration. If the file is damaged it is set aside and a new one is created; the configuration is copied back from the engine and **protection is unaffected**, but recorded history is lost. Settings → Check local database runs SQLite's integrity check on demand.

### I am not sure what a schedule will do

Schedule → **Preview the next 7 days** lists the coming days hour by hour, with the changes that are waiting drawn from the moment they may take effect. The schedule editor has the same preview for a change you have not saved yet. It is what the rules say will happen, not a report of what the iPhone is doing.

### A vow I want to stop

Open the vow and choose **End early**. In Vow mode, and in Focus mode with a delay, the request waits for the vow's delay; until then the vow stays exactly as it is and the request can be cancelled. When it applies, the vow's schedules stop from that day on. Your other schedules and vows are not affected.

### A vow cannot be deleted

Only drafts and finished vows can be deleted. A vow that is in force is ended early first. A finished vow keeps its schedules for two days after its last day (a window that started on that day may still be running), then files them away.

### A vow ended or started on an unexpected day

Vow days are read cautiously. After the device clock or the time zone changes, a vow is treated as having more days left, not fewer, for up to a day. Check the date and time in the Settings app; the vow's page shows which day of the vow ScrollVow is counting.

### A list I want to delete cannot be deleted

A blocked list cannot be deleted while any schedule uses it, including a paused one. Move those schedules to another list first. Moving a schedule to a different list counts as removing protection unless the new list contains everything the old one does, so it follows the change delay.

### The app will not open

Shields that were up are held by iOS and remain. Restart the phone and try again. If it still fails, use the exit that always works, then reinstall. Reinstalling starts from onboarding: nothing is restored from a backup, and the partner PIN is not carried over.

### New phone, or reinstalling

ScrollVow keeps its data out of iCloud and computer backups on purpose, and does not sync. Set it up again on the new device.

## For developers

- All enforcement state is in the App Group container under `Library/Application Support/ScrollVow/` ([architecture.md](architecture.md) lists the files). Deleting the app removes it.
- If the policy file, its backup and the run-time state are all missing while a shield store is set, the engine does not take that for a fresh install. It leaves the shield and asks for recovery (scenario 28 in [acceptance-tests.md](acceptance-tests.md)).
- The Keychain record for the PIN can outlive an uninstall; the app clears it on the first launch of a fresh install.
- To reproduce "Configuration problem" on a development build, corrupt `policy.json` and `policy.backup.json` while a shield is up. The expected behaviour is that the shield stays and the app offers recovery.
- There is intentionally no debug switch that clears shields. During development, use the exit above or delete the app.
