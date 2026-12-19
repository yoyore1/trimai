# Plan

TrimAI makes a first cut from raw creator footage on the iPhone, and the creator decides the rest. Native Swift, iOS 17 and later.

| Milestone | What it means | State |
| --- | --- | --- |
| M0 | App shell: Studio, Create, Profile, design system | Built and checked on simulators |
| M1 | The editor, shown on the coffee sample | Built and checked on simulators, saved videos included |
| M2 | Real videos: import, record, automatic first cut | Built. Checked with generated clips, a computer voice and invented shoots. One real video so far, and the camera needs a real iPhone |
| M3 | Ask Pip, the brand brief, best take | Built and checked on simulators. A smarter Pip is in the owner's test build |
| M4 | First launch and subscription | First launch is built and checked on simulators. Payments are built but set aside, because their tests fail |
| M5, M6 | Creator test and final checks | Not started, on the owner's instruction |

PROGRESS.md says what each check covered.

## Next

1. Get the first cut right on the owner's own video. Three tries on a real iPhone so far. The third got the start, the repeated line and the end right, and a pause it left too long has been fixed since. PROGRESS.md says what to check next.
2. Tune the cutting on real recordings. Its thresholds come from invented shoots.
3. Let the owner try GPT-6.2 Sol's line picking on their own iPhone. Before anyone else gets it: a small server that holds the key, a limit for each person, a screen that asks before any words are sent, and new privacy words in Help. The key must never be in an app that other people can download.
4. Tune the new pauses by ear: the owner compares Relaxed, Natural and Tight on a new project. Ideas for after that: a small zoom on some cuts, off unless someone turns it on, and letting the online model mark where a new topic starts so the pause there can be longer. The second changes the question it was tested with, so it needs testing again.
5. The owner tries the fuller editor, the cleaned voice and the smarter Pip on their own iPhone, and the list of fixes comes from that. PROGRESS.md says what hasn't been proven.
6. Put the real sample video in, with its manifest, once it's filmed.
7. Come back to payments: make `scripts/check.sh payments` pass, then try a real purchase in Apple's test environment.
8. Sign-in and accounts, so a plan and its minutes follow someone to another iPhone. It needs a server, which the owner sets up or approves first.
9. Send the first version to the App Store. Payments, the server in step 3 and a privacy address come first.
10. M5, when the owner says so.

## Saved for the next round

The owner is collecting ideas here. Build them together when they say the list is done.

1. **Quality, on the Export screen.** One row with three choices and a rough file size beside each: 1080p (Recommended, and already picked), 4K (only when the footage was filmed in 4K), and Smaller file (720p). No frame rate, bitrate or file type: the app keeps handling those. Today every save is at most 1080p. Try 4K on a real iPhone before trusting it, because it's heavier on the phone.

## Needed from the owner

- For the line test, which now comes down to GPT-6.2 Sol and Claude Opus 5.5: 10 to 20 real videos from different people with what should stay in each.
- A raw recording with its sound and mistakes left in. It stays off GitHub.
- An Apple developer team, to run the app on an iPhone.
- A privacy policy address, before the App Store.
