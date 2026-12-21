# Progress

Last updated 21 December 2026. Read this first, then PLAN.md and DECISIONS.md.

M0 to M4 are built, and the app is ready to try on a Mac simulator or an iPhone. README.md has the steps. Payments have their screens, their code and passing tests, but nothing is on sale yet: see Payments below. M5 and M6 haven't been started, also on the owner's instruction.

## The first real video, 19 December 2026

The owner cut a video on a real iPhone, from a build made with Xcode 16.2. The cut was wrong: nine tiny cuts in its first three seconds, then twelve seconds left untouched. Saving it also failed its check.

**Why.** That build can only use the older speech recogniser, and this was the first time it ran for real, because GitHub's Macs can't use it. While it listens it sends guesses whose times mean nothing. The app took every guess for speech, so the same words piled up at the start of the clip and were cut as repeats.

**What changed.**

- The app finds each stretch of talking from the sound, gives the recogniser one stretch at a time, and keeps only the answers it has settled. Guesses never become words.
- Words whose times can't be true are thrown out. The clip is then cut on its silences alone, and the app says so.
- A test build has "Copy test report" in a project's menu: what the phone heard, what was cut, and what the last save measured. A failed save also names the check it failed. Neither is in the version people would get.

**Proven.** The engine half: 130 tests, including the exact failure. The iPhone half now builds with Xcode 16.2, its 23 `TrimMedia` tests pass on a Mac, and the app installs and opens on a real iPhone. No code had to change. An Xcode error, "no member `hasBelievableTiming`", didn't come back in a clean build or in a fresh build in Xcode's own folder, so it was most likely Xcode not noticing the new file `Hearing.swift`.

**The second cut, same day.** The new listening ran on the iPhone: 25 seconds became 17, the words and their times were right, and the owner was happy with the middle and the end. The start was wrong in two ways, and both are fixed:

- The first try and the restart both stayed. The first try stopped halfway through a word, and the phone heard another word that starts the same way, so it looked like a different line. A broken-off word now counts as the same one, and a second "hey guys" after a pause counts as starting over.
- Four quiet seconds stayed because the phone was moving. The cut now opens shortly before the first line it keeps: one second at first, then a third of a second at the owner's request.

**The third cut, same day, another video.** The owner confirmed that the start, the repeated line and the ending are right. One pause of about 1.1 seconds in the middle was only shortened to 0.8. The recogniser had let the word before it run on into the silence, and the app believed it. Sound now decides where a word ends, so about 0.4 seconds of a pause like that stays.

**Proven.** The words the iPhone heard, run through the new rules on a Mac, give the cut the owner asked for. 150 engine tests and 23 `TrimMedia` tests pass, and 2,400 invented shoots score exactly as before.

**Not proven.** The shorter pause and the shorter start haven't been seen on the iPhone yet. Why the first save failed is still unknown: the report had no save in it.

**Next, on the iPhone.** Add the same video as a new project, because an old project keeps its old cut. Look at the pauses, then save it and copy the test report. Still to write: tests in `TrimMedia` for the older recogniser's path.

**Trying Apple's newer speech recognition.** The owner's iPhone has iOS 26, but this Mac can't have the newest Xcode. GitHub now makes that build, and `scripts/install-newer.sh` signs and installs it.

The first try made the cut worse: 2.6 quiet seconds at the start, long pauses left in, and some talking cut out. Run on the real sound, word times without gaps reproduce the quiet parts: the room looked too loud to trust, so nothing was cut. That is fixed, and the same sound goes from 17.7 seconds to about 12. Saving worked on the iPhone this time.

The owner says the next try was good, start and end included, except for one line that was said twice with a short pause between. The recogniser put a question mark after the first try, and a finished line only counted as repeated after 0.7 seconds of quiet. Now the first try goes whenever the second says all of it and carries on. The talking lost in the try before that was never explained, so watch for it.

## Saves that failed now and then

