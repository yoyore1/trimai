# TrimAI

A native iPhone app that makes a first cut from raw creator footage and lets the creator decide the rest. Swift, iOS 17 and later.

## Run it

You need a Mac with Xcode 26 or newer.

1. Put the private `TrimAI-Claude` folder inside this one if you have it. Git ignores it.
2. Run `scripts/setup-sample.sh`. It puts the sample clip in place, or draws a plain stand-in without that folder.
3. Open `TrimAI.xcodeproj`, choose an iPhone simulator and press Run. The introduction plays first, and the sample project is waiting in Studio after it.

Purchases use a pretend App Store, so nothing is charged.

### On your own iPhone

The camera, spoken words and haptics need a real iPhone.

1. Copy `Config/Signing.example.xcconfig` to `Config/Signing.local.xcconfig`, then fill in a bundle ID and your team ID.
2. Connect the iPhone, choose it in Xcode and press Run.

## Check it

`scripts/check.sh` tests the packages, the app and every screen, and looks for anything private in the release version. The same file runs on GitHub after every push.

[PROGRESS.md](PROGRESS.md) says what has been proven and what hasn't. [PLAN.md](PLAN.md) has the milestones and [DECISIONS.md](DECISIONS.md) the reasons behind them.
