# Plan

TrimAI makes a first cut from raw creator footage on the iPhone, and the creator decides the rest. Native Swift, iOS 17 and later.

| Milestone | What it means | State |
| --- | --- | --- |
| M0 | App shell: Studio, Create, Profile, design system | Built and checked on simulators |
| M1 | The editor, shown on the coffee sample | Built and checked on simulators, saved videos included |
| M2 | Real videos: import, record, automatic first cut | Built. Checked with generated clips, a computer voice and invented shoots. One real video so far, and the camera needs a real iPhone |
| M3 | Ask Pip, the brand brief, best take | Built and checked on simulators |
| M4 | First launch and subscription | First launch is built and checked on simulators. Payments are built but set aside, because their tests fail |
| M5, M6 | Creator test and final checks | Not started, on the owner's instruction |

PROGRESS.md says what each check covered.

## Next

1. Get the first cut right on the owner's own video. Three tries on a real iPhone so far. The third got the start, the repeated line and the end right, and a pause it left too long has been fixed since. PROGRESS.md says what to check next.
2. Tune the cutting on real recordings. Its thresholds come from invented shoots.
3. Put the real sample video in, with its manifest, once it's filmed.
4. Come back to payments: make `scripts/check.sh payments` pass, then try a real purchase in Apple's test environment.
5. Sign-in and accounts, so a plan and its minutes follow someone to another iPhone. It needs a server, which the owner sets up or approves first.
6. M5, when the owner says so.

## Needed from the owner

- An OpenRouter key with credit for the line test, which covers the Chinese models and GPT, and 10 to 20 real videos from different people with what should stay in each.
- A raw recording with its sound and mistakes left in. It stays off GitHub.
- An Apple developer team, to run the app on an iPhone.
- A privacy policy address, before the App Store.