On 19 December a save on the owner's iPhone was thrown away: "The picture lasts 13.365 s instead of 13.203 s". Others had worked.

The file was most likely fine and the check was wrong. Video is stored with its frames slightly out of order, so a file can start late inside and tell the player to skip that part. The check didn't follow that. The late start is usually a frame or two, but when a camera misses some frames it can be as long as the gap, depending on which frame the gap falls on. Past 0.1 seconds the save was refused.

- Proven on a Mac: clips with missing frames gave the same message, and the files themselves ended where they should. With the check fixed, every one of those cuts saves and measures within 0.03 seconds. A file that really is too long, too short or damaged is still refused.
- Not proven: the same video saving on the owner's iPhone. This may also be why the very first save failed, but that one left no report.

## Rules or AI

Fixing one line at a time only fixes the mistakes already seen. `scripts/line-test.sh` gives our rules and six AI models the same test videos and counts the wrong cuts. The AI only picks which lines stay; our code still makes the cuts.

The first runs were on 19 December 2026, with made-up and written videos only, no real ones. The models in the table got every video twice:

| Who picks the lines | Made-up videos | Written ones | Videos that lost words | Usual wait | Cost for a test video |
| --- | --- | --- | --- | --- | --- |
| Our rules | 88 of 100 | 13 of 36 | 2 of 136 | None | Nothing |
| Claude Opus 5.5 | 188 of 200 | 72 of 72 | 2 of 272 | 1.7 s | 0.7 cents |
| GPT-6.2 Sol | 188 of 200 | 72 of 72 | 3 of 272 | 0.8 s | 0.16 cents |
| Kimi K3.1 Pro | 184 of 200 | 72 of 72 | 8 of 272 | 2.1 s, once 58 s | 0.37 cents |
| DeepSeek V4.1 Flash (14 December) | 181 of 200 | 71 of 72 | 8 of 272 | 4.7 s, once 62 s | 0.03 cents |
| Qwen4 Max | 178 of 200 | 72 of 72 | 12 of 272 | 4.9 s, once 34 s | 0.23 cents |
| Claude Haiku 5.5 | 155 of 200 | 65 of 72 | 40 of 272 | 2.7 s | Under a tenth of a cent |

- GPT-6.2 Sol is the one to beat: level with Opus, quicker, and about a quarter of the price. It came out the same, right or wrong, both times on every video.
- Three of the made-up videos can't be cut right by anyone, because of where the lines are split.
- Claude and GPT ran at medium effort. Kimi, DeepSeek and Qwen have no medium, so they ran at high, which is part of why they're slower.
- Left out after 60 videos: Sonnet 5.5 (43 right), Qwen4 35B (50 of 60), GLM 5.4 (52 of 58) and MiMo V2.6 Pro (57 of 59, but one answer took over two minutes).
- Claude wrote the written videos and the instructions, and the test videos are short. Real videos decide.

**In the owner's test build.** GPT-6.2 Sol can now pick the lines in the app itself, on the owner's own iPhone only. The iPhone still listens, and our code still cuts the pauses, trims the start and makes the video. Only the words are sent. Without a usable answer in 10 seconds, our own rules make the cut as before.

- Preferences has a "Smarter Pip" switch (first called "Pick lines online") under "Test build". It shows only when the app holds a key, which `scripts/install-newer.sh` adds on the owner's Mac. "Copy test report" says which lines were left out, how long it took, or why our rules did it instead.
- A line the model isn't sure about stays in, and the app asks about it: "Does this line belong?"
- Takes can still be swapped when the model keeps one whole take of a line. Otherwise what it left out can be put back in Cuts.
- Proven on a Mac: the model's saved answers for the 100 made-up videos, put through the app's cutting code, give the same 188 of 200, and the cut always holds exactly the lines that were picked. The app's own request got a right answer in 1.2 seconds. A wrong key, a timeout and no connection all fall back to our rules.
- The owner tried it on their iPhone on 19 December and called the cut amazing. The report from it hasn't been read yet.

