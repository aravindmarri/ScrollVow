# Apple Intelligence

ScrollVow can use Apple's on-device language model for a few conveniences. This page says what those are, where they work, and what stops them from ever touching your protection.

> Unverified. The integration is written against Apple's FoundationModels documentation. It compiles in CI and is weak-linked, but the model has never been called. Acceptance tests 17 and 18 in [acceptance-tests.md](acceptance-tests.md) cover it.

## In one paragraph

The AI features are **optional**, **on-device only** and **advisory**. They are off until you switch them on. They use `SystemLanguageModel` from the FoundationModels framework and nothing else: no Private Cloud Compute, no external provider, no cloud fallback, no network request. The model is given no tools and no access to the protection engine, so it cannot change, schedule, weaken or remove a restriction. Every feature has a plain-code fallback, and no part of blocking depends on any of it.

## Where it works

| Requirement | Notes |
| --- | --- |
| iOS 26 or later | FoundationModels does not exist on earlier systems. ScrollVow itself runs on iOS 17 and later |
| A device that supports Apple Intelligence | iPhone 15 Pro and later capable models; check Apple's current list |
| Apple Intelligence switched on | In the Settings app |
| The model downloaded | iOS downloads and updates it in the background. That download is done by iOS and needs a connection; ScrollVow has no part in it |
| A supported language | The app checks `supportsLocale()` |
| ScrollVow's own switch turned on | Off by default. It is offered on the privacy step of onboarding (so a routine can be described during first-run setup) and in Settings |

Once the model is on the device, inference works offline, including in aeroplane mode.

### What the app does in each state

The native side reports one of eight states, and the app shows the matching explanation instead of a broken feature:

| State | Shown to the user | Behaviour |
| --- | --- | --- |
| `available` | — | AI controls are enabled |
| `disabledByUser` | On-device AI features are turned off in Settings | Fallbacks only |
| `unsupportedOS` | Needs iOS 26 or later; everything else works without it | Fallbacks only |
| `deviceNotEligible` | This device does not support Apple Intelligence | Fallbacks only |
| `appleIntelligenceNotEnabled` | Turn on Apple Intelligence in the Settings app | Fallbacks only |
| `modelNotReady` | The model is still being prepared by iOS; try again later | Fallbacks only |
| `unsupportedLocale` | The model does not support this device's language yet | Fallbacks only |
| `unavailable` | On-device AI is unavailable, with the reason | Fallbacks only |

## The five features

| Feature | The model receives | It returns | Checked by | Without AI |
| --- | --- | --- | --- | --- |
| **Describe your routine** | Up to 1,200 characters you typed, e.g. "I work nine to five on weekdays and sleep at eleven" | A typed list of windows (`@Generable`): kind, label, start, end, days | `RoutineValidator`: considers at most six windows, drops (never "repairs") anything out of range or without recognisable days and says so, and keeps only schedules that pass the normal policy validation. The result is shown for you to accept or edit | You enter hours with the normal controls |
| **Schedule suggestions** | A list of facts computed from local records | A short paragraph | `NumericGrounding`: discarded if it contains any number not in the facts | Suggestions computed by plain code (`DeterministicInsights.suggestions`) |
| **Weekly insight** | The same kind of fact list, the period, optionally your goal | Two or three sentences | `NumericGrounding` | A summary sentence written by plain code, which is always shown anyway |
| **Shield messages** | Your goal, as you typed it | Three short messages | Length limit, no digits, and **you** approve each one before it is stored | Built-in messages |
| **Assistant** | Your question and the fact list | An answer under about 110 words | `NumericGrounding`, with numbers from your own question allowed | Answers to common questions (hours, schedule, lightest day, streak, suggestions) from plain code; for anything else it says what it can answer |

"Facts" are label-and-value pairs such as "Protected hours this week: 42" that the Dart layer computes from ScrollVow's own database. The model never reads the database, and never sees which apps you blocked — neither does ScrollVow.

The shield itself never runs the model. It shows a message you approved earlier, read from a file.

## Why it cannot weaken protection

This is structural, not a matter of prompt wording.

1. **No tools.** Every session is created with `tools: []`. The model can only produce text or a typed value.
2. **No references.** `AIService` holds nothing but a closure that reads the on/off switch. It has no handle on the policy store, `StrictModeEngine`, ManagedSettings, the PIN vault or the authorization centre.
3. **Output is untrusted input.** A generated schedule is parsed, validated and presented as a proposal. Accepting it calls the same `requestPolicyChange` as a manual edit, so strict mode judges it like any other change: if it would reduce protection, it waits.
4. **Nothing is automatic.** No inference runs in the background, on a timer, or from an extension. Each request starts with a tap.
5. **Separate bridge calls.** The Pigeon contract gives the AI features their own methods, none of which accepts or returns anything that can be applied to the policy without a further, explicit, user-initiated call.

The system prompt for the assistant also tells the model that it cannot change anything and should point to the Schedule and Settings tabs. That is there for honesty in its answers; the guarantees above do not rely on the model obeying it.

## Limits on a request

- One generation at a time; a second request while one is running is refused.
- Input is trimmed and cut to 1,200 characters; at most 40 facts are passed.
- Responses are capped at 600 tokens and use greedy sampling, so the same input gives the same output.
- Errors from the framework (guardrail refusal, context too long, unsupported language, model assets unavailable) are mapped to plain messages. Nothing is retried silently.

## Privacy

- What you type and what the model writes stay on the phone. Neither is logged, and neither is included in the diagnostics export.
- Generated summaries and answers are held in memory while their screen is open and are not saved.
- Shield messages are the exception, because you choose to keep them: the ones you approve are stored in the local database and copied to the App Group container so the shield extension can read them.
- Apple documents how the on-device model handles data; ScrollVow adds no transmission of its own. `tool/check/offline_guard.py` fails the build if networking code or a Private Cloud Compute model type appears in the sources.

## How it is kept out of the way

- **At compile time** the integration is wrapped in `#if canImport(FoundationModels) && !SCROLLVOW_DISABLE_AI`. With an SDK that predates the framework, or with that compilation condition defined, a stub is compiled instead and the app reports `unsupportedOS`.
- **At run time** every entry point checks `#available(iOS 26.0, *)`.
- **At link time** FoundationModels has to be weak-linked or the app would not launch on iOS 17 and 18. CI checks this on the built binary (`tool/ci/verify_app_bundle.sh`).

## Known weaknesses

- The numeric grounding check is strict. It will sometimes discard a perfectly good sentence because the model rephrased a number ("a dozen"), and it cannot catch a claim that is wrong without containing a number. The deterministic summary next to it is the one to trust.
- Small on-device models misread routines. That is why the result is always shown for confirmation and never applied directly.
- Language support follows Apple's model. The app's own interface is in English.
