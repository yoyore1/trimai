#!/bin/bash
# Builds and tests TrimAI on a Mac. GitHub's build machines run this same file.
#
#   scripts/check.sh            packages, app, screens and release
#   scripts/check.sh packages   the edit engine and the video code
#   scripts/check.sh app        the app's own tests, and the two videos the coffee demonstration makes
#   scripts/check.sh screens    every screen on a simulated iPhone, from the first run onwards
#   scripts/check.sh release    that nothing private or unfinished is in the version people would get
#   scripts/check.sh dark       the same screens in dark mode on the biggest iPhone
#   scripts/check.sh small      on the smallest iPhone, with Reduce Motion on
#   scripts/check.sh large      with large text
#   scripts/check.sh old        the same on the oldest Xcode the app supports, 16.2
#   scripts/check.sh phone      an unsigned build for a real iPhone, which scripts/install-newer.sh signs and installs
#   scripts/check.sh payments   buying, trials and minutes against a pretend App Store. It passes on a Mac of your own and
#                               fails on GitHub's, so nothing else runs it. See PROGRESS.md
#
# Results go to CheckResults/, which Git ignores.
set -uo pipefail
cd "$(dirname "$0")/.."
results="$PWD/CheckResults"
build="${TMPDIR:-/tmp}/trimai-build"
mkdir -p "$results"
failed=0

say() { printf '\n== %s\n' "$1"; }
result() { if [ "$1" -eq 0 ]; then echo "PASSED: $2"; else echo "FAILED: $2"; failed=1; fi; }
# Shows what matters. The full log is kept next to the results.
important() { grep -E "^SPEECH:|FIRST TOUCH LOST|error:|Fatal error|failed|recorded an issue|Test run with|Executed [0-9]+ test|\*\* " | grep -vE "^[[:space:]]*(builtin|cd |export )" | sort -u | head -80; }

# A stuck test stops the check instead of holding it up for an hour.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

packages() {
  for name in TrimCore TrimMedia; do
    say "$name"
    limit 480 swift test --package-path "Packages/$name" --scratch-path "$build/$name" >"$results/$name.log" 2>&1 &
    local tests=$!
    # When something hangs, this is the only way to learn where.
    (
      sleep 300
      for stuck in $(pgrep -f "${name}PackageTests"); do /usr/bin/sample "$stuck" 3 -mayDie -file "$results/$name-stuck-$stuck.log"; done
    ) >/dev/null 2>&1 &
    local watch=$!
    wait $tests
    local code=$?
    pkill -P $watch 2>/dev/null; kill $watch 2>/dev/null; wait $watch 2>/dev/null
    important <"$results/$name.log"
    [ $code -eq 0 ] || tail -25 "$results/$name.log"
    result $code "$name tests"
  done
  [ -z "${CI:-}" ] || setup
}

# The one-step iPhone setup, on a Mac with no Apple account: once from nothing, once over the untouched example.
# Only on GitHub's Macs, because it removes the signing file afterwards.
setup() {
  say "iPhone setup"
  local file=Config/Signing.local.xcconfig code=0
  rm -f "$file"
  TRIM_NO_OPEN=1 scripts/setup-iphone.sh >"$results/Setup.log" 2>&1 || code=1
  grep -qE '^TRIM_BUNDLE_ID = dev\.trimai\.build[0-9a-f]{6}$' "$file" || code=1
  cp Config/Signing.example.xcconfig "$file"
  TRIM_NO_OPEN=1 scripts/setup-iphone.sh >>"$results/Setup.log" 2>&1 || code=1
  grep -qE '^TRIM_BUNDLE_ID = dev\.trimai\.build[0-9a-f]{6}$' "$file" || code=1
  ! grep -qE 'YOURTEAMID|^TRIM_BUNDLE_ID = com\.yourcompany' "$file" || code=1
  grep -q 'TRIM_PRIVACY_URL' "$file" || code=1
  cat "$results/Setup.log"; echo "--"; cat "$file"
  rm -f "$file"
  result $code "iPhone setup script"
}

