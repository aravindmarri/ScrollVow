# Competitor analysis

_Researched on 29 November 2026 from App Store listings, the products' own help pages and published reviews. Prices and features change; everything below is "as reported on that date", and the sources are listed at the end. Nothing here was measured by this project, and no competitor's app was installed or tested._

The purpose of this document is to decide what ScrollVow should build, not to rank products. For each product it records what people get, what stands in their way, and what that suggests for ScrollVow.

## Summary

| Product | Model | What it is best at | Where it leaves people short |
| --- | --- | --- | --- |
| Opal | Free tier; subscription (listing shows $99.99 a year) | Polished sessions, reports and a "Deep Focus" mode described as impossible to cancel | The hardest block is paid. An account and a focus "score" are part of the product |
| ScreenZen | Free, optional tips | A pause before a distracting app opens; strict blocks by time range or number of opens | Mainly friction rather than commitment; little to say when a block silently stops working |
| AppBlock | Free tier with caps; subscription | Strict Mode with several unlock conditions, including partner approval | Free tier caps (reported: 12-hour strict timer, 4-hour quick block); partner approval is by e-mail, so it needs an account and a server; the shortest cooldown is minutes |
| one sec | One app free; subscription or lifetime purchase | A breathing pause before an app opens, built on Shortcuts automations | Setup through Shortcuts is reported as confusing; one app only without paying; no time limits reported |
| Brick | Hardware (reported $49 to $65) plus a free app | A physical NFC object you must walk to in order to unblock | Requires buying proprietary hardware; five emergency unlocks per device, refilled by e-mailing support; deleting the app unblocks |
| Foqos | Free, open source (MIT) | NFC tags, QR codes and Shortcuts as physical switches, with any cheap tag | Session-based rather than commitment-based; no delayed weakening; little integrity reporting |
| Jomo | Free tier; subscription, student plan or one-off purchase | Rules, budgets, open limits, routines; iPhone and Mac | Strict Mode is paid; breadth of rules makes the model hard to predict |
| Freedom | Subscription or lifetime purchase | One session across phones, tablets and computers | Needs an account and a service; reviewers report iOS sessions not starting in Low Power Mode and that Settings cannot be blocked |

## What the field has in common

1. **The strongest protection is the paid feature.** Opal's Deep Focus, Jomo's Strict Mode and AppBlock's unrestricted Strict Mode are all behind a subscription. The people who most need a block they cannot cancel are asked to pay most.
2. **"Strict" usually means a timer, not a promise.** A session cannot be cancelled until it ends, but tomorrow's session can be deleted in seconds. AppBlock's cooldown is reported as two to ten minutes. None of the products reviewed makes *weakening the plan itself* wait for a day.
3. **Nobody says what they cannot know.** iOS does not tell an app that a shield is being shown, or how long another app was used. Products show a confident "blocked" state and usage-derived scores regardless.
4. **Failure is silent.** Reviews of several products describe blocks that stopped working after an iOS update, in Low Power Mode, or after a subscription lapsed. The app said nothing.
5. **Accountability needs a server.** Partner approval by e-mail, squads and cross-device sync all require an account and somebody's back end.
6. **Physical friction is sold as hardware.** Brick charges for an NFC tag. Foqos shows the same idea works with a tag that costs cents.

## What iOS allows, for everyone

These limits apply to every product above and to ScrollVow. They are stated here because several competitors' marketing reads as though they do not exist.

- The owner of the phone can switch off an individually authorised app's Screen Time access in Settings, or delete the app. No public API prevents either. Brick's and Freedom's reviewers both note it.
- A block covers a whole app or a whole web domain. No app can block Reels or Shorts inside Instagram or YouTube. AppBlock's help centre says so directly.
- An app receives no usage numbers. Budgets work by asking iOS to call back when a threshold is reached, not by reading time.
- A shield's layout is Apple's. An app supplies an icon, two lines of text and up to two buttons.

## Where ScrollVow should be different