## Could a model understand Ask Pip requests?

Pip knows a set of commands today. On 19 December GPT-6.2 Sol got 40 everyday requests, such as "bro im yapping too much", on five made-up videos, twice each. It could only answer with edits the app already has. `scripts/pip-test` holds the requests and the right answers, which were written before it was asked.

| Kind of request | Right |
| --- | --- |
| Cut the rambling | 16 of 16 |
| Make it punchier | 8 of 8 |
| Direct, such as "get rid of the sandwich" | 16 of 16 |
| Longer, messier video without full stops | 13 of 16 |
| Stronger start | 6 of 8 |
| Shorter, or under a length | 6 of 8 |
| Can't be done, or too vague | 4 of 8 |
| All | 69 of 80 |

- The usual wait was 1.5 seconds, the longest 5.8, and a request cost 0.28 cents. The edits were the same both times for 33 of the 40.
- The clear mistake: to reach 15 seconds it cut the opening line, both times.
- The rest can be argued about. It made sensible edits for "make it better" and "make it go viral" where the answer key wanted a question, said a start was already strong enough, and cut "so yeah that's everything I know so far".
- It never asked a question, not once in 80. The app can't count on it to, so every change needs to be shown before it happens.
- The same person wrote the videos, the instructions and the answers, so real requests on real videos will be harder.

**Third round, 19 December, with a new rule.** "Keep line 1 unless the person asks to lose it" was added to the instructions. Asked once each, 35 of the 40 were right, and the opening line survived the 15-second request. The other five can be argued about.

**In the owner's test build.** Ask Pip now uses it, under the same switch and key as picking lines. The switch is called "Smarter Pip".

- Four buttons: Punchier, Less rambling, Shorter, Stronger start. Anything can also be typed or said.
- Requests the phone is sure about stay on the phone. The rest go online: the request and the words, never the video.
- Pip shows the exact lines it would cut, with a tick on each that can be taken off, and plays the result before anything changes. One undo takes it all back.
- Without internet Pip says so, and simple requests still work.

## A fuller editor

Built on 19 December, at the owner's request. Every one of these can be undone, and the player and the saved file draw them from the same plan.

- **The strip.** Tap a part to pick it up, then trim, split, delete, zoom, change its speed or move it. Its ends can be dragged. Redo is always on screen.
- **Words.** Everything that was said, as a list. A tap cuts a sentence or brings it back.
- **Sound.** One switch cleans up the voice and evens it out, and a slider goes from 0 to 200%. New videos start with the switch on. Older projects keep their sound.
- **Text.** A title or an offer, with three looks, places and sizes, and a start and length.
- **Clips.** A photo or a silent clip covers the picture while the voice carries on.
- **Speed.** From half to double, for the whole video or one part. Voices keep their pitch.
- **Captions.** Three more styles: Bold, Marker and One word. A line no longer ends with one word left alone on the next.

The voice cleaner was measured on the owner's own recordings, on the Mac: the loud and quiet parts ended up about half as far apart in most, and the voice stood 4 to 14 dB further above the room. Nothing moved in time and nothing got loud enough to crackle.

**Not proven.** How the cleaned voice sounds to a person, adding a real photo or clip from Photos, and all of this on a real iPhone.

## The owner's list

Built on 19 December, after the fuller editor. Everything can be undone, and older projects open as they were.

