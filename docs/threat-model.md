# Strict-mode threat model

ScrollVow's adversary is unusual: it is the person who installed it, a few hours later, when they would rather be scrolling. This document sets out what the app does to hold the line against that person, and — just as important — where iOS does not let it.

> This describes the design as written. None of it has been confirmed on a device. See [DEVELOPMENT_STATUS.md](../DEVELOPMENT_STATUS.md).

## What ScrollVow promises

During a protected window, the apps and sites you selected are shielded by iOS, and **the app offers no quick way to undo that**. Any change that would reduce protection has to wait out a delay you chose in advance.

It does **not** promise that blocking cannot be bypassed. On a personal iPhone, with individual Screen Time authorization, the owner can always remove it. The aim is friction and a cooling-off period, not a lock.

## Who and what is in scope

| Actor | Capability | In scope |
| --- | --- | --- |
| The user, in the moment | Full control of the phone, knows the device passcode, can use any screen of the app and of iOS Settings | Yes — this is the main case |
| An accountability partner | Holds the partner PIN; does not have the phone | Trusted |
| Someone else with the unlocked phone | Could try to weaken or misuse the app | Partly: the PIN and the delays apply to them too |
| An attacker with file-system access (jailbreak, forensic tools) | Can read and write app data | No. On a compromised device nothing an app does can be trusted |
| Network attackers | — | Not applicable: the app does not use the network |

## How each attempt is handled

### Inside the app

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Look for an "ignore", "snooze" or "unlock" control | There is none. The shield has one button, "Go Back", which closes the blocked app | — |
| Delete or disable a schedule | Classified as a reduction; with strict mode on it becomes a pending change that applies after the delay | Strict mode can be switched off *in advance* — but that is itself a delayed change |
| Shorten a window, remove a weekday | Compared minute by minute across the week, list by list; any covered minute lost makes it a reduction | — |
| Move a schedule to a list with less on it, or to an empty one | Protection is a set of minute-and-list pairs. The move is a reduction unless the new list is known to contain everything the old one does, so it waits | The comparison is by token. A list with the same apps chosen through a category instead counts as different, and the move waits although nothing is lost |
| Empty a list, or delete it | Taking items off a list that a switched-on schedule uses waits. A list cannot be deleted while any schedule, even a paused one, uses it | A list no schedule uses can be changed at once: it shields nothing |
| Lean on a list that is about to shrink | When lists are compared, a list with a removal waiting counts as what it will be afterwards | — |
| Remove an app from a blocked list that a schedule uses | Any dropped token is a reduction. Additions made in the same edit apply at once; the removals wait | Swapping an app for its whole category also waits, although it blocks more: tokens cannot be compared across types |
| Turn off strict mode, shorten the delay, turn off the removal guard | All reductions; all wait for the *current* delay | — |
| Request the same reduction repeatedly | One pending change per target; a new request replaces the old one and the wait starts again | — |
| Use the AI assistant to change something | It has no tools and no reference to the engine. A schedule it proposes goes through the same rules as a manual edit | — |
| Call the bridge directly from Dart | The bridge has no call that clears shields or overwrites the policy; a test fails if one is added | A modified build can do anything. The protection is against impulse, not against recompiling the app |
| Guess the partner PIN | PBKDF2 with 600,000 iterations; lockouts from the third wrong attempt, up to four hours, counted in monotonic time | A four-digit PIN has 10,000 values. The failure count resets only on a correct entry, so after the first few guesses each further one costs four hours; exhausting four digits would take years. A longer PIN (up to eight digits) is still better |
| Claim the PIN is forgotten | Recovery never asks for the PIN; it waits at least 72 hours instead, and can be cancelled | Someone who can wait three days can remove the PIN |
| Enter the right PIN to skip the wait | The PIN only allows a reduction to be *requested*. The delay still applies | — |

