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
2. **Shape, in the editor.** 9:16 (Recommended), 16:9 for YouTube, 4:5 and 1:1 for feed ads, and As filmed. Drag the picture to choose what stays in the frame. Upright footage in a wide shape keeps its whole picture, with a blurred copy filling the sides, and can be switched to fill the screen. Captions and text fit the new shape by themselves.
3. **Overlays.** A photo or clip can sit on top of the video instead of covering all of it: a product shot in a corner, a logo, a screenshot. Drag it to move it, pinch to size it. Adding one asks "Full screen" or "On top". Pictures with a clear background keep it. The same goes for text: drag it anywhere. An overlay fades in and out quickly by itself, with nothing to set. No transitions between cuts: the owner dropped that idea.
4. **Light.** One "Auto adjust" button that sets everything by itself, then three sliders: Brightness, Contrast and Warmth. For the whole video, or one part picked on the strip. Holding the picture shows it without the change. The fix has to stay steady through a part, with no flicker. Off until someone turns it on, because it can change the colour of skin or a product. No filter packs. When a video is clearly too dark, Pip says so after the first cut, "This looks a bit dark. Want me to fix it?", with one tap for yes and one undo. He never changes the light without asking.
5. **One sound row under the strip.** It shows only when there's something on it. Record a voiceover, add a sound file from the phone, or pick any video in Photos and take only its sound. Drag it to move it, trim its ends, set its volume. Added sound gets quieter by itself while someone talks. The filmed voice stays joined to its picture. No music library: rights are a problem in paid ads, and trending sounds are best added in the app where the video is posted.
6. **"Speaking: English" on the screen before a cut starts.** It shows the language from Preferences, and a tap changes it for that one video. Listening and captions follow it. Nothing is guessed. English is the only language tested so far.
7. **TikTok guide lines.** While text or an overlay is being dragged on a 9:16 video, lines show where TikTok's buttons and caption will cover the picture. They are never in the saved video.
8. **Film another hook.** A button in Hooks, and an offer from Cue after filming in the app: "Want to film another hook?", with "Same video, different first line" under it. It can always be skipped. The new hook shows up in Hooks beside the first, ready to swap, and the rest of the edit stays. It has to work for imported videos too. Nothing but the hook may change: Pip marks the lines at the start he thinks are the hook, "Your new hook replaces this", and the creator can tap to mark more or fewer lines before anything is swapped. Whole sentences only. When Pip isn't sure he marks only the first sentence. A swap hides the old hook and never deletes it, and it plays into the next line before it's used. Test that every line after the hook stays exactly the same. Say "hook" everywhere on screen, never "opening", including the places that say "opening" today. Build this one last.
9. **Hold and drag on the strip.** Hold a part to pick it up, and drop it in a new place. The other parts move aside to show where it will land. Move, with earlier and later, stays for anyone who can't drag.
10. **One tip for Words.** The first time the editor opens, a short tip points at Words: "Tap a sentence to cut it." It shows once.
11. **TikTok Shop on the first question.** The first choice becomes "UGC & TikTok Shop", with "Brand deals, reviews, ads" under it. It stays one choice, because both film a person showing a product and Pip cuts them the same way.
12. **Real pictures beside Pip on the first question, once the owner sends them.** Five or six upright shots replace the grey stand-ins, there and on the cards of "Your week in edits". Ask before any picture of a person goes into this public repository. The demonstrations after it play a video, so they still need a real clip.
13. **Clearer second question.** "What slows you down?" stays, with "Pick your biggest headache." under it. The small lines say the problem, the way a creator would: "Cutting out the boring parts" / "Pauses, ums and mistakes", "Picking the best take" / "I said the same line five times", "Forgetting my lines" / "I keep looking away to read", "Checking the brief" / "Did I say everything they asked for?".
14. **3D Cue and Scout on the second question, once the owner sends them.** Pip is 3D on the first question and flat on this one. All three should match.
15. **A line with some humour, said by Pip.** Ideas: "You film. Pip does the boring part." and "Pip works weekends." The first could also be the main line on the App Store. Not "Fire my editor": another app uses it, and most people here edit their own videos. The owner hasn't picked where it goes.
16. **A calmer third question.** "How much time goes into editing?" gets a centred title with Pip beside it. The number of videos keeps the big number and the slider, without plus and minus. "Skip the estimate" goes, because Skip at the top does the same. The sound wave comes off the button. The weekly total stays.
17. **Pip hops.** A small hop when a question appears and a happier one when an answer is tapped. Not with Reduce Motion.
18. **A quote on the third question, only from a real person.** Someone who tried the app, in their own words, with their yes to the words and the name shown. Until there is one, the space holds a line from Pip that is clearly Pip's. After launch it can be a real App Store review. Never a made-up one.

After launch: save a version with every hook in one tap. Until then, swap and save one at a time.

After launch: work out the language by itself, choosing only between the languages set up on the iPhone, and keep the button to correct it. It needs real clips in other languages first.

What the app is for: someone making talking videos shouldn't need another editor for a normal one. It doesn't try to match a full editor, and a clean save can still be taken into one.

## Needed from the owner

- For the line test, which now comes down to GPT-6.2 Sol and Claude Opus 5.5: 10 to 20 real videos from different people with what should stay in each.
- A raw recording with its sound and mistakes left in. It stays off GitHub.
- An Apple developer team, to run the app on an iPhone.
- A privacy policy address, before the App Store.