- **Quality on Export.** 1080p (Recommended), 4K when the footage was filmed in 4K, or a smaller 720p file, each with a rough size.
- **Aspect ratio.** 9:16, 16:9, 4:5, 1:1 or as filmed, with a drag to choose what stays in the frame.
- **On top.** A photo or clip can sit on part of the picture. Drag and pinch it, or drag text, right on the video. Lines show where TikTok's buttons go while something is dragged.
- **Adjust.** Auto, Brightness, Contrast, Highlights, Shadows, Saturation and Warmth, for the whole video or one clip. When a video is clearly dark, Pip asks once.
- **Sound row.** A voiceover, a sound file, or the sound of a video from Photos. It gets quieter while someone talks.
- **Film another hook.** Cue offers it after filming, and Hooks has a button for it. The creator sees which lines the new hook replaces and can mark more or fewer.
- **Hold and drag on the strip**, one tip for Words, and "Speaking" on the screen before a cut starts.
- **First questions.** TikTok Shop is in the first one, the second is clearer, the third is calmer, and Pip hops.

**Proven, on a Mac and simulated iPhones.** Screen tests go through shapes, light, dragging, sounds, hooks, moving a part and quality. One films a video and then a second hook with a pretend camera, and follows both into the editor. Engine tests check that every line after a new hook stays exactly the same.

**Not proven.** A real voiceover, filming a hook with a real camera, 4K on an iPhone, bringing in a real video as a hook, and how good the file sizes on Export are. The test report now notes the real size beside the estimate.

**Found while testing.**

- Playing the video while a voiceover was being recorded could have silenced the recording. Fixed.
- A second pair of eyes read the code that simulators can't reach and found ten more bugs, all fixed. The worst: a slow sound import could undo newer edits, an upright hook could turn a wide video upright, closing the page while a hook was being added could lose it, a hook could go to the wrong video, and a phone call during a voiceover left the screen saying "Recording". Most have a test now. The phone call, a full iPhone and the disabled X haven't been tried on a real one.
- At double speed, about 2 in 100 cuts of iPhone-style footage had a short silence near the start. Apple's mixer didn't always get the sound out of the video in time. Faster clips now read their sound from a file of its own: no gaps in 200 tries. Normal speed never had it.
- The video tests froze twice on GitHub and passed the third time. Why isn't known yet. The check now saves where a stuck test is waiting. The one freeze on this Mac was a test asking the Mac to speak, and that now gives up after 90 seconds.
- **The freeze in GitHub's video tests is fixed.** Reading sound, and checking a saved file, held on to threads that the reading itself needed. With one thread allowed, the old code froze and the new one finished. `BufferWait` now waits on a thread of its own.
- **Written on 20 December, with the owner testing it by hand.** Seven fonts and any color, with sliders for the shade, for added text and captions. Scripts with no full stops split into short lines. "Filming for a brand?" in the + menu. Videos named after their first words. On the home screen: a New video button, Pip always moving a little, and clapping, sipping, waving, typing or napping, one after the other, a count of videos saved this week with a goal to pick, and covers that look for the face. In Profile: Delete account, which erases everything, and Log out, in test builds only. Preferences has titles for its choices, and its switches should no longer be cut off.
  - Passed: the rules and drawing tests, and on the smallest iPhone adding text, its font and color, Adjust with large text, and rehearsing a script.
  - Not passed yet: the screen tests for Delete account, Log out and caption colors. The first one tapped where the bottom menu is. Nobody has looked at the new home screen.
