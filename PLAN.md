# Plan

TrimAI makes a first cut from raw creator footage on the iPhone, and the creator decides the rest. Native Swift, iOS 17 and later.

| Milestone | What it means | State |
| --- | --- | --- |
| M0 | App shell: Studio, Create, Profile, design system | Studio and Create written, never compiled. Profile missing |
| M1 | The editor, shown on the coffee sample | Engine and export tested. Screens written, never compiled |
| M2 | Real videos: import, record, automatic first cut | Tested on generated clips. Real speech unproven. Camera screen missing |
| M3 | Ask Pip, the brand brief, best take | Logic tested. Screens written, never compiled |
| M4 | First launch and subscription | Logic tested. Screens missing |
| M5, M6 | Creator test and final checks | Not started, on the owner's instruction |

## Order of the remaining work

1. Write the eight missing screens listed in PROGRESS.md.
2. Add the permission texts, the plan product ID and a StoreKit test file to the project.
3. Push, then fix what the Mac build reports until packages, app and release all pass.
4. Add `scripts/setup-sample.sh`, a generated clip for GitHub's Macs, and a UI test of the M1 demonstration.
5. Compare screenshots with the designs on a small and a large iPhone, in dark mode, with large text and with Reduce Motion.
