#!/bin/bash
# Builds and tests TrimAI on a Mac. GitHub's build machines run this same file.
#
#   scripts/check.sh            everything
#   scripts/check.sh packages   the edit engine and the video code
#   scripts/check.sh app        the app, on an iPhone simulator, with screenshots
#   scripts/check.sh release    that nothing private or unfinished is in the version people would get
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
important() { grep -E "^SPEECH:|error:|Fatal error|failed|recorded an issue|Test run with|Executed [0-9]+ test|\*\* " | grep -vE "^[[:space:]]*(builtin|cd |export )" | sort -u | head -80; }

# A stuck test stops the check instead of holding it up for an hour.
limit() { perl -e 'alarm shift; exec @ARGV' "$@"; }

packages() {
  for name in TrimCore TrimMedia; do
    say "$name"
    limit 900 swift test --package-path "Packages/$name" --scratch-path "$build/$name" >"$results/$name.log" 2>&1
    local code=$?
    important <"$results/$name.log"
    [ $code -eq 0 ] || tail -25 "$results/$name.log"
    result $code "$name tests"
  done
}

simulator() {
  local wanted="${TRIM_SIMULATOR:-iPhone 17}"
  xcrun simctl list devices available | grep -E "^ +$wanted \(" | tail -1 | grep -oE "[0-9A-F-]{36}" ||
    xcrun simctl list devices available | grep -E "^ +iPhone" | tail -1 | grep -oE "[0-9A-F-]{36}"
}

app() {
  local id; id="$(simulator)"
  say "App on simulator $id"
  rm -rf "$results/App.xcresult" "$results/Screenshots"
  xcodebuild test -project TrimAI.xcodeproj -scheme TrimAI -destination "id=$id" \
    -derivedDataPath "$build/app" -resultBundlePath "$results/App.xcresult" >"$results/App.log" 2>&1
  local code=$?
  important <"$results/App.log"
  xcrun xcresulttool export attachments --path "$results/App.xcresult" --output-path "$results/Screenshots" >/dev/null 2>&1
  result $code "app build and tests"
}

release() {
  say "Release build"
  xcodebuild build -project TrimAI.xcodeproj -scheme TrimAI -configuration Release -sdk iphonesimulator \
    -destination "generic/platform=iOS Simulator" -derivedDataPath "$build/release" >"$results/Release.log" 2>&1
  local code=$?
  important <"$results/Release.log"
  result $code "release build"
  [ $code -eq 0 ] || return
  local bundle="$build/release/Build/Products/Release-iphonesimulator/TrimAI.app"
  local found
  found="$(find "$bundle" \( -iname '*.mp4' -o -iname '*.mov' -o -iname 'manifest.json' -o -iname '*.md' -o -iname '*.pdf' -o -iname '*.storekit' -o -iname '*.p8' \) | sed "s|$bundle/||")"
  [ -z "$found" ]; result $? "no sample footage or private files in the app${found:+: $found}"
  ! strings "$bundle/TrimAI" | grep -q "Not built yet"; result $? "no unfinished buttons in the app"
  du -sh "$bundle" | awk '{print "App size: " $1}'
}

case "${1:-all}" in
  packages|app|release) "$1" ;;
  all) packages; app; release ;;
  *) echo "Use packages, app or release."; exit 2 ;;
esac
exit $failed