### Through the clock

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Move the clock forward so a delay looks finished | A pending change is due only when the wall clock has reached its time **and** enough monotonic time has been credited. Monotonic time cannot be set | — |
| Move the clock so "now" falls outside the window | The reconciler notices the wall clock disagreeing with monotonic time by more than two minutes. For the next 24 hours of monotonic time it evaluates the schedule at both times and keeps shields up if either is inside a window | iOS's own DeviceActivity scheduling follows the device clock. If the app and its extension are never run after the change, ScrollVow gets no chance to notice. See below |
| Change the time zone | For 24 hours after a zone change, windows are honoured in both the old and the new zone | Real travellers get up to a day of protection at both sets of hours. That is the intended trade |
| Restart the phone to reset the monotonic clock | After a restart only time since boot is credited to pending changes, so a restart lengthens a delay | **A clock moved forward across a restart cannot be told apart from the phone having been switched off for that long.** The wall-clock half of the due check can be satisfied this way; the monotonic half still has to be earned with real uptime |
| Switch the phone off to wait out a delay | Powered-off time is not credited | The delay counts time the phone is on. A phone that is mostly off waits longer than the nominal delay |
| Move the date forward so a vow looks finished, then delete it | Vow decisions are made on the earliest believable day: the trusted time while the device clock disagrees with the monotonic clock, and the earlier of two time zones during the grace after a change. Until then the vow is still in force, its schedules still shield (evaluated at both times), and deleting it is refused | **After 24 hours of monotonic time the forward clock is believed.** The vow then counts as finished and can be deleted or filed away, so the trick costs a day rather than the vow's delay. Across a restart it cannot be told apart from the phone having been off |
| Commit a vow far in the future to overload the engine | A vow can start at most a year ahead, every day number must lie between 1970 and 2243, and no calendar search looks further than the longest vow the operations can create | — |

### Vows

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Shorten a vow, end it early, choose a gentler mode or a shorter delay | Each counts as weakening the vow and waits for the vow's own delay | — |
| Turn off strict mode to loosen a vow | A vow in Vow mode keeps its own delay regardless of strict mode | A Mindful vow, or a Focus vow without a delay, was never strict |
| Move a schedule from a strict vow into a gentle one, or out of a vow | Removal is judged per owner: the minutes the strict vow loses count as removed unless the new owner's changes wait at least as long | — |
| Edit a vow's schedule from the Schedule tab to drop its vow | The editor keeps a schedule's vow; moving it out is a change like any other and is judged as above | — |
| Delete a vow that is in force | Refused. Only drafts and finished vows can be deleted; a vow is ended early first, which waits | — |
| Let the configuration be restored without a vow | Restoring from the app's own copy brings vows back as they were. Activation, the only call that takes them, is accepted only while nothing is enforced | The copy is in the app's own database; someone who can edit that file can edit anything |

### Daily limits, patterns and the calendar

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Raise a daily limit or remove it | Waits for the policy's change delay, like any weakening change | Limits follow the policy's delay; a vow's longer delay does not apply to them |
| Take apps off a list with a limit, or delete the list | Taking apps off waits; deleting the list is refused while it has a limit | — |
| Move the clock past midnight to lift a reached limit | While the clock disagrees with the monotonic clock, limits are judged at both times and the reached limit holds | After 24 hours of monotonic time the moved clock is believed, the same gap as for schedules. A limit reached while the clock was set back is recorded on that earlier day |
| Restart the day's count | ScrollVow registers the limits again only when a limit or the apps on a limited list change, and asks iOS 17.4 and later to count time already spent | **Before iOS 17.4, adding an app to a limited list registers the limits again and restarts that day's count.** Once a limit has been reached that day, it stays reached |
| Ask VowSense for a way out | Its suggestions can only lengthen the wait or open the vow editor. It has no other action and no reference to the engine | — |
| Edit or delete a calendar event to drop protection | Nothing happens to the policy. The Calendar screen shows the difference next time; updating the day to less time or ending it is a change the engine judges | A day protected without the lock can be ended at once, as a focus session without "Hold me to it" can |
| Turn calendar access off | Nothing already set up changes. LifeSync stops offering new protection | — |

### VowKey

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Weaken protection without the key | Refused with "Show one of your VowKeys"; nothing is scheduled | — |
| Scan once, make several changes | A showing is used up by the first change; a second asks again | — |
| Scan, then wait to make the change later | A showing counts for two minutes, held in memory only | — |
| Copy the tag or photograph the code | A copy works like the original | **By design: a VowKey is friction, not authentication.** The delay still applies |
| Remove the key without having it | Needs a key shown, like any weakening change | — |
| Claim the keys are lost | Every key is forgotten after 72 hours on the wall clock and the monotonic clock | After a restart only the wall clock is left to judge by, so the date moved forward after a restart shortens the wait |
| Delete and reinstall to drop the keys | A fresh install forgets the keys, as it forgets the PIN | Reinstalling also loses the selection and the policy, which iOS keeps only while the app is installed |

### VowPartner codes

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Weaken protection without the partner | Needs a six-digit code from the partner's authenticator app, checked like the PIN and rate limited by the same vault | — |
| Reuse a code the partner gave earlier | A 30-second step is accepted once; a code from an older step is refused, even with the clock moved back | — |
| Guess codes | One in a million per try, with the PIN's lock-outs after repeated failures | — |
| Scan the secret into one's own authenticator during setup | Possible: setup shows the secret on this phone | **By design: an honesty system.** The partner should hold the phone during setup. Every check is in the approval history |
| Switch back to a PIN without the partner | Switching needs a current code, like any weakening change | — |
| Claim the codes are lost | The forgotten-PIN reset applies: at least 72 hours, codes in force meanwhile | As for the PIN |
| Read the secret off the bridge or the logs | It never crosses the bridge or reaches a log; it is created and shown natively and stored in the Keychain | Forensic access to the device |

