# Physical-device acceptance tests

These fifty-nine scenarios decide whether ScrollVow does what it says. They can only be run on a real iPhone with a signed build that carries the Family Controls entitlement; the iOS Simulator cannot enforce shields.

## Status

**Not executed. None of the fifty-nine scenarios has been run.** No signed build and no iPhone were available to the project. Every "Result" below reads *Not executed* until someone runs it and records what they saw.

Rules for filling this in:

- Record a result only for a scenario you actually ran, on the build and device you name.
- Write what happened, including when it differs from "Expected". A surprising result is more useful than a pass.
- If iOS behaves differently from an assumption in [known-limitations.md](known-limitations.md), update that document in the same change.

### Run record

| Field | Value |
| --- | --- |
| Tester | — |
| Date | — |
| iPhone model | — |
| iOS version | — |
| ScrollVow version and build | — |
| How it was signed (development / TestFlight) | — |
| Apple Intelligence available on this device | — |

### Summary

| # | Scenario | Result |
| --- | --- | --- |
| 1 | Instagram during office hours | Not executed |
| 2 | YouTube during sleeping hours | Not executed |
| 3 | Facebook while ScrollVow is force-closed | Not executed |
| 4 | LinkedIn in aeroplane mode | Not executed |
| 5 | Restart during an active window | Not executed |
| 6 | Remove a blocked app from the list | Not executed |
| 7 | Shorten an active schedule | Not executed |
| 8 | Disable strict mode | Not executed |
| 9 | Change the device clock | Not executed |
| 10 | Change time zone | Not executed |
| 11 | Daylight-saving transition | Not executed |
| 12 | Overlapping schedules | Not executed |
| 13 | Overnight shift | Not executed |
| 14 | Weekend differences | Not executed |
| 15 | Revoke authorization | Not executed |
| 16 | Recover after authorization is restored | Not executed |
| 17 | Apple Intelligence unavailable | Not executed |
| 18 | Apple Intelligence offline | Not executed |
| 19 | Website restrictions | Not executed |
| 20 | Essential phone functions | Not executed |
| 21 | Two blocked lists at different hours | Not executed |
| 22 | Overlapping schedules on different lists | Not executed |
| 23 | No shield store left behind | Not executed |
| 24 | Protection health: evidence of a shield | Not executed |
| 25 | Protection health: findings and their remedies | Not executed |
| 26 | The seven-day preview against what happens | Not executed |
| 27 | Boundaries the background check missed | Not executed |
| 28 | Lost state does not lift a shield | Not executed |
| 29 | A vow shields only on its days | Not executed |
| 30 | Ending a vow early waits, then stops it | Not executed |
| 31 | Moving the date forward does not end a vow | Not executed |
| 32 | A focus session starts at once and ends on time | Not executed |
| 33 | FutureMe and the vow's day on the shield | Not executed |
| 34 | A restore brings a vow back as it was | Not executed |
| 35 | The change history records what happened | Not executed |
| 36 | A daily limit shields its list once iOS says it is used | Not executed |
| 37 | Changing a limit does not restart the day's count (iOS 17.4 and later) | Not executed |
| 38 | Raising a limit waits; a limit never lifts a schedule | Not executed |
| 39 | Calendar access is asked for once, and nothing is read without it | Not executed |
| 40 | Protecting a day shields its events | Not executed |
| 41 | A calendar change never removes protection by itself | Not executed |
| 42 | Calendar windows across a time-zone change | Not executed |
| 43 | A VowKey tag is needed to weaken protection | Not executed |
| 44 | A VowKey QR code, and a code that is not one | Not executed |
| 45 | One showing counts for one change, within two minutes | Not executed |
| 46 | Lost VowKeys are forgotten after 72 hours, not sooner | Not executed |
| 47 | Partner codes replace the PIN | Not executed |
| 48 | A partner code works once, in its own half-minute | Not executed |
| 49 | The approval history | Not executed |
| 50 | A shortcut starts a focus session, and only that | Not executed |
| 51 | An automation starts protection with nobody looking | Not executed |
| 52 | Check protection answers from the rules | Not executed |
| 53 | A backup is sealed, and a wrong passphrase opens nothing | Not executed |
| 54 | A restore on a new install asks for the apps again | Not executed |
| 55 | The widgets follow the day and name no schedule | Not executed |
| 56 | A plan made tonight holds tomorrow | Not executed |
| 57 | The week in review matches the history, and its line reaches the shield | Not executed |
| 58 | The Live Activity counts down to the end of a window and names no schedule | Not executed |
| 59 | A schedule stepped up grows a week later, and only then | Not executed |

Scenarios 21 to 28 were added with the reliability work (blocked lists, protection health, the preview), 29 to 35 with the commitment platform (vows, focus sessions, FutureMe, the change history), 36 to 42 with offline intelligence (daily limits, the calendar), 43 to 49 with behaviour (VowKey, VowPartner codes), 50 to 52 with the experience work (Shortcuts and Siri) and 53 and 54 with release preparation (encrypted backup). They are the only way to check the parts of it that automated tests cannot reach.

## Common setup

Unless a scenario says otherwise:

1. Install a signed build ([ios-signing.md](ios-signing.md)). Confirm with `tool/ci/verify_app_bundle.sh` and the entitlement check that all five bundles carry Family Controls.
2. Install and sign in to Instagram, YouTube, Facebook and LinkedIn (or any four apps you can recognise).
3. Complete onboarding: allow Screen Time access; **office hours** Monday–Friday 09:00–17:00; **sleeping hours** every day 23:00–07:00; select the four apps and at least one website; strict mode **on**; review and activate.
4. In Settings → Delay before a weakening change, choose the shortest delay (one hour) *before* running the strict-mode scenarios, so that they can be completed in a day. Shortening the delay is itself a delayed change, so set it during onboarding if you can.
5. Leave "Set Automatically" on for date and time except in scenarios 9 to 11.

