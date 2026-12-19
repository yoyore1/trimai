# TrimAI

A native iPhone app that makes a first cut from raw creator footage and lets the creator decide the rest. Swift, iOS 17 and later.

## Run it

You need a Mac with Xcode 16.2 or newer. Xcode 26 is needed only to send the app to the App Store, and for Apple’s newer speech recognition. On an older Xcode the app uses the recogniser every supported iPhone has.

1. Put the private `TrimAI-Claude` folder inside this one if you have it. Git ignores it.
2. Run `scripts/setup-sample.sh`. It puts the sample clip in place, or draws a plain stand-in without that folder.
3. Open `TrimAI.xcodeproj`, choose an iPhone simulator and press Run. The introduction plays first, and the sample project is waiting in Studio after it.

There's nothing to buy in a build you run yourself, so plan checks are off and every video goes through. Profile says so too. To try the plan screens against a pretend App Store, choose `TestStore/Plan.storekit` in Xcode under Product, Scheme, Edit Scheme, Run, Options. Nothing is ever charged there.

### On your own iPhone

The camera, spoken words and haptics need a real iPhone.

1. Sign in to Xcode with your Apple ID, under Xcode, Settings, Accounts.
2. Run `scripts/setup-iphone.sh`. It makes the sample clip and `Config/Signing.local.xcconfig`, fills in your team and a bundle ID nobody else uses, and opens the project. Git ignores that file. To do it by hand, copy `Config/Signing.example.xcconfig` instead.
3. Connect the iPhone, choose it in Xcode and press Run. The first time, the iPhone asks you to switch on Developer Mode and to trust your own developer account in Settings.

If your Mac can't have Xcode 26, GitHub can build the app with it for you. Do the steps above once, push your branch, wait for "iPhone build" to finish, then run `scripts/install-newer.sh`. It needs GitHub's `gh` tool, signed in.

## Check it

`scripts/check.sh` tests the packages, the app and every screen, and looks for anything private in the release version. The same file runs on GitHub after every push.

[PROGRESS.md](PROGRESS.md) says what has been proven and what hasn't. [PLAN.md](PLAN.md) has the milestones and [DECISIONS.md](DECISIONS.md) the reasons behind them.