- **Pip climbs the savings line, 20 December.** He was meant to walk it already, but a sizing mistake made him invisible. He starts plain, smiles on the way and waves at the top.
- **Log in with Google, 20 December.** Offered once after the introduction, and always in Profile. The address and IDs come from `Config/Signing.local.xcconfig`, and `scripts/install-newer.sh` adds them to GitHub's build. Nobody has logged in on a real iPhone yet, so this is unproven. Only testers added in Google's settings can log in for now. Delete account asks the server to remove the account through `delete_my_account`, which strangers can't call. Nobody has deleted a real account with it yet.
- **Log in with Apple, 21 December.** The button sits above Google's, after the introduction and in Profile. It only shows in a copy whose signing file allows it, and `scripts/install-newer.sh` checks that. Apple gives the name only the very first time, so the app keeps it then. It's switched on at Apple and on the server, and both versions of the app compile. Nobody has logged in with it yet.
- **Apple's page for the app is filled in, 21 December.** The words, age rating, privacy answers, countries and a picture of the offer for each plan. Nothing has been sent for review. Still missing there: a build, pictures of the app, the privacy address, a support address and someone for Apple to contact.
- **Smarter Pip goes through our own server, 21 December.** The AI key lives there instead of in the app, so everyone can have it. `Server/` has the code. It only answers someone whose plan Apple has signed for, only the app's two questions, and only so many times a day. It keeps no words. The app asks "Let Pip use AI?" once, at the first video, and Smarter Pip in Preferences turns it on or off. Help says what leaves the iPhone.
  - Checked: a made-up Apple shows that fake, changed, expired, refunded and other apps' purchases are refused, on the live server too. The daily count works and strangers can't touch it. The AI answered a made-up video under the setting that only allows hosts that don't train on the words.
  - The owner put the key on the server, which says it's ready, but it only answers someone with a plan. The copy on the owner's iPhone carries its own key until it's signed with the file that lets it buy one.
  - Not proven: a real purchase from an iPhone getting an answer.
- **A privacy policy is written, 21 December.** `docs/privacy.html`. It isn't online yet and needs an email address people can write to.
- **The teleprompter scrolls instead of swapping, 21 December.** The owner tried it on an iPhone: following the voice works, but lines jumped while being read and one moved on too early. Now the line being said stays in one place, the last one stays above it, faded, and the next waits below. Said words dim. A finished line only makes way once the next one starts, or after about half a second without a new word. A misheard last word, like a name, still counts. Words that also appear later in the script can't pull it ahead. Long sentences no longer break after a small word such as "the". The rules are tested. A real voice hasn't been tried on this version yet.
- **The teleprompter forgives names and short forms, 21 December.** The owner's own name was never understood. Now the phone is told the script's longer words, names first, before it listens. A name that still comes out as one to three other words ("rob in" for "Robin") ends its line. Words of 4 or more letters spelled nearly the same count ("lipstik"), short ones never do. "My name's" is "my name is", "I'm" is "I am", "gonna" is "going to", either way round. Fast talk that arrives twelve words at a time keeps up, and "um" and "uh" are ignored. Tested in the rules, not yet with a real voice.
- **Footage for a voiceover, 21 December.** A clip with nobody talking, or only a few stray words, is kept. Pip only trims the shake at its start and end and long stretches where nothing moves. In the editor Pip asks "Nobody's talking. Adding a voiceover?" (once, and undo brings it back). After recording, Pip listens to the voice on the phone, cuts its long pauses and retakes, and shortens each clip so the picture changes at the end of a sentence. Quiet moments in talking videos now ask "Quiet part, keep it?". The rules are tested. Nothing has been tried on real footage or a real voice, and the numbers for "barely moves" are guesses until the owner's test clips. Matching each line to the right moment needs vision, after the test.
- **The teleprompter keeps up with fast talk, 21 December.** The owner found it slow or stuck when talking quickly. Two reasons were ours: the script only moved once the phone reported the same place twice, a word or two apart, and fast talk jumps further than that between reports; and one misheard last word threw a whole report away. Now four or more words in a row that carry on from where the script was move it at once, a second report only has to point the same way, and one or two wrong words at the end are skipped. On iOS 26 it listens with Apple's newer recogniser, which is quicker, when its files are already on the phone (cuts download them); otherwise with the older one. That part only exists in GitHub's builds and hasn't been tried with a real voice. GitHub now asks for two kinds of Mac at once, because its newest ones were sometimes all busy.
- **Follow my voice, 20 December.** A switch on the script turns it on or off, also in the middle of a take. Rehearsing now listens too, with the camera off and nothing recorded, and ends after the last line. Switched off, the arrows move the script and a rehearsal scrolls by itself. Matching words to lines is tested. Following a real voice on an iPhone isn't proven yet.
- **A new hook is cut like a whole video, 20 December.** The same line picking, the same pauses, a third of a second before the first word, and no dead air or false starts. A hand reaching for the phone at the end goes too. What was left out is in Cuts and can be brought back. Hooks added before this keep the cut they had. Tested with made-up words, not yet with a real hook.
- **Everything added has its own row, 20 December.** Text, then clips and photos, then sounds, always all in view under the strip instead of one kind at a time. Past four rows they slide up and down. A row stays where it is when its text or clip is changed. **Select whole video**, above the strip, puts whatever is held on the whole video, or else what's added next. It stays that way when the cut or the hook changes. A second tap, **Unselect all**, puts it back where it was. A clip or sound that's shorter stops at its own end. The rules are tested. Nobody has checked the rows on a screen yet.
- Text, sound and Adjust are changed under the video, which stays on screen and shows every change at once. Text has bars under the strip like sounds do: drag one to move it, drag its ends for how long it stays. Text, sounds, photos and clips on top can be duplicated. Checked on simulated iPhones.
- A new hook that also says the next line no longer plays that line twice. A hook added before this keeps the lines it had. Tap them in Hooks to change that.
- "Compare" is now "Original", and "Pip's cut" is "Pip's edit".
- Captions and added text can be dragged, pinched, or pulled by a corner right on the video. Captions that get big go on to a second row. Checked on simulated iPhones.
- Erasing a clip or hook that was filmed in the app asks first, because it's the only copy.
- `scripts/check.sh` made a new simulated iPhone SE on every run, because it read the brackets in the name as a pattern. Fixed.
- On this Mac the sound system had stopped answering, so previews stood still at 0:00, even for a plain clip, and Apple's own sound player failed the same way. It isn't the app.