# The newest simulator with this name. Makes one when the Mac only has newer phones.
simulator() {
  local found; found="$(xcrun simctl list devices available | grep -F "    $1 (" | tail -1 | grep -oE "[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}")"
  [ -n "$found" ] || found="$(xcrun simctl create "$1" "$1" 2>/dev/null)"
  echo "$found"
}

sample() { [ -f Fixtures/SweetCoffee/raw0.mp4 ] || scripts/setup-sample.sh; }

# Builds first and starts the phone afterwards. Doing both at once takes GitHub's Macs far longer.
prepare() {
  sample
  limit 1500 xcodebuild build-for-testing -project TrimAI.xcodeproj -scheme TrimAI -destination "id=$1" -derivedDataPath "$build/app" >"$results/Build.log" 2>&1
  local code=$?
  important <"$results/Build.log"
  result $code "app build"
  [ $code -eq 0 ] && xcrun simctl bootstatus "$1" -b >/dev/null
  code=$?
  [ $code -eq 0 ] && echo "The phone is ready"
  return $code
}

# run <simulator> <name> <what to test...>
run() {
  local id="$1" name="$2"; shift 2
  local only=(); for part in "$@"; do only+=("-only-testing:$part"); done
  rm -rf "$results/$name.xcresult" "$results/Screenshots/$name"
  limit "${seconds:-1500}" xcodebuild test-without-building -project TrimAI.xcodeproj -scheme TrimAI -destination "id=$id" -derivedDataPath "$build/app" \
    -resultBundlePath "$results/$name.xcresult" "${only[@]}" >"$results/$name.log" 2>&1
  local code=$?
  important <"$results/$name.log"
  pictures "$name"
  result $code "$name"
}

# Takes the pictures out of the results and gives them their names back.
pictures() {
  local folder="$results/Screenshots/$1"
  xcrun xcresulttool export attachments --path "$results/$1.xcresult" --output-path "$folder" >/dev/null 2>&1 || return
  python3 - "$folder" <<'PYTHON'
import json, os, re, sys
folder = sys.argv[1]
for test in json.load(open(os.path.join(folder, "manifest.json"))):
    prefix = re.sub(r"\W+", "", test.get("testIdentifier", "").split("/")[-1])
    for item in test.get("attachments", []):
        name = re.sub(r"_\d+_[0-9A-F-]{36}", "", item["suggestedHumanReadableName"])
        # GitHub turns away the whole upload over one of these.
        name = re.sub(r'[":<>|*?/\\\r\n]', "", name)
        os.rename(os.path.join(folder, item["exportedFileName"]), os.path.join(folder, f"{prefix} {name}"))
os.remove(os.path.join(folder, "manifest.json"))
PYTHON
}

# The finished videos, taken off the simulated phone.
videos() {
  local app="$build/app/Build/Products/Debug-iphonesimulator/TrimAI.app" folder="$results/Videos"
  local home; home="$(xcrun simctl get_app_container "$1" "$(/usr/libexec/PlistBuddy -c "Print CFBundleIdentifier" "$app/Info.plist")" data)"
  rm -rf "$folder"; mkdir -p "$folder"
  find "$home/Library/Application Support/TrimAI/Exports" -name '*.mp4' -exec cp {} "$folder" \;
  [ "$(cd "$folder" && ls *.mp4 | tr '\n' ' ')" = "Sweet-Coffee-V1-Hook1-Clean.mp4 Sweet-Coffee-V2-Hook2-Captions.mp4 " ]; result $? "both coffee videos were saved"
  swift scripts/inspect-video.swift "$folder" "$folder"/*.mp4; result $? "both coffee videos open"
}

app() {
  local id; id="$(simulator "${TRIM_SIMULATOR:-iPhone 17}")"
  say "App on simulator $id"
  prepare "$id" || return
  seconds=480 run "$id" "Unit" TrimAITests/LibraryTests TrimAITests/ResourceTests
  echo "NOT CHECKED: payments, which are set aside for now. scripts/check.sh payments runs them"
  run "$id" "Coffee" TrimAIUITests/CoffeeTests
  videos "$id"
}

payments() {
  local id; id="$(simulator "${TRIM_SIMULATOR:-iPhone 17}")"
  say "Payments on simulator $id"
  prepare "$id" || return
  seconds=480 run "$id" "Payments" TrimAITests/PlanTests
}

screens() {
  local id; id="$(simulator "${TRIM_SIMULATOR:-iPhone 17}")"
  say "Every screen on simulator $id"
  prepare "$id" || return
  run "$id" "Walkthrough" TrimAIUITests/FirstRunTests TrimAIUITests/ScreenTests
  run "$id" "Looks" TrimAIUITests/LookTests
}

# look <phone> <name> <text size> <light or dark> <reduce motion>
look() {
  local id; id="$(simulator "$1")"
  say "$2 on $1, simulator $id"
  prepare "$id" || return
  xcrun simctl ui "$id" content_size "$3"
  xcrun simctl ui "$id" appearance "$4"
  xcrun simctl spawn "$id" defaults write com.apple.Accessibility ReduceMotionEnabled -bool "$5"
  # xcodebuild hands this to the tests without the TEST_RUNNER_ part.
  TEST_RUNNER_TRIM_REDUCE_MOTION="$5" run "$id" "$2" TrimAIUITests/CoffeeTests TrimAIUITests/FirstRunTests/testTheWholeFirstRun TrimAIUITests/ScreenTests
  TEST_RUNNER_TRIM_REDUCE_MOTION="$5" run "$id" "$2-Looks" TrimAIUITests/LookTests
}
dark() { look "iPhone 17 Pro Max" Dark large dark NO; }
small() { look "iPhone SE (3rd generation)" Small large light YES; }
large() { look "iPhone 17" Large accessibility-large light NO; }

# Some Macs can't have the newest Xcode. The app has to build and run on the oldest one it supports, which has no
# iOS 26 toolkit, so Apple's newer recognisers are left out and every iPhone's own one does the listening.
old() {
  local version; version="$(xcodebuild -version 2>/dev/null | head -1 | sed 's/[^0-9.]//g')"
  say "Xcode $version"
  case "$version" in
    16.*) ;;
    *) echo "FAILED: this needs Xcode 16, not $version. Try: sudo xcode-select -s /Applications/Xcode_16.2.app"; failed=1; return ;;
  esac
  packages
  # GitHub's Macs only keep the simulators of the Xcode they come with, so this builds for a real iPhone, unsigned, instead of
  # running on one. It compiles the app, its tests and its screen tests, which is what an older Xcode could trip on.
  say "App build on Xcode $version"
  sample
  limit 1500 xcodebuild build -project TrimAI.xcodeproj -scheme TrimAI -sdk iphoneos \
    -destination "generic/platform=iOS" -derivedDataPath "$build/old" CODE_SIGNING_ALLOWED=NO >"$results/OldXcode.log" 2>&1
  local code=$?
  important <"$results/OldXcode.log"
  [ $code -eq 0 ] || tail -25 "$results/OldXcode.log"
  result $code "app build on Xcode $version"
}

# A test build for a real iPhone, for Macs that can't have the Xcode it's made with. It holds nothing private: no team, the
# stand-in bundle ID and a drawn sample.
phone() {
  say "Unsigned iPhone build"
  xcodebuild -version | head -1
  sample
  limit 1500 xcodebuild build -project TrimAI.xcodeproj -scheme TrimAI -configuration Debug -sdk iphoneos \
    -destination "generic/platform=iOS" -derivedDataPath "$build/phone" CODE_SIGNING_ALLOWED=NO ENABLE_DEBUG_DYLIB=NO >"$results/Phone.log" 2>&1
  local code=$?
  important <"$results/Phone.log"
  result $code "iPhone build"
  [ $code -eq 0 ] || return
  # Packed, because GitHub's own packing forgets which files are programs.
  tar -czf "$results/TrimAI-iphone.tar.gz" -C "$build/phone/Build/Products/Debug-iphoneos" TrimAI.app
  result $? "packed for installing"
}

release() {
  say "Release build"
  # With the clip here, this also proves that it's left out.
  sample
  limit 1500 xcodebuild build -project TrimAI.xcodeproj -scheme TrimAI -configuration Release -sdk iphonesimulator \
    -destination "generic/platform=iOS Simulator" -derivedDataPath "$build/release" >"$results/Release.log" 2>&1
  local code=$?
  important <"$results/Release.log"
  result $code "release build"
  [ $code -eq 0 ] || return
  local bundle="$build/release/Build/Products/Release-iphonesimulator/TrimAI.app"
  local found
  found="$(find "$bundle" \( -iname '*.mp4' -o -iname '*.mov' -o -iname 'manifest.json' -o -iname '*.md' -o -iname '*.pdf' -o -iname '*.storekit' -o -iname '*.p8' -o -iname '*.key' \) | sed "s|$bundle/||")"
  [ -z "$found" ]; result $? "no sample footage or private files in the app${found:+: $found}"
  # Not grep -q: it stops early, and that would count as "not found".
  ! strings "$bundle/TrimAI" | grep "Not built yet" >/dev/null; result $? "no unfinished buttons in the app"
  ! strings "$bundle/TrimAI" | grep "openrouter" >/dev/null; result $? "no test key or direct line to the AI service in the app"
  du -sh "$bundle" | awk '{print "App size: " $1}'
}

case "${1:-all}" in
  packages|app|screens|release|dark|small|large|old|phone|payments) "$1" ;;
  all) packages; app; screens; release ;;
  *) echo "Use packages, app, screens, release, dark, small, large, old, phone or payments."; exit 2 ;;
esac
exit $failed
