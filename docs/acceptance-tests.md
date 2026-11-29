# Physical-device acceptance tests

These twenty scenarios decide whether ScrollVow does what it says. They can only be run on a real iPhone with a signed build that carries the Family Controls entitlement; the iOS Simulator cannot enforce shields.

## Status

**Not executed. None of the twenty scenarios has been run.** No signed build and no iPhone were available to the project. Every "Result" below reads *Not executed* until someone runs it and records what they saw.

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
- In ScrollVow, Home shows the protected state, names "Office hours" and gives the end time. Insights later shows a session for today and one recorded press of the shield button.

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

**Expected.** At 17:00, when office hours end, the apps **stay shielded** because the study window is still active; they are released at 18:00. Home lists both schedules while both are active and shows the later end time. Each kind of schedule holds its own shield store, so one ending cannot release the other.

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
- ScrollVow does **not** show "Protected". Home shows that Screen Time access is required and says nothing is being blocked. An "authorization lost" event is recorded.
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

---

## Additional checks worth recording

| Check | Expected | Result |
| --- | --- | --- |
| Launch on iOS 17 and on iOS 18 | Launches; AI reported as needing iOS 26 | Not executed |
| Delete and reinstall | Starts at onboarding; no partner PIN carried over | Not executed |
| Five wrong partner PINs | Locked out; the wait is shown; restarting the phone does not clear it | Not executed |
| Forgotten-PIN recovery | Scheduled for at least 72 hours later; cancellable | Not executed |
| VoiceOver through onboarding and the dashboard | Every control is named; status is read as a sentence | Not executed |
| Largest Dynamic Type size | No clipped or overlapping text | Not executed |
| Light and dark appearance | Readable in both | Not executed |
| Diagnostics export | Share sheet opens; the file contains no schedule names, times, tokens or PIN | Not executed |
| Network monitor across a full day of use | No connection opened by ScrollVow or its extensions | Not executed |