## Pauses that flow

After that cut the owner asked for pauses that flow better. Three things changed, all in how a chosen line is joined to the next. Which lines stay is untouched.

- **Pauses aim for a total.** Before, a pause was a fixed amount plus some room on each side, and the total changed from cut to cut. Now everything from the last sound to the next one counts. A pause that would lose less than 0.1 seconds isn't cut.
- **Breaths stay whole.** Soft sound just before a line, up to a third of a second, stays with that line and goes when it goes. A breath can make a pause longer than the pace asks for.
- **The room never drops out at a cut.** The two sounds run into each other for 40 milliseconds. Apple's mixer needs about 25 to go from silent to full, so the old 8 millisecond fades were really small dips.

| Quiet that is heard | Relaxed | Natural | Tight |
| --- | --- | --- | --- |
| Middle of a sentence | 0.30 s | 0.22 s | 0.14 s |
| End of a sentence | 0.50 s | 0.35 s | 0.22 s |

Measured on a Mac with the sound of two of the owner's videos and made-up words, the old pauses came out at 0.38 to 0.44 seconds on Natural and 0.62 to 0.68 on Relaxed, whether a sentence had ended or not. The new ones land on the table, and one is 0.30 because of a breath. An edit the owner recorded earlier had pauses of 0.58 and 0.68, which looks like Relaxed.

- Proven: 168 engine tests and 25 `TrimMedia` tests pass, and the invented shoots score exactly as before. Older projects keep the pauses they had.
- Not proven: how it sounds. The numbers are a first guess, for the owner to judge by ear. The test report now lists the pace and every pause, in the cut and as filmed.

## What has been proven