| Gap in the field | ScrollVow's answer | Status |
| --- | --- | --- |
| The strongest protection is paid | Everything is free and MIT-licensed. There is no premium tier to put it behind | In place |
| "Strict" protects a session, not the plan | Any change that weakens protection, including deleting a schedule or removing an app, waits for a delay measured with a clock the user cannot set (24 hours by default, one hour to seven days) | In place; a commitment with a start, an end and a state machine is Phase 2 |
| Confident claims about what cannot be known | VowGuard reports three separate things: what the plan intends, what the app can observe of the system, and whether iOS has actually been seen to draw a shield. "Protected" is never shown on intent alone | Phase 1 |
| Silent failure | A protection health screen that checks authorization, storage, selections, monitoring, clock and extension errors, and says what to do about each | Phase 1 |
| People cannot predict their own rules | A simulator that shows the next seven days hour by hour, with overlaps, gaps, pending changes and daylight-saving changes, before anything is activated | Phase 1 |
| One blocked list for everything | Named lists, so that sleep can block more than office hours does | Phase 1 |
| Accountability needs a server | A partner PIN held in the Keychain, and in-person signed QR approvals, with no account and no network | PIN in place; signed approvals are Phase 4 |
| Physical friction costs money | Any commodity NFC tag or printed QR code, stated honestly as friction and not as security, because both can be copied | Phase 4 |
| Blocking without an alternative | An optional library of things to do instead, recorded only when the user says so, with no streak pressure | Phase 4 |
| Friction that is hard to set up | Pauses and reflection through the system shield itself, with no Shortcuts automation to configure | Phase 2, subject to a device test |
| Usage scores | None. ScrollVow reports only what it knows: when its shields were scheduled, and when its shield button was pressed | In place |

## What ScrollVow should not copy

- **Scores, streak pressure and leaderboards.** They are engagement mechanics in a product meant to reduce engagement, and they need numbers iOS does not provide.
- **"Unbreakable" language.** It is false on iOS for every product in this document.
- **Emergency-unlock allowances that refill through support.** They need a service, and they turn a commitment into a quota. ScrollVow's recovery is a published, delayed, on-device procedure.
- **Cross-device sync.** It requires an account and a server. An Apple Watch companion that talks to its own iPhone does not.

## Risks in competing this way

- **Delay is unpopular in the moment.** A product that makes weakening wait a day will get one-star reviews from people who wanted out. The simulator and the plain explanation before activation are the mitigation, not a shorter default.
- **Honesty looks weaker in a screenshot.** "Scheduled, not verified" is less attractive than a green tick. The design work in Phase 5 has to make accurate status feel trustworthy rather than hesitant.
- **Open source means the rules are public.** Anyone can read how a pending change becomes due. That is acceptable: the design does not depend on secrecy, and the threat model says who it does not stop.
- **Everything still depends on a signed build.** No claim in the "status" column above has been observed on an iPhone. See [DEVELOPMENT_STATUS.md](DEVELOPMENT_STATUS.md).

## Sources

All retrieved 29 November 2026.

- Opal: [App Store listing](https://apps.apple.com/us/app/1497465230); [Headway review](https://makeheadway.com/blog/opal-app-review/)
- ScreenZen: [App Store listing](https://apps.apple.com/us/app/-/id1541027222); [WhistleOut review](https://www.whistleout.com/CellPhones/Apps/screenzen-app-review); [Lifestack review](https://lifestack.ai/blog/screenzen-review)
- AppBlock: [Strict Mode help page](https://appblock.app/help/apple/strict-mode/); [limitations help page](https://appblock.app/help/apple/limitations/); [free and premium features](https://appblock.app/free-vs-premium-features-appblock-ios/)
- one sec: [App Store listing](https://apps.apple.com/us/app/id1532875441); [how it works](https://one-sec.app/fr/blog/how-one-sec-works/); [what one sec pro includes](https://tutorials.one-sec.app/whats-included-in-one-sec-pro); [Refinery29 review](https://www.refinery29.com/en-gb/one-sec-app-review)
- Brick: [Tom's Guide review](https://www.tomsguide.com/uk/phones/brick-review); [Irish Times review](https://www.irishtimes.com/technology/consumer-tech/review/2025/11/13/brick-review-this-simple-device-helped-me-halve-my-screen-time); [WhistleOut review](https://www.whistleout.com/CellPhones/Apps/brick-for-phone-limits-app-review)
- Foqos: [source repository](https://github.com/awaseem/foqos); [App Store listing](https://apps.apple.com/us/app/foqos/id6736793117)
- Jomo: [pricing page](https://jomo.so/pricing); [App Store listing](https://apps.apple.com/app/id1609960918)
- Freedom: [App Store listing](https://apps.apple.com/us/app/app/id1269788228)
