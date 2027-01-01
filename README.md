# CallCue

Finish a phone call, get the plans you just made as suggestions, and add them to your calendar with one click.

A personal tool, not for sale. "CallCue" is a working name.

> **Status: stage 1 in progress.** The signed app captures synthetic speech from another app and transcribes it, with some wrong words. It has never been tested on a real LINE call, with a real microphone, or with a headset changed during a call. The permission prompts for the microphone and the calendar have not been tested either.

## How it will work

1. You put on a headset and call a friend using LINE for Mac.
2. CallCue detects the call and starts listening after a 3-second countdown. Click "Not this call" to keep it out. Once it is listening, "Stop" ends listening to this call and keeps the words, and "Not this call" asks before it deletes them. Closing the window does not stop CallCue: it stays in the menu bar until you quit it, and its window comes to the front when a call is detected.
3. After you hang up, it stops listening and lists the plans you made. CallCue's interface is in Traditional Chinese; this is a translation:

```
2 plans from your last call

Dinner · Fri 12/25 19:00 · Gongguan Station
"7 in the evening at Gongguan Station, then"     [Add] [Dismiss]

Badminton · Wed 12/30 18:30
"Badminton next Wednesday at 6:30 in the evening" [Add] [Dismiss]
```

4. Nothing reaches your calendar until you click "Add". Suggestions you haven't handled stay in a menu bar list until the date of the plan has passed.
5. Click "Summary" after a call to see only the lines that matter, in the words that were said, picked by the model on your Mac, together with the answers, refusals and days that belong to them. It can miss some.

Listening, plan detection and the summary all run on the Mac. Audio, the transcript and the summary are never saved. The transcript stays in memory, so that you can ask for a summary later, until CallCue starts listening to the next call or you clear it or quit. A call that begins within a minute keeps the earlier words, because it may be the same call after an interruption. [ADR-0003](docs/adr/0003-keep-no-recordings-or-transcripts.md) has every rule about listening and the words (in Traditional Chinese).

## Rules for the first version

| Situation | What CallCue does |
|---|---|
| Both people agreed, and a date was mentioned | Suggests it |
| "Let's eat sometime", a declined invitation, or something involving only one person | Ignores it |
| The plan changed during the call | Suggests only the final version |
| No time was mentioned | Suggests an all-day event |
| A start time but no duration | Defaults to 1 hour |
| Not sure | Suggests it anyway: an extra suggestion beats a missed plan |

[GLOSSARY.md](GLOSSARY.md) defines the exact terms (in Traditional Chinese).

## Three stages

Each stage has to meet its bar before the next one starts. One exception: a preview of stage 2 may be built with synthetic conversations. It does not count toward either bar, and stage 1 still has to meet its own.

| Stage | Goal | Done when |
|---|---|---|
| **1. Audio capture** | Prove that call audio can be captured from LINE for Mac | In one real LINE call, both voices are captured separately and transcribed, and the start and end of the call are detected automatically |
| **2. Mac app** | Suggestions after the call, adding to the calendar, and the pending list | Across 10 real calls, at least 80% of plans are caught, with no more than 3 extra suggestions in total |
| **3. Dynamic Island** | Send suggestions to the iPhone and act on them from the Dynamic Island | After a real call, the suggestion appears in the Dynamic Island, and "Add" creates exactly one event |

- If stage 1 fails, work stops and the approach is reconsidered.
- If stage 2 misses its bar, detection gets fixed before any Dynamic Island work.
- Stage 2 doesn't store call content, so the user notes three numbers after each call: plans made, plans caught, and extra suggestions.

## Not in the first version

- LINE calls on iPhone, regular phone calls, or other calling apps
- Checking for conflicts or duplicates, or changing and cancelling events already added
- Suggestions during the call
- Distribution to other people or the App Store

## Open questions

- **How to read "7 o'clock" when nobody said morning or evening.** To be settled before stage 2.
- **Where a suggestion goes if it's ignored on the iPhone.** To be settled before stage 3.
- The final name.

## Requirements

- Mac: macOS 27, Xcode 27.3 or later, LINE for Mac, and a headset with a microphone (some Macs, such as the Mac mini, have no built-in microphone)
- iPhone (stage 3 only): iOS 27 and a model with the Dynamic Island

## Build and check

```sh
./scripts/check.sh       # app build, core tests, formatting, import rules and git settings; no signing needed
./scripts/build-app.sh   # signed app
open .build/CallCue.app
```

`build-app.sh` needs an Apple Development certificate, which Xcode creates once you add your Apple ID. On first use, macOS asks for microphone and system audio recording access.

## Documentation

Everything except this README is written in Traditional Chinese.

- [GLOSSARY.md](GLOSSARY.md): terms used throughout the project
- [docs/adr/](docs/adr/): key decisions and the reasons behind them
- [docs/architecture.md](docs/architecture.md): where code goes and which way dependencies point
- [docs/working-with-ai.md](docs/working-with-ai.md): how to request, review and accept work done by AI agents
- [REVIEW.md](REVIEW.md): what blocks a pull request, and the tools for a review
- [docs/known-problems.md](docs/known-problems.md): known problems that are not fixed yet, and how to see each one
- [docs/engineering.md](docs/engineering.md): engineering rules for every change, with sources
- [docs/listening.md](docs/listening.md), [docs/plan-detection.md](docs/plan-detection.md), [docs/call-summary.md](docs/call-summary.md): the rules for listening, for finding plans and for the summary
- [docs/research/platform-limits.md](docs/research/platform-limits.md): platform limits, similar products, and what hasn't been tested yet
- [experiments/plan-detection/](experiments/plan-detection/): scores plan detection on invented calls with the real on-device model, and checks the date and time rules without it
- [experiments/key-lines/](experiments/key-lines/): scores the summary in the same way
- [experiments/call-flow/](experiments/call-flow/): plays invented calls through the app's real call code, and makes a picture of every page