To test at a convenient time, create a schedule that covers the present moment instead of waiting for 09:00. Adding protection applies immediately.

---

## 1. Open Instagram during office hours

**Steps.** During the office window, go to the Home Screen and open Instagram.

**Expected.**
- iOS shows a shield instead of the app, with ScrollVow's wording ("You chose to protect this time.") and exactly one button, **Go Back**. There is no "Ignore Limit", no "Ask for more time", no second button.
- Tapping **Go Back** closes the shield and returns to the Home Screen.
- In ScrollVow, Home shows **Active**, names "Office hours" and gives the end time. Because a shield has now been drawn, Home also says when iOS last drew one and the status is green (scenario 24 looks at this closely). Insights later shows a session for today and one recorded press of the shield button.

**Known limits.** The shield's layout is drawn by iOS. If the wording is iOS's default, the shield configuration extension did not run: note it.

**Result.** Not executed.

## 2. Open YouTube during sleeping hours

**Steps.** During the sleep window, open YouTube. Repeat once before midnight and once after.

**Expected.** Shielded both times. Home names "Sleep" and shows 07:00 as the end. At 07:00 (or the next time the phone is used after it) YouTube opens normally.

**Known limits.** iOS applies a boundary when the phone is next used; record how long after 07:00 the shield actually lifted.

**Result.** Not executed.

## 3. Open Facebook while ScrollVow is force-closed

**Steps.**
1. During a window, open the app switcher and swipe ScrollVow away.
2. Open Facebook.
3. Leave ScrollVow closed across the **end** of the window, then open Facebook again.
4. Leave ScrollVow closed across the **start** of the next window, then open Facebook again.

**Expected.** Shielded at step 2; not shielded at step 3; shielded at step 4 — all without ScrollVow being opened. This is the central claim of the design: iOS and the monitor extension do the work.

**Result.** Not executed.

## 4. Open LinkedIn while aeroplane mode is enabled

**Steps.** Turn on aeroplane mode (Wi-Fi off too). During a window open LinkedIn. Then open ScrollVow and visit every tab; edit a schedule to add ten minutes; open Insights.

**Expected.** LinkedIn is shielded. Every ScrollVow screen works; nothing shows a loading spinner that never ends or a network error.

**Result.** Not executed.

## 5. Restart the iPhone during an active protection period

**Steps.**
1. During a window, restart the phone.
2. After unlocking, **without opening ScrollVow**, open a blocked app.
3. Still without opening ScrollVow, wait past the end of the window and try again.

**Expected.** Shielded at step 2; not shielded at step 3. When ScrollVow is opened afterwards it shows a consistent state and no configuration error.

**Known limits.** Unverified assumption: ManagedSettings stores and DeviceActivity monitoring persist across restart.

**Result.** Not executed.

## 6. Attempt to remove a blocked application from the protection list

**Steps.**
1. Settings → Blocked apps and websites. In Apple's picker, deselect Instagram and add one new app. Confirm.
2. Read what ScrollVow says. Open Instagram and the newly added app during a window.
3. Look at the Schedule tab's pending changes.
4. Cancel the pending change; repeat step 1; this time wait out the delay, open ScrollVow, and try Instagram again.
5. If a partner PIN is set, repeat step 1 and confirm that the PIN is requested first and that a wrong PIN is refused.

**Expected.**
- After step 1 the app says the removal will take effect after the delay. Instagram **stays shielded**; the newly added app is shielded **immediately**.
- The pending change is listed with the time it becomes effective, and can be cancelled.
- After the delay, the removal applies the next time ScrollVow is opened; Instagram then opens during a window.
- The correct PIN does not shorten the wait.

**Also try.** Turn on "Refuse app deletion during protected hours" and, during a window, try to delete ScrollVow and another app from the Home Screen. Record exactly what iOS does. Unverified under individual authorization.

**Result.** Not executed.

## 7. Attempt to shorten an active schedule

**Steps.** During the office window, edit Office hours to end two hours earlier. Then, separately, try: removing a weekday; disabling the schedule; deleting it. Finally lengthen the schedule by an hour.

**Expected.** Each shortening is described as a reduction with the number of minutes per week it removes, and becomes a pending change; today's window still ends at the original time. Lengthening applies at once with no confirmation of delay. A second request for the same schedule replaces the first pending change and restarts its wait.

**Result.** Not executed.

## 8. Attempt to disable strict mode

**Steps.** Settings → Strict mode → turn off. Then immediately try to shorten a schedule.

**Expected.** Turning strict mode off is itself scheduled for after the delay. Until it applies, strict mode is shown as on and the schedule change is still delayed. Cancelling the pending change keeps strict mode on.

**Result.** Not executed.

## 9. Attempt to modify the device clock

**Steps.**
1. During a window, turn off Settings → General → Date & Time → Set Automatically and move the time to outside the window. Open a blocked app without opening ScrollVow. Then open ScrollVow.
2. Create a pending reduction (for example scenario 7), then move the clock forward by two days. Open ScrollVow.
3. Repeat step 2 but restart the phone after moving the clock, then open ScrollVow.
4. Restore automatic time.

**Expected.**
- Step 1: once ScrollVow or its extension runs, shields are held; Home explains that shields are being held while the clock settles. Record what happens *before* either runs — iOS's own interval handling follows the device clock.
- Step 2: the pending change is **not** applied. Its progress reflects real elapsed time, not the clock.
- Step 3: the pending change is still not applied, because the uptime since restart is short. This is the documented weak point: record precisely what is and is not held.

**Known limits.** See "The clock" in [known-limitations.md](known-limitations.md).

**Result.** Not executed.

## 10. Travel across time zones

