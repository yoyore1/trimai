#!/bin/bash
# Gets this copy ready to run on your own iPhone, then opens it in Xcode.
# It makes the sample clip and the signing file, and fills in your Apple team when Xcode already knows it.
# Safe to run again: values you've set yourself are left alone.
#
#   scripts/setup-iphone.sh
set -uo pipefail
cd "$(dirname "$0")/.."

# Xcode has to be there, and new enough.
version="$(xcodebuild -version 2>/dev/null | head -1 | sed 's/[^0-9.]//g')"
if [ -z "$version" ]; then
  echo "Xcode isn't ready on this Mac. Open Xcode once, let it finish installing, then run this again."
  echo "If it is installed, run this and try again:  sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi
major="${version%%.*}"; minor="${version#*.}"; minor="${minor%%.*}"
if [ "$major" -lt 16 ] 2>/dev/null || { [ "$major" -eq 16 ] && [ "${minor:-0}" -lt 2 ] 2>/dev/null; }; then
  echo "This Mac has Xcode $version. TrimAI needs Xcode 16.2 or newer, which is free in the App Store."
  exit 1
fi
echo "Found Xcode $version."
if [ "$major" -lt 26 ] 2>/dev/null; then
  echo "Xcode 26 would add Apple's newer speech recognition. Without it the app uses the one every iPhone has."
fi

# The sample clip. Without it the app still runs, with an empty Studio.
if [ ! -f Fixtures/SweetCoffee/raw0.mp4 ]; then
  scripts/setup-sample.sh || echo "The sample clip couldn't be made. The app still runs, with an empty Studio."
fi

# Teams that Xcode knows from the Apple accounts signed in to it, paid ones first. Then any signing certificate on this Mac.
teams() {
  for key in IDEProvisioningTeamByIdentifier IDEProvisioningTeams; do
    defaults read com.apple.dt.Xcode "$key" 2>/dev/null
  done | awk '
    /\{/ { id = ""; free = 0 }
    /teamID *=/ { v = $0; sub(/.*= *"?/, "", v); sub(/"?;.*/, "", v); id = v }
    /isFreeProvisioningTeam *=/ { free = ($0 ~ /= *"?1/) ? 1 : 0 }
    /\}/ { if (id != "") print free " " id; id = "" }
  ' | sort -u | cut -d' ' -f2
  security find-certificate -a -c "Apple Development" -p 2>/dev/null | openssl x509 -noout -subject 2>/dev/null \
    | sed -n 's/.*OU *= *\([A-Z0-9]\{10\}\).*/\1/p'
}

file="Config/Signing.local.xcconfig"
value() { [ -f "$file" ] && sed -n "s/^$1 *= *//p" "$file" | tail -1 | tr -d '\r' | sed 's/[[:space:]]*$//'; }

# A bundle ID has to be one nobody else uses, so a new copy gets a random one. The stand-ins don't count as yours.
id="$(value TRIM_BUNDLE_ID)"
case "$id" in
  ""|com.yourcompany.trimai|com.example.trimai) id="dev.trimai.build$(uuidgen | tr -d '-' | tr 'A-F' 'a-f' | cut -c1-6)" ;;
esac

team="$(value DEVELOPMENT_TEAM)"
case "$team" in
  ""|YOURTEAMID) team="$(teams | grep -E '^[A-Z0-9]{10}$' | head -1)" ;;
esac

{
  if [ -f "$file" ]; then
    grep -vE '^(TRIM_BUNDLE_ID|DEVELOPMENT_TEAM) *=' "$file"
  else
    echo "// Made by scripts/setup-iphone.sh for this Mac. Git ignores this file."
    echo "// The bundle ID is a random one for trying the app. Put your real one here before the App Store."
  fi
  echo "TRIM_BUNDLE_ID = $id"
  if [ -n "$team" ]; then echo "DEVELOPMENT_TEAM = $team"; fi
} >"$file.new"
mv "$file.new" "$file"
echo "Signing file ready: $file"

[ -n "${TRIM_NO_OPEN:-}" ] || open TrimAI.xcodeproj

echo
echo "Now, in Xcode:"
step=1
if [ -z "$team" ]; then
  echo "  $step. Xcode doesn't know your Apple account yet. Open Xcode > Settings > Accounts, press + and sign in"
  echo "     with your Apple ID. Then run this script again and it fills in your team."
  echo "     If it still doesn't, choose it by hand: click the blue TrimAI icon at the top of the left sidebar,"
  echo "     then TrimAI under Targets, then Signing & Capabilities, then Team."
  step=$((step + 1))
else
  echo "  Your team ($team) is filled in."
fi
echo "  $step. Plug in your iPhone, unlock it and tap Trust."
echo "  $((step + 1)). At the top of the Xcode window, click the phone name next to TrimAI and choose your iPhone."
echo "  $((step + 2)). Press the Run button, the triangle at the top left."
echo
echo "The first time, the iPhone asks for two things in Settings:"
echo "  Privacy & Security > Developer Mode: switch it on and let the phone restart."
echo "  General > VPN & Device Management: trust your developer account, if the app won't open."