### Shortcuts and backups

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Use a shortcut or Siri to end a session | There is no such action. Shortcuts can only start a focus session or ask for status | — |
| Run Start a focus session many times | Each run adds protection; once the vow or window limits are reached, further runs are refused with the engine's message | Real vows cannot be added the same day until sessions finish |
| Restore a looser backup over a strict setup | Restore is offered only before protection is active, and is an activation with the usual checks | Deleting the app first removes protection anyway (see below) |
| Read a backup file found elsewhere | Sealed with AES-256-GCM under a key stretched from the passphrase (PBKDF2, 600,000 rounds); a changed file does not open | A weak passphrase can be guessed offline |
| Make the phone work for minutes on a crafted file | Files over 2 MB and round counts outside 100,000 to 2,000,000 are refused before any work | — |

### Around the app

| Attempt | What happens | Residual risk |
| --- | --- | --- |
| Force-quit ScrollVow | Nothing changes. iOS holds the shields and delivers boundaries to the extension | — |
| Restart the phone during a window | ManagedSettings stores persist; DeviceActivity monitoring persists | Unverified on a device |
| Use the app in a browser instead | Works unless the site's domain was also selected. Onboarding asks for websites as well as apps and explains the limits | Mirror domains and in-app browsers that do not use the system web view are not covered |
| **Turn off ScrollVow's Screen Time access in Settings** | Every shield lifts immediately. iOS does not allow an individually authorized app to prevent this. ScrollVow notices the next time it runs, records it, and shows the state as unprotected | **Not preventable by the app** |
| **Delete ScrollVow** | Its shields are removed with it. An optional setting asks iOS to refuse app deletion during protected hours | Unverified under individual authorization; iOS may ignore it. Even if honoured, revoking access in Settings removes it |
| Restore the phone, or use another device | Outside any app's reach | Not preventable |

## The second-person setup

The strongest configuration ScrollVow can be part of uses a feature of iOS, not of the app: **someone you trust sets a Screen Time passcode on your phone and does not tell you.** With that in place iOS asks for the passcode before Screen Time settings can be changed. Combined with the partner PIN (held by the same person) and the removal guard, the remaining exits require their help. ScrollVow recommends this in the app; it cannot set it up for you, and it cannot verify that it is in place.

## Failure behaviour

When something is wrong, the question is which way to fail.

| Situation | Behaviour |
| --- | --- |
| The policy file is unreadable while shields are up | **Fail closed**: nothing is cleared. The app reports a configuration error and offers recovery |
| The policy file, its backup and the run-time state are all missing | The shield stores themselves are consulted. If any is set, this is not a fresh install: nothing is cleared and recovery is offered |
| Two changes are requested at almost the same moment | The app is the only writer and decides and saves each change without waiting in between, so neither is built on a stale copy of the policy |
| The policy cannot be saved | The change is refused and reported. Nothing is assumed to have been written |
| The policy file is unreadable and the backup is good | The backup is used and the fact is reported |
| The clock looks tampered with | Shields are held for whichever reading says a window is active |
| A pending change can no longer be applied (its schedule was deleted) | It is dropped, not forced |
| Saving after applying a due change fails | The change is found due again next time; its side effects are idempotent |
| Screen Time access is not approved | No store is touched, no session is recorded, and the dashboard never says "Active" |
| Monitoring could not be registered | Reported as degraded, with the reason |
| ScrollVow cannot tell whether iOS is shielding | It says so. "Active" means the plan and the app's own settings agree; green is kept for a stretch in which iOS has been seen to draw a shield |

## Safety limits the design accepts

Some resistance is deliberately *not* built, because a self-control tool must not become a trap:

- Emergency calls and the Phone app are never affected; the app shields only what the user picked and warns against picking anything needed in an emergency.
- The owner's route out through iOS Settings is documented in the app itself ([recovery.md](recovery.md)).
- A forgotten PIN can always be recovered by waiting.
- Cancelling a pending reduction is always allowed and needs no PIN.
- The maximum delay is seven days.

## What would change this analysis

- Evidence from a device that any "unverified" entry behaves differently.
- A change in how iOS treats individual authorization, `denyAppRemoval`, or DeviceActivity callbacks.
- Any new bridge method, any new writer of the policy file, any new consumer of the PIN. Each of those needs this document updated in the same pull request.