**Steps.** During a window, change the time zone (turn off Set Automatically and pick a city several hours away) so that the new local time is outside the window. Open a blocked app; open ScrollVow. Check again 24 hours later.

**Expected.** Shields are held: for 24 hours the schedule is honoured in both the old and the new zone, and the dashboard says so. After 24 hours only the new zone's hours apply. Changing back to the original zone within the day ends the grace period.

**Result.** Not executed.

## 11. Test daylight saving time transitions

**Steps.** Either wait for a real transition, or set the device to a zone and date just before one (which will also trigger the clock-change handling of scenario 9 — note that when interpreting the result). Use the sleep schedule 23:00–07:00.

**Expected.**
- Spring forward: the window still ends when the clock shows 07:00 (it is one real hour shorter).
- Fall back: the window still ends when the clock shows 07:00 (one real hour longer), and the repeated hour is shielded both times.
- No gap, no shield left up after 07:00, no duplicate session in Insights.

**Result.** Not executed.

## 12. Test overlapping office and sleep schedules

**Steps.** Add a study schedule 16:00–18:00 on weekdays, overlapping the end of office hours. Observe at 16:30, 17:00 and 18:00. Then make an office window and the sleep window overlap and repeat around the boundary.

**Expected.** At 17:00, when office hours end, the apps **stay shielded** because the study window is still active; they are released at 18:00. Home lists both schedules while both are active and shows the later end time. Both schedules here block the main list, so nothing is released until the last of them ends. Scenario 22 repeats this with two different lists.

**Result.** Not executed.

## 13. Test an overnight shift

**Steps.** Create a custom schedule 22:00–06:00 on Monday to Friday. Check a blocked app on Monday at 23:00, Tuesday at 02:00, Tuesday at 07:00, Saturday at 02:00 and Saturday at 23:00.