Everything here ran on [GitHub's Macs, run 50439826566](https://github.com/yoyore1/trimai/actions/runs/50439826566), on simulated iPhones.

| Check | Result |
| --- | --- |
| `packages`: edit engine (106 tests), and import, sound, rendering and saving (23 tests) | Passed |
| `release`: nothing private, unfinished or from the sample is in the version people would get | Passed |
| `app`: library and first cut from a generated video, the coffee revision from start to finish, and its two saved videos opened and inspected | Passed |
| `screens`: first launch, all four demonstrations, coming back halfway, empty Studio, script and rehearsal, Ask Pip, cuts, Profile | Passed, 7 walkthroughs |
| `dark`, `small`, `large`: the same screens in dark mode, on an iPhone SE with Reduce Motion, and with large text | Passed, 6 walkthroughs each |
| `payments`: buying, trials, refunds and minutes | All 15 pass on the owner's Mac. They fail on GitHub's, so its runs leave them out |

Saved files match the preview frame for frame at every join, and sound stays with the picture.

## The first cut

The first repeat finder got 111 of 600 invented messy shoots right, so it was rebuilt. An invented shoot is a script said with retakes, broken-off lines, muttering, pauses inside lines and second openings. Three sets of 400 were tried for each way of speaking:

| How it was said | Cut exactly right | Something said went missing |
| --- | --- | --- |
| Careful | 1187 of 1200 | 0 |
| Hurried | 1097 of 1200 | 3 |
| Words misheard by the recogniser | 927 of 1200 | 5 |

The rest mostly kept an extra line. These are invented, not real people, so real footage may do better or worse. `MessyShootTests` runs one set on every push and fails below 97%, 90% and 70%, or when more than 1% of shoots lose something.

A 20-minute video with 3,269 words takes about 7 seconds to work out in a test build on a PC. Listening to it comes on top.

A computer voice read the coffee script with a broken-off line and a “wait”, and one of GitHub’s Macs listened to it and cut it: 15.2 seconds became 7.6. The broken-off line and the “wait” (heard as “weight”) went, and all four real lines stayed. A computer voice isn’t a person.

## Not proven

| What | Why |
| --- | --- |
| How well real voices are heard and cut | Only one real recording has been tried |
| The camera, haptics, heat and long recordings | Simulators don't have them |
| Purchases | Set aside. See below |
| The sample video | It's a silent stand-in until the real one is filmed. GitHub's Macs draw a plain one |

## Payments

There are three plans: a week, a month with a free trial, and a year whose minutes start again every month. On 20 December all 15 payment tests passed on the owner's Mac with Xcode 16.2, against the pretend App Store: buying, the trial, cancelling, running out, a refund, a parent's approval, restoring and the minutes. They still fail on GitHub's Macs, where that store never loads its products (`SKInternalErrorDomain` 3), so the fault is there and not in the app.

The app's page and its three plans now exist at Apple, not yet sent for review. RevenueCat is told about every sale by Apple itself, so the app needs no code for it. No sale has gone through yet, so that link is set up but unproven.

`scripts/install-newer.sh` puts the real plans and minutes from `Config/Signing.local.xcconfig` into the build for the owner's iPhone. The real bundle ID makes it a second app there, and projects stay in the old one. Purchases need a signing file made for that exact bundle ID, not the general one.

Not done yet: a purchase in Apple's test environment. Each plan has a picture for Apple's reviewers, but it has to be taken again once the privacy link and the real sample clip are in. When a test build finds nothing to sell, it lets every video through and says so in Profile. Release builds need a working plan before they cut anything new. With real plans in the local file, the payment tests need the stand-in IDs back, because the pretend store knows no others.

## Known limits

- Minutes are counted on the phone. They don't follow someone to a second iPhone without a server.
- Pip follows a set of commands. Only the owner's test build can ask an AI model.
- Work pauses when the app leaves the screen.
- On iOS 26 the first video takes longer, because the iPhone downloads Apple's speech files once.
- The price and minutes in Git are stand-ins. Real minutes go in `Config/Signing.local.xcconfig`, and the real price comes from App Store Connect.

## Running the checks

A simulator that has only just started can drop its very first touch. The screen tests try that touch once more and print `FIRST TOUCH LOST` when they had to.

- Engine on Windows: `& .\scripts\test-engine.ps1`
- On a Mac: `scripts/check.sh`, or one part, such as `scripts/check.sh screens`
- Every push runs all parts except `payments` on GitHub's Macs, which are free while the repository is public. A new push cancels a run that's still going.
