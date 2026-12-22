# Plan

TrimAI makes a first cut from raw creator footage on the iPhone, and the creator decides the rest. Native Swift, iOS 17 and later.

| Milestone | What it means | State |
| --- | --- | --- |
| M0 | App shell: Studio, Create, Profile, design system | Built and checked on simulators |
| M1 | The editor, shown on the coffee sample | Built and checked on simulators, saved videos included |
| M2 | Real videos: import, record, automatic first cut | Built. Checked with generated clips, a computer voice and invented shoots. One real video so far, and the camera needs a real iPhone |
| M3 | Ask Pip, the brand brief, best take | Built and checked on simulators. A smarter Pip is in the owner's test build |
| M4 | First launch and subscription | First launch is built and checked on simulators. Payments are built, with three plans, and their tests pass on the owner's Mac. A real test purchase is left |
| M5, M6 | Creator test and final checks | Not started, on the owner's instruction |

PROGRESS.md says what each check covered.

## Next

1. Get the first cut right on the owner's own video. Three tries on a real iPhone so far. The third got the start, the repeated line and the end right, and a pause it left too long has been fixed since. PROGRESS.md says what to check next.
2. Tune the cutting on real recordings. Its thresholds come from invented shoots.
3. Let the owner try GPT-6.2 Sol's line picking on their own iPhone. The server that holds the key, the daily limit, the question before any words are sent and the words in Help are built. The key is on the server. Left: an answer to a real purchase has to be seen. The key must never be in an app that other people can download.
4. Tune the new pauses by ear: the owner compares Relaxed, Natural and Tight on a new project. Ideas for after that: a small zoom on some cuts, off unless someone turns it on, and letting the online model mark where a new topic starts so the pause there can be longer. The second changes the question it was tested with, so it needs testing again.
5. The owner tries the fuller editor, the cleaned voice and the smarter Pip on their own iPhone, and the list of fixes comes from that. PROGRESS.md says what hasn't been proven.
6. Put the real sample video in, with its manifest, once it's filmed.
7. Finish payments: try a purchase in Apple's test environment, see it arrive in RevenueCat, and add the pictures Apple wants for each plan. The plans and RevenueCat are set up.
8. Finish sign-in. Logging in with Google and with Apple is built. Left: prove both on the owner's iPhone, deleting an account included, telling Apple to forget the login when an account is deleted, which Apple requires and which needs a key from Apple on our server, opening Google's to everyone in Google's settings, and the final bundle ID there too. After that, a plan and its minutes can follow someone to another iPhone.
9. Send the first version to the App Store. Payments, the key on the server in step 3 and a privacy address come first.
10. M5, when the owner says so.

## Editing any kind of video

Decided 22 December 2026: the app grows to edit any video someone films, not more niches. Every edit comes down to the same five choices: what to keep, in what order, how long each part lasts, what goes on top (text, music, other shots, zooms) and how it feels. Only what decides "what to keep" changes from one kind of video to the next. So there is one engine that reads more signals, and the editor, undo, Review cuts, saving and `RenderPlan` stay the same for every kind.

| Kind of video | What decides the cut | State |
| --- | --- | --- |
| Talking to the camera | The words | Built |
| A voiceover over action | The voice, and what's in the picture | Voice built. The picture needs vision |
| Montage: cinematic, travel, product, day in the life | The beat of the music, and the best-looking shots | Not started |
| How-to, cooking, unboxing | The steps, in order | Partly, from the words |
| Podcast, reaction | Who is talking, and how lively it is | Partly |

In this order:

1. **Vision test.** Small pictures from the owner's own clips go to a few cheap vision models. Each says what happens in each shot, and whether it's sharp, steady, well lit and has a face in it. The test scores them against what the owner says is there, and measures the cost and time for each video. Needs: the owner's clips, their yes to sending pictures, and money on the OpenRouter account. Item 4 under "Waiting for the owner" is the same test.
2. **Voiceover over action, finished.** With vision, Pip puts each spoken line over the shot it describes and keeps the best part of each shot, not only the steadiest.
3. **Music montage.** Find the beats in the song, let vision rank the shots, and change shots on the beat. One feature covers cinematic, travel, product and day-in-the-life videos.
4. **A feel to pick.** Calm, fast or cinematic sets the pace, the music level and the transitions. It changes the numbers only, never which edit path is used.

What stays true for every kind: the originals are never changed, Pip says why he cut something, every cut can be undone, and Pip asks before any picture leaves the iPhone.

## Waiting for the owner

The list the owner collected was built on 19 December 2026, and PROGRESS.md says what each part covers. These are left because they need something only the owner has.

1. **Real pictures beside Pip on the first question.** Five or six upright shots replace the grey stand-ins, there and on the cards of "Your week in edits". Ask before any picture of a person goes into this public repository. The demonstrations after it play a video, so they still need a real clip.
2. **3D Cue and Scout on the second question.** Pip is 3D on the first question and flat on this one. All three should match.
3. **A quote on the third question, only from a real person.** Someone who tried the app, in their own words, with their yes to the words and the name shown. Until there is one, the space holds a line from Pip that is clearly Pip's. After launch it can be a real App Store review. Never a made-up one.
4. **Vision for voiceover footage.** The owner films 3 or 4 silent clips and types what they'd say over each. Then a test of cheap vision models picks the one that best finds the actions, so Pip can put each line on the moment it describes. Sending small pictures needs the owner's yes, the app's words about videos staying on the phone must change, and people must be asked first.

## After launch

- Save a version with every hook in one tap. Until then, swap and save one at a time.
- Work out the language by itself, choosing only between the languages set up on the iPhone, and keep the button to correct it. It needs real clips in other languages first.

What the app is for: someone making talking videos shouldn't need another editor for a normal one. It doesn't try to match a full editor, and a clean save can still be taken into one.

## Needed from the owner

- For the line test, which now comes down to GPT-6.2 Sol and Claude Opus 5.5: 10 to 20 real videos from different people with what should stay in each.
- A raw recording with its sound and mistakes left in. It stays off GitHub.
- An Apple developer team, to run the app on an iPhone.
- An email address for the privacy policy in `docs/privacy.html`, and a yes to putting it online.