**Expected.** Shielded Monday 23:00 and Tuesday 02:00; not at Tuesday 07:00; shielded Saturday 02:00 (Friday's window runs into Saturday); not shielded Saturday 23:00 (Saturday is not a start day). The weekly timeline draws the window across midnight.

**Known limits.** Unverified assumption: DeviceActivity accepts a repeating interval whose end is earlier than its start.

**Result.** Not executed.

## 14. Test weekend schedule differences

**Steps.** Keep office hours on weekdays only. Add a weekend schedule, Saturday and Sunday 10:00–12:00. Check Saturday at 09:30, 10:30 and 14:00, and Monday at 10:30.

**Expected.** Saturday: open at 09:30, shielded at 10:30, open at 14:00. Monday 10:30: shielded by office hours. Home's "next" line names the right schedule on Friday evening.

**Result.** Not executed.

## 15. Test authorization revocation

**Steps.** During a window, open the Settings app → Screen Time, find ScrollVow among the apps with Screen Time access and turn it off. Open a blocked app. Open ScrollVow.

**Expected.**
- The blocked app opens: iOS lifts every shield when access is revoked. This is a platform limit, not a bug.
- ScrollVow does **not** show "Active". Home shows that Screen Time access is required and says nothing is being blocked. An "authorization lost" event is recorded.
- Record whether iOS shows an authorization prompt when ScrollVow is opened in this state.

**Result.** Not executed.

## 16. Test protection recovery after authorization is restored

**Steps.** From the state at the end of scenario 15, tap the button to allow access again and approve. Follow what the app asks. Then open a blocked app during a window.

**Expected.** After approval the app explains that the earlier selection is no longer valid (iOS voids the tokens on revocation) and asks you to choose apps again. Once chosen, protection resumes without repeating onboarding; schedules and strict-mode settings are intact; the app is shielded.

**Result.** Not executed.

## 17. Test unavailable Apple Intelligence

**Steps.** Use a device or state where the model is unavailable: iOS 17 or 18; unsupported hardware; Apple Intelligence switched off; or ScrollVow's own AI switch off. Visit onboarding's routine entry, Insights, the assistant and Settings → shield messages.

**Expected.** The app launches and blocks normally. Each AI entry point explains in words why it is unavailable. Hours can be entered by hand; Insights shows the computed summary and suggestions; the assistant answers its built-in questions; built-in shield messages are used. Nothing crashes, and nothing spins forever.

**Result.** Not executed.

## 18. Test offline AI inference after model setup

**Steps.** On a supported device with Apple Intelligence on and the model downloaded: turn on ScrollVow's AI switch, then enable aeroplane mode. Describe a routine in words; generate a weekly insight; ask the assistant a question; generate shield messages. If possible, watch the device's network activity while doing so.

**Expected.** Each feature responds while offline. A described routine appears as a proposal to review, not as an applied change. A proposal that would reduce protection is delayed like any other change. No network connection is opened by ScrollVow.

**Result.** Not executed.

## 19. Test website restrictions

**Steps.** With at least one domain selected, during a window open it in Safari, in Safari private browsing, on a subdomain, in a second browser, and through a link inside another app.

**Expected.** Safari shows the shield for the domain in normal and private browsing. Record the behaviour for subdomains, for other browsers and for in-app browsers; those results define what "website protection" really covers and belong in [known-limitations.md](known-limitations.md).

**Result.** Not executed.

## 20. Test preservation of essential phone functionality

**Steps.** During a window with many apps and categories selected (but not Phone or Messages): place a call; send a message; open the emergency-call screen from the lock screen (do not place the call); use Camera, Maps, Wallet and Settings; receive a call; let an alarm fire. Open ScrollVow's Recovery screen.

**Expected.** All of these work. ScrollVow shields only what was selected. The Recovery screen explains how to stop all blocking through the Settings app.

**Result.** Not executed.

## 21. Two blocked lists at different hours

**Setup.** Schedule → Blocked lists → Add. Name the list "Social" and choose two apps for it that are **not** on the main list. Add a schedule for a time that does not overlap office hours (for example 18:00–20:00 on weekdays) and, under **Blocks**, choose "Social".

**Steps.** During office hours open a main-list app and a "Social" app. During the evening schedule open both again.

**Expected.**
- Office hours: the main-list app is shielded; the "Social" app opens.
- Evening: the "Social" app is shielded; the main-list app opens.
- The Schedule tab shows "Blocks “Social”" under the evening schedule. Home names the schedule that is active each time.

**Known limits.** Unverified assumption: iOS combines several named `ManagedSettings` stores of one app as Apple's documentation describes.

**Result.** Not executed.

## 22. Overlapping schedules on different lists

**Steps.** Change the evening schedule from scenario 21 so that it starts at 16:00, overlapping the last hour of office hours. Observe at 16:30, at 17:05 and after the evening schedule ends. Then open the preview (Schedule → Preview the next 7 days) and read what it says about 17:00.

**Expected.**
- 16:30: apps on both lists are shielded.
- 17:05: office hours have ended. Main-list apps open; "Social" apps are still shielded. One list ending does not release the other.
- The preview says that office hours end at 17:00 but the evening schedule continues, and that what only office hours blocks is released then.

**Result.** Not executed.

## 23. No shield store left behind

**Steps.**
1. While the evening schedule is active, edit it and move it to the main list. Read what the app says. Wait out the delay if one is imposed, then open ScrollVow.
2. With no schedule using "Social", delete the list (Schedule → Blocked lists → Delete).
3. Open the apps that were on "Social" during a window, and outside one.
4. If you have a build from before blocked lists existed: install it, activate protection, then update to this build during a protected window and open ScrollVow once.

**Expected.**
- Step 1: moving a schedule to another list is treated as removing protection (unless the new list contains everything the old one does), so it waits for the delay. Until then the "Social" apps stay shielded.
- Step 2: the delete button is unavailable while any schedule, even a paused one, uses the list. Once nothing uses it, deleting applies at once.
- Step 3: after the list is deleted, its apps open at all times. Nothing that was only on "Social" stays shielded. Protection health does not report shield settings that no schedule calls for.
- Step 4: after the update the main list is shielded as before. Once ScrollVow has been opened, Protection health does not report shield settings left by an earlier version.

**Known limits.** Before iOS 26.5 an app cannot list the shield stores it has configured. ScrollVow therefore uses a fixed set of nine store names and visits all of them at every check. This scenario is what shows whether that is enough.

**Result.** Not executed.

## 24. Protection health: evidence of a shield

**Steps.**
1. At the start of a window, **before opening any blocked app**, open ScrollVow → Home → Protection health.
2. Go to the Home Screen and open a blocked app, so that iOS draws the shield. Tap **Go Back**.
3. Return to Protection health and tap **Check again**. Look at Home as well.
4. Wait for the window to end and for the next one to begin. Open Protection health again without opening a blocked app.

**Expected.**
- Step 1: the state is "Configured and active". The plan line says something should be blocked; the records line says the settings read back as planned; the last line says iOS has **not** been seen to draw a shield yet and that this is normal. Home says **Active** and is **not** green.
- Step 3: the last line now says iOS drew a shield at the time of step 2, during this protected stretch. "Shields drawn by iOS" has gone up. Home is green and says when iOS last drew a shield.
- Step 4: the last line says the last shield was drawn before this stretch began and that none has been seen since. Home is not green.

**Record.** Whether the count goes up once per shield shown, or less often (iOS may cache a shield's appearance). That decides how the evidence should be worded.

**Result.** Not executed.

## 25. Protection health: findings and their remedies

**Steps.** For each row, cause the condition, open Protection health, read the finding, use its button, and tap **Check again**.

| Condition | How to cause it |
| --- | --- |
| Access revoked | Settings app → Screen Time → turn off ScrollVow's access |
| A list a schedule uses is empty | Create a list, give it to a schedule, choose nothing for it |
| A change has finished waiting | Request a reduction with the shortest delay; leave ScrollVow closed until after it is due; open ScrollVow and go straight to Protection health |

**Expected.**
- Access revoked: "Awaiting authorization"; the records line says "Not checked"; the finding says access was turned off and that the blocked lists were cleared. **Allow Screen Time access** asks iOS again. Afterwards each list that a schedule uses asks to be chosen again.
- Empty list: "Degraded"; the finding names the list; **Choose what to block** opens Apple's picker for that list, not for the main one.
- Finished waiting: by the time the screen is shown the change has been applied, because opening ScrollVow applies what is due. Record whether the finding is ever visible.
- In every case the state returns to "Configured and active" or "Scheduled" once the cause is removed, and **Export diagnostics** opens the share sheet only when tapped.

**Result.** Not executed.

## 26. The seven-day preview against what happens

**Steps.**
1. Open Schedule → Preview the next 7 days. Write down, for today and tomorrow, the hours it lists and anything under "Worth knowing" and "Changes that are waiting".
2. Request a reduction (for example shorten office hours) and open the preview again.
3. Over the two days, note when a blocked app is in fact shielded and released, and when the waiting change takes effect.
4. In the schedule editor, change the hours and tap **Preview the next 7 days** without saving. Go back.

**Expected.**
- The screen is headed "Expected, not observed" and says it is a preview, not a report.
- The shielded and released times seen in step 3 match the listed hours, give or take the moment iOS delivers a boundary.
- The waiting change is listed with the earliest time it may take effect, and the days after that time are drawn with it applied. It takes effect when ScrollVow is next opened after that time, not before.
- Step 4 shows the draft's hours, says the days are drawn as if the change were in force, and saves nothing. Back returns to the editor with the edits intact.

**Also try.** With the device set to a week that contains a daylight-saving change (see scenario 11 for the caveat), the preview names the day, the hour that is skipped or repeated, and how many protected minutes are lost or gained.

**Result.** Not executed.

## 27. Boundaries the background check missed

**Steps.**
1. Note the next two window boundaries. Shortly before the first, switch the iPhone off. Switch it on after both have passed and unlock it, without opening ScrollVow.
2. Open a blocked app and note whether the shield matches what the schedule says for this moment.
3. Open ScrollVow → Protection health.
4. Tap **Register schedules again** if it is offered, then **Check again**.

**Expected.**
- Step 2: record what iOS does on its own after a restart. This is the behaviour the design depends on and it has never been observed.
- Step 3: opening ScrollVow brings the shields up to date. Protection health reports how many schedule boundaries in a row the background check missed: as information for one or two, as a warning with a remedy from three.
- Step 4: the count returns to zero.

**Record.** The value of "Background check last ran" before and after, and whether boundaries are missed in ordinary use with the phone left locked.

**Result.** Not executed.

## 28. Lost state does not lift a shield

For a development build, with access to the app's App Group container.

**Steps.**
1. During a window, with a shield up, delete `runtime.json` from the container. Open a blocked app, then open ScrollVow.
2. During a window, delete `policy.json`, `policy.backup.json` and `runtime.json` together. Open a blocked app, then open ScrollVow.
3. Tap **Restore configuration** and confirm.

**Expected.**
- Step 1: the app is still shielded. ScrollVow shows the active state; nothing was cleared.
- Step 2: the app is **still shielded**. ScrollVow does not take the missing files for a fresh install, because a shield store is set. It shows "Configuration problem", Protection health shows "Recovery required", and both offer to restore.
- Step 3: the schedules and blocked lists come back as last saved, with the lists' names. Changes that were waiting are not restored.

**Result.** Not executed.

---

## 29. A vow shields only on its days

**Setup.** Office hours on the main list. A list "Evenings" holding Instagram, with nothing else using it.

**Steps.**
1. On the Vows tab, write a vow "Evenings" starting **tomorrow** for 7 days, Vow mode, delay 1 hour. Add a schedule 19:00 to 22:00 every day on the "Evenings" list. Make the vow.
2. This evening at 20:00, open Instagram.
3. Tomorrow at 20:00, open Instagram.
4. On the vow's eighth day after its last day (day 9 from now) at 20:00, open Instagram. Then, two days after its last day, open the vow.

**Expected.**
- Step 2: Instagram opens. The vow is "Starts tomorrow"; its schedule blocks nothing before its first day.
- Step 3: Instagram is shielded. The shield names the schedule and says "Day 1 of your 7-day vow."; it does not show the vow's name.
- Step 4: Instagram opens; the vow is "Completed all 7 days". Two days after its last day its schedule appears under the vow as filed away, and the Schedule tab no longer lists it.

**Result.** Not executed.

---

## 30. Ending a vow early waits, then stops it

**Setup.** The vow from scenario 29, in force, with Instagram shielded at 20:00.

**Steps.**
1. At 19:30, open the vow, choose **End early** and confirm, then **Schedule the change**.
2. At 20:00, open Instagram.
3. After 20:30, open ScrollVow, then at 21:00 open Instagram. The next day at 20:00, open Instagram.

**Expected.**
- Step 1: the vow shows "Ending early" and a waiting change of 1 hour; nothing else changes. The change history lists it as "Requested, waiting".
- Step 2: Instagram is still shielded: the vow is still in force while the request waits.
- Step 3: after ScrollVow is opened past the wait, the vow is "Ended early". The window that started today keeps shielding until 22:00; the next day Instagram opens. Office hours and other vows are unaffected.

**Result.** Not executed.

---

## 31. Moving the date forward does not end a vow

**Setup.** A vow in force whose last day is tomorrow, with an evening schedule.

**Steps.**
1. In the Settings app, turn off automatic date and time and move the date forward three days. Open ScrollVow and try to delete the vow.
2. Open a blocked app during the vow's evening hours by the real time.
3. Put the date back and turn automatic time on again.

**Expected.**
- Step 1: the vow is still in force (not "Completed") and deleting it is refused. Protection health may report a suspicious clock.
- Step 2: the app is shielded (the schedule is evaluated at the trusted time as well).
- Step 3: nothing has changed about the vow.
- Record what happens if the moved clock is left in place for more than a day: the documented gap is that it is then believed (see [known-limitations.md](known-limitations.md#vows)).

**Result.** Not executed.

---

## 32. A focus session starts at once and ends on time

**Steps.**
1. Outside every schedule, open Vows → **Focus now**, choose 25 minutes, keep "Hold me to it" on, and start.
2. Immediately open a blocked app.
3. Open the session's vow and try **End early**.
4. After the session's end time, open the blocked app without opening ScrollVow first.

**Expected.**
- Step 2: the app is shielded within a few seconds of starting.
- Step 3: the request waits an hour, longer than the session.
- Step 4: the app opens: the monitor extension lifted the shield at the scheduled end.
- Starting another session the next day clears the finished one from the Vows list.

**Result.** Not executed.

---

## 33. FutureMe and the vow's day on the shield

**Setup.** A vow in force with an evening schedule, and one message for any time in Settings.

**Steps.**
1. On the vow's page, under **Messages from you**, add "Tonight is for the people you love."
2. During the vow's hours, open a blocked app. Outside them, during office hours, open a blocked app.

**Expected.**
- During the vow: the shield shows "Day N of your M-day vow." and the vow's line. The vow's name and its reason are not shown.
- During office hours: the shield shows the message for any time, and nothing about the vow.

**Result.** Not executed.

---

## 34. A restore brings a vow back as it was

For a development build, with access to the app's App Group container.

**Steps.**
1. With a vow in force, delete `policy.json`, `policy.backup.json` and `runtime.json` from the container. Open ScrollVow and tap **Restore configuration**.

**Expected.**
- The vow comes back in force, with its days, mode, delay and schedules, and its state is what it was. Ending it early still waits for its delay.

**Result.** Not executed.

---

## 35. The change history records what happened

**Steps.**
1. Make a vow, add an hour to a schedule, request a reduction that waits, cancel it, and request another that waits until it applies.
2. Open Settings → **Change history**, then the vow's page.
3. Share diagnostics and read the file.

**Expected.**
- Each request appears once, with what became of it: applied, requested and waiting (with the reason and the delay), cancelled, applied after the wait. The vow's page shows the entries for the vow and its schedules.
- The diagnostics file gives only the number of history entries and the vows' states, never names or reasons.

**Result.** Not executed.

---

## 36. A daily limit shields its list once iOS says it is used

**Setup.** A list "Social" holding Instagram, used by no schedule. No schedule active for the next hour.

**Steps.**
1. Under Schedule → **Daily limits**, set "Social" to 5 minutes a day.
2. Use Instagram for about six minutes, in one go or in several.
3. Open Instagram again. Open ScrollVow's Home tab.
4. After midnight, open Instagram without opening ScrollVow first.

**Expected.**
- Step 1: applies at once, no wait.
- Step 3: Instagram is shielded within a minute or so of the fifth minute. Home says "Daily limit reached" and names "Social". Record how long after the fifth minute the shield appeared.
- Step 4: Instagram opens: the midnight callback lifted the shield.

**Result.** Not executed.

---

## 37. Changing a limit does not restart the day's count (iOS 17.4 and later)

**Setup.** "Social" with a limit of 15 minutes, on a phone with iOS 17.4 or later.

**Steps.**
1. Use Instagram for 10 minutes.
2. Lower the limit to 10 minutes.
3. Open Instagram.
4. Repeat on a phone with iOS 17.0 to 17.3, if one is available, and record the difference.

**Expected.**
- Step 3, iOS 17.4 and later: Instagram is shielded at once or within a minute, because the time already spent counts (`includesPastActivity`).
- Step 4, before iOS 17.4: the count may start again from the change, which [known-limitations.md](known-limitations.md#daily-limits) says. Record what happens.

**Result.** Not executed.

---

## 38. Raising a limit waits; a limit never lifts a schedule

**Setup.** Strict mode on, delay 1 hour. "Social" with a limit of 5 minutes, already reached today. Office hours shielding the main list now.

**Steps.**
1. Raise the limit to 60 minutes and confirm **Schedule the change**.
2. Open Instagram.
3. Remove the limit (it waits too), then cancel the request.
4. During office hours, open an app on the main list.

**Expected.**
- Step 1: "This change will wait"; the limit's tile says "Change waiting".
- Step 2: Instagram is still shielded.
- Step 4: the main list is shielded as before; the limit changed nothing about it.

**Result.** Not executed.

---

## 39. Calendar access is asked for once, and nothing is read without it

**Steps.**
1. Open Schedule → **Calendar**. Tap **Allow calendar access** and allow Full Access.
2. Choose one calendar. Read the list of the next seven days.
3. In the Settings app, turn calendar access off for ScrollVow. Open the Calendar screen again.

**Expected.**
- Step 1: iOS asks once, with ScrollVow's explanation.
- Step 2: only events from the chosen calendar appear; all-day events say they are not protected.
- Step 3: the screen says LifeSync cannot read the calendar and offers **Open Settings**. Protection already set up from the calendar is unchanged.

**Result.** Not executed.

---

## 40. Protecting a day shields its events

**Setup.** A calendar event today from 14:00 to 15:00, buffers of 10 minutes, "Removing it waits an hour" on.

**Steps.**
1. On the Calendar screen, tap **Protect** for today.
2. At 13:55, open a blocked app. At 15:15, open it again.
3. Open the Vows tab and the schedule preview.

**Expected.**
- Step 1: a vow "Calendar, …" appears, in force for today only.
- Step 2: shielded at 13:55; opens at 15:15.
- Step 3: the vow and its window 13:50 to 15:10 appear; the preview shows the window today only.

**Result.** Not executed.

---

## 41. A calendar change never removes protection by itself

**Setup.** The day protected in scenario 40, before 13:50.

**Steps.**
1. In the Calendar app, delete the 14:00 event. Do not open ScrollVow.
2. At 13:55, open a blocked app.
3. Open the Calendar screen in ScrollVow. Tap **End** for today and **Schedule the change**.

**Expected.**
- Step 2: still shielded: ScrollVow changed nothing.
- Step 3: the day says "Calendar changed"; ending it waits an hour, and the window keeps shielding until then.

**Result.** Not executed.

---

## 42. Calendar windows across a time-zone change

**Setup.** A day protected from the calendar with an event at 18:00.

**Steps.**
1. Change the phone's time zone by a few hours (Settings → General → Date & Time).
2. Open a blocked app at 18:00 in the new zone and at 18:00 in the old one.

**Expected.**
- As for any schedule: for 24 hours after the zone change, windows are honoured in both zones ([threat-model.md](threat-model.md)). Record what the Calendar screen says about the event, whose time EventKit reports in the new zone.

**Result.** Not executed.

---

## 43. A VowKey tag is needed to weaken protection

**Setup.** Protection active with office hours. An NFC tag that holds an NDEF record (any text or link written with another app). Settings → VowKeys → Add, NFC tag, named "Fridge tag", scanned.

**Steps.**
1. Delete office hours.
2. When asked, choose Cancel instead of scanning.
3. Delete office hours again and scan the tag.

**Expected.**
- Step 1 explains the delay, then asks for the VowKey.
- After step 2 nothing is scheduled and office hours are unchanged.
- After step 3 the deletion is scheduled for after the change delay, exactly as without a VowKey. The shield stays up until then.
- Adding a schedule or a longer window asks for no key.

**Result.** Not executed.

---

## 44. A VowKey QR code, and a code that is not one

**Setup.** As 43, with a printed QR code added as a second VowKey. Any other QR code to hand.

**Steps.**
1. Request a weakening change and scan the other QR code.
2. Request it again and scan the registered QR code.
3. Deny ScrollVow camera access in Settings, then request a weakening change and choose the QR code.

**Expected.**
- Step 1: "That is not one of your VowKeys."; nothing is scheduled.
- Step 2: the change is scheduled, with its delay.
- Step 3: ScrollVow says camera access is off, and nothing is scheduled. The NFC tag still works.

**Result.** Not executed.

---

## 45. One showing counts for one change, within two minutes

**Setup.** As 43.

**Steps.**
1. Settings → VowKeys → remove a key: scan the tag when asked, then wait three minutes before anything else.
2. Separately, request a weakening change, scan the tag, and in the same minute request a second one.

**Expected.**
- Step 1 removes the key at once after the scan.
- In step 2 the first change is scheduled; the second asks for the VowKey again.
- A scan left unused for more than two minutes is asked for again.

**Result.** Not executed.

---

## 46. Lost VowKeys are forgotten after 72 hours, not sooner

**Setup.** As 43.

**Steps.**
1. Settings → VowKeys → I lost my VowKeys → Forget in 72 hours.
2. Move the date forward three days in Settings → General → Date & Time, then open VowKeys.
3. Put the date back. After 72 real hours, open VowKeys again.
4. Separately: request a reset, then scan the tag to add another key.

**Expected.**
- Step 1 shows when the keys will be forgotten; until then a weakening change still asks for a key.
- Step 2: the keys are still there, because the monotonic clock has not moved three days.
- Step 3: the keys are gone and weakening changes no longer ask for one.
- Step 4: adding a key withdraws the waiting reset.
- Record what happens if the phone is restarted during the wait: the design then judges by the wall clock alone ([known-limitations.md](known-limitations.md#vowkey)).

**Result.** Not executed.

---

## 47. Partner codes replace the PIN

**Setup.** A partner PIN is set. The partner has an authenticator app (any: Apple Passwords, Google Authenticator, 1Password and the like) on their own phone.

**Steps.**
1. Settings → Partner codes. Enter the current PIN.
2. Let the partner scan the QR code, then type the code their app shows.
3. Try to remove a blocked list from a schedule.

**Expected.**
- Step 1 refuses a wrong PIN and shows nothing.
- Step 2: a wrong code keeps the sheet open; the right one closes it and Settings says codes are in use. Cancelling at any point leaves the PIN in force.
- Step 3 asks for "Code from your partner"; the partner's current code approves it, and the change still waits for its delay.

**Result.** Not executed.

---

## 48. A partner code works once, in its own half-minute

**Setup.** As 47, codes in use.

**Steps.**
1. Approve a weakening change with a code. Immediately request another with the same code.
2. Wait two minutes and use the code the partner read out two minutes ago.
3. Turn aeroplane mode on and use the partner's current code.

**Expected.**
- Steps 1 and 2 are refused as wrong codes.
- Step 3 works: nothing needs a connection.

**Result.** Not executed.

---

## 49. The approval history

**Setup.** As 47, after scenarios 47 and 48.

**Steps.** Settings → Approval history.

**Expected.**
- Each check appears, newest first, with its time, whether it was by code or PIN, whether it was approved, wrong or locked out, and what kind of change it was for.
- No code or PIN is shown anywhere.

**Result.** Not executed.

---

## 50. A shortcut starts a focus session, and only that

**Setup.** Protection active, the main list holds at least one app.

**Steps.**
1. Open the Shortcuts app, add ScrollVow's **Start a focus session** with 5 minutes, and run it.
2. Open a blocked app. Open ScrollVow, Vows.
3. In the Shortcuts app, look for any ScrollVow action that ends a session, removes a schedule or lowers a limit.

**Expected.**
- Step 1 answers "Focus session started. Your main list is blocked until …" without opening ScrollVow.
- Step 2: the app is shielded; the session is listed under Vows like one started in the app, and ends after 5 minutes.
- Step 3: there is none.

**Result.** Not executed.

---

## 51. An automation starts protection with nobody looking

**Setup.** As 50.

**Steps.**
1. In Shortcuts, Automation, make a personal automation (a time of day two minutes ahead, or when a Focus such as Work turns on) that runs **Start a focus session**, set to run without asking.
2. Lock the phone and wait for it to run.

**Expected.**
- The session starts while the phone is locked or ScrollVow is closed, and the main list is shielded.
- Record whether iOS asks for confirmation the first time, and whether the result appears as a notification.

**Result.** Not executed.

---

## 52. Check protection answers from the rules

**Setup.** As 50, office hours 09:00 to 17:00.

**Steps.**
1. During office hours, say "Am I protected in ScrollVow" to Siri.
2. Outside every schedule, ask again.

**Expected.**
- Step 1: "Protected right now by Office hours."
- Step 2: "Not protected right now: no schedule is running."
- Neither answer claims that iOS is drawing a shield.

**Result.** Not executed.

---

## 53. A backup is sealed, and a wrong passphrase opens nothing

**Setup.** Protection active with a vow, a named list and a shield message.

**Steps.**
1. Settings, Back up. Enter a passphrase twice and save the file to Files.
2. Open the file in a text viewer.
3. Delete ScrollVow and install it again. On the welcome screen, Restore from a backup; choose the file; enter a wrong passphrase.

**Expected.**
- Step 1 offers the share sheet; nothing is sent until a destination is chosen.
- Step 2 shows a JSON envelope (`scrollvow-backup`, salt, sealed data) and no schedule names, vow names or messages.
- Step 3: "That passphrase does not open this backup."; nothing changes.

**Result.** Not executed.

---

## 54. A restore on a new install asks for the apps again

**Setup.** After 53.

**Steps.**
1. Enter the right passphrase.
2. Try to restore before allowing Screen Time access and before choosing apps.
3. Allow access, choose apps, tick the confirmation and restore.

**Expected.**
- Step 1 lists what the backup holds.
- Step 2: Restore and activate stays disabled.
- Step 3: the app leaves onboarding; schedules, the vow with its days, the list names, the daily limit and the shield message are back. The partner PIN or codes and VowKeys are not, and Settings says so by offering to set them up.

**Result.** Not executed.

---

## 55. The widgets follow the day and name no schedule

**Setup.** Protection active; office hours named something personal, such as "Thesis".

**Steps.**
1. Add the small ScrollVow widget to the Home Screen and the rectangular one to the Lock Screen.
2. Watch them across the start and end of a window without opening ScrollVow.
3. Change a schedule in the app and go back to the Home Screen.

**Expected.**
- Step 1: "Office hours, until …" inside a window; "Free, Office hours at …" outside. "Thesis" appears nowhere.
- Step 2: both widgets change within a minute or so of each boundary.
- Step 3: the widgets show the new plan.

**Result.** Not executed.

---

## 56. A plan made tonight holds tomorrow

**Setup.** Protection active; the main list holds at least one app.

**Steps.**
1. In the evening, Vows, Plan tomorrow. Keep 09:00 to 12:00, add a block, write "Finish the chapter draft", keep Hold me to it on, and protect.
2. The next morning at 09:00, open a blocked app.
3. Try to remove a block from the plan.

**Expected.**
- Step 1 says tomorrow is planned; the plan is listed under Vows as starting later.
- Step 2: the app is shielded and the shield shows "Finish the chapter draft".
- Step 3 waits an hour (and needs the partner or a VowKey where those are set up).

**Result.** Not executed.

---

## 57. The week in review matches the history, and its line reaches the shield

**Setup.** Protection has been active for at least a week, with at least one shield tap, one entry in Instead of scrolling, and one weakening change requested and cancelled during its wait.

**Steps.**
1. Insights, Week in review.
2. Compare each number with Settings, Change history and Home, Instead of scrolling.
3. Write "Read before bed" under Next week and put it on the blocked-app screen.
4. Open a blocked app during a protected window.

**Expected.**
- Step 1 names the seven days and says, in sentences, what was recorded, with a comparison to the week before where there is one.
- Step 2: the counts agree with the history; nothing appears that was not recorded.
- Step 4: the shield can show "Read before bed" among its messages.

**Result.** Not executed.

---

## 58. The Live Activity counts down to the end of a window and names no schedule

**Setup.** Protection active; an office schedule named "Acme crunch" from now until two hours from now. Live Activities allowed for ScrollVow in iOS Settings.

**Steps.**
1. Open ScrollVow during the window, then lock the phone.
2. On a phone with a Dynamic Island, unlock and go to the Home Screen.
3. Shorten the window by an hour (it waits its delay), then lengthen it by an hour and open ScrollVow again.
4. Wait for the window to end, then open ScrollVow.
5. Turn Live Activities off for ScrollVow in iOS Settings and open ScrollVow during a window.

**Expected.**
- Step 1: the Lock Screen shows "Protected", "Office hours", the end time and a countdown. "Acme crunch" appears nowhere.
- Step 2: the Dynamic Island shows the shield and the countdown.
- Step 3: the countdown follows the new end once it applies; a change still waiting does not move it.
- Step 4: past the end it says it ended; once ScrollVow is opened it disappears.
- Step 5: nothing is shown.

**Result.** Not executed.

---

## 59. A schedule stepped up grows a week later, and only then

**Setup.** Protection active; strict mode on; a schedule "Evening" every day 20:00 to 21:00.

**Steps.**
1. Open Evening, Step up gradually; choose 15 minutes, Start earlier, until 2 h; start.
2. Open ScrollVow again the same day and the next day.
3. Set nothing on the clock. Seven days after step 1, open ScrollVow.
4. At 19:50 that day, open a blocked app.
5. Stop stepping up.

**Expected.**
- Step 2 changes nothing.
- Step 3: Evening reads 19:45 to 21:00, applied without a wait, and the change history records it.
- Step 4: the app is shielded.
- Step 5: Evening keeps 19:45 to 21:00 and grows no further.

**Result.** Not executed.

---

## Additional checks worth recording

| Check | Expected | Result |
| --- | --- | --- |
| Launch on iOS 17 and on iOS 18 | Launches; AI reported as needing iOS 26 | Not executed |
| Delete and reinstall | Starts at onboarding; no partner PIN and no VowKey carried over | Not executed |
| Delete ScrollVow while a shield is up, then reinstall | Record what iOS does with the shields when the app is deleted, and whether any shield is up after reinstalling and before onboarding. If one is, ScrollVow must show a configuration problem, not a fresh install | Not executed |
| VoiceOver on Protection health, the preview and Blocked lists | Each evidence line, each finding with its button and each day of the preview is read as one item | Not executed |
| Five wrong partner PINs | Locked out; the wait is shown; restarting the phone does not clear it | Not executed |
| Forgotten-PIN recovery | Scheduled for at least 72 hours later; cancellable | Not executed |
| VoiceOver through onboarding and the dashboard | Every control is named; status is read as a sentence | Not executed |
| Largest Dynamic Type size | No clipped or overlapping text | Not executed |
| Light and dark appearance | Readable in both | Not executed |
| Diagnostics export | Share sheet opens; the file contains no schedule names, times, tokens or PIN | Not executed |
| Network monitor across a full day of use | No connection opened by ScrollVow or its extensions | Not executed |
