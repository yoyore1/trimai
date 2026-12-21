#!/bin/bash
# Puts a build made with the newest Xcode on your iPhone, from a Mac that can't have it.
# GitHub builds the app after every push, unsigned. This fetches the build of the commit you're on, signs it with this Mac's
# own certificate and installs it over the one on the phone. Projects stay. Nothing private goes to GitHub.
# When LineTest/.env has an OpenRouter key, it's put into this copy of the app, so your own iPhone can try picking lines online.
# Never give this copy to anyone else: the key can be read out of it.
#
# Needed once: press Run in Xcode with the iPhone plugged in, so that Xcode makes the signing files.
#
#   scripts/install-newer.sh                  fetch, sign and install
#   scripts/install-newer.sh --app <folder>   use this TrimAI.app instead of GitHub's
#   scripts/install-newer.sh --sign-only      stop before installing
set -euo pipefail
cd "$(dirname "$0")/.."

stop() { echo "STOPPED: $1"; exit 1; }
given="" install=1
while [ $# -gt 0 ]; do
  case "$1" in
    --app) given="${2:-}"; [ -d "$given" ] || stop "there is no app at '$given'."; shift 2 ;;
    --sign-only) install=0; shift ;;
    *) stop "use --app <folder> or --sign-only." ;;
  esac
done

value() { sed -n "s/^$1 *= *//p" Config/Signing.local.xcconfig 2>/dev/null | tail -1 | tr -d '\r' | sed 's/[[:space:]]*$//'; }
bundle="$(value TRIM_BUNDLE_ID)" team="$(value DEVELOPMENT_TEAM)"
[ -n "$bundle" ] && [ -n "$team" ] || stop "run scripts/setup-iphone.sh first."

work="$(mktemp -d "${TMPDIR:-/tmp}/trimai-newer.XXXXXX")"
trap 'rm -rf "$work"' EXIT

xcrun devicectl list devices --json-output "$work/devices.json" >/dev/null 2>&1 || true
phone="$(python3 - "$work/devices.json" <<'PYTHON'
import json, sys
try: devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception: devices = []
for device in devices:
    hardware, connection = device.get("hardwareProperties", {}), device.get("connectionProperties", {})
    if hardware.get("deviceType") == "iPhone" and hardware.get("reality") == "physical" and connection.get("tunnelState") != "unavailable":
        print(device["identifier"], hardware.get("udid", "")); break
PYTHON
)"
[ -n "$phone" ] || stop "no iPhone found. Plug it in and unlock it."

if [ -n "$given" ]; then
  ditto "$given" "$work/TrimAI.app"
else
  commit="$(git rev-parse HEAD)"
  # Two of GitHub's Macs may build the same commit. The first one ready is used.
  found="$(gh api "repos/{owner}/{repo}/actions/artifacts?per_page=50" \
    --jq "[.artifacts[] | select(.expired == false and (.name | startswith(\"iphone-app\")) and .workflow_run.head_sha == \"$commit\")] | sort_by(.created_at) | .[0] | select(.) | \"\\(.workflow_run.id) \\(.name)\"")"
  [ -n "$found" ] || stop "GitHub has no iPhone build of this commit yet. Push it, give it a few minutes and try again."
  gh run download "${found%% *}" --name "${found#* }" --dir "$work/download"
  tar -xzf "$work/download/TrimAI-iphone.tar.gz" -C "$work"
fi
app="$work/TrimAI.app"
[ -f "$app/Info.plist" ] || stop "that isn't an app."
[ "$(plutil -extract DTPlatformName raw "$app/Info.plist")" = iphoneos ] || stop "that build isn't for a real iPhone."
echo "Built with $(plutil -extract DTSDKName raw "$app/Info.plist")"

# The signing file Xcode made for this bundle ID and this phone, and the certificate on this Mac that goes with it.
security find-identity -v -p codesigning >"$work/identities"
identity="$(python3 - "$work" "$team.$bundle" "${phone#* }" <<'PYTHON'
import datetime, glob, hashlib, os, plistlib, re, shutil, subprocess, sys
work, wanted, udid = sys.argv[1:4]
owned = set(re.findall(r"\b[0-9A-F]{40}\b", open(os.path.join(work, "identities")).read()))
home, choices = os.path.expanduser("~/Library"), []
for folder in ("Developer/Xcode/UserData/Provisioning Profiles", "MobileDevice/Provisioning Profiles"):
    for path in glob.glob(os.path.join(home, folder, "*.mobileprovision")):
        decoded = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True)
        if decoded.returncode: continue
        profile = plistlib.loads(decoded.stdout)
        rights, name = profile["Entitlements"], profile["Entitlements"].get("application-identifier", "")
        fits = name == wanted or (name.endswith("*") and wanted.startswith(name[:-1]))
        if not fits or not rights.get("get-task-allow") or udid not in profile.get("ProvisionedDevices", []): continue
        if profile["ExpirationDate"] < datetime.datetime.utcnow(): continue
        for certificate in profile["DeveloperCertificates"]:
            mark = hashlib.sha1(certificate).hexdigest().upper()
            if mark in owned: choices.append((name == wanted, profile["ExpirationDate"], path, mark, rights))
if choices:
    _, _, path, mark, rights = max(choices, key=lambda choice: choice[:2])
    shutil.copy(path, os.path.join(work, "profile"))
    kept = {"application-identifier": wanted, "get-task-allow": True,
            "com.apple.developer.team-identifier": rights["com.apple.developer.team-identifier"]}
    if "com.apple.developer.applesignin" in rights: kept["com.apple.developer.applesignin"] = ["Default"]
    plistlib.dump(kept, open(os.path.join(work, "rights.plist"), "wb"))
    print(mark)
PYTHON
)"
[ -n "$identity" ] || stop "no signing file for this phone. Press Run in Xcode once with the iPhone plugged in, then try again."

rm -f "$app/OnlinePicker.key"
# The server holds the AI key, and only answers someone with a plan. A copy signed with the general file can't buy one, so until the
# server has its key and the exact signing file is here, this copy for the owner's own iPhone carries the key.
server="$(value TRIM_ACCOUNT_URL | sed 's/\$()//g')"
if grep -q applesignin "$work/rights.plist" && [ -n "$server" ] && curl -s -m 20 "$server/functions/v1/pip" | grep -q '"ready":true'; then
  echo "The server has the AI key, so this copy has none"
elif key="$(sed -n 's/^OPENROUTER_API_KEY=//p' LineTest/.env 2>/dev/null | tail -1 | tr -d '[:space:]')" && [ -n "$key" ]; then
  printf '%s' "$key" >"$app/OnlinePicker.key"
  echo "Added your OpenRouter key to this copy"
fi

plutil -replace CFBundleIdentifier -string "$bundle" "$app/Info.plist"
# GitHub's build has no sign-in settings and only stand-in plans. This Mac adds its own.
for pair in TrimAccountURL:TRIM_ACCOUNT_URL TrimAccountKey:TRIM_ACCOUNT_KEY TrimGoogleClientID:TRIM_GOOGLE_CLIENT_ID \
  TrimPlanWeekID:TRIM_PLAN_WEEK_ID TrimPlanProductID:TRIM_PLAN_PRODUCT_ID TrimPlanYearID:TRIM_PLAN_YEAR_ID \
  TrimTrialMinutes:TRIM_TRIAL_MINUTES TrimWeeklyMinutes:TRIM_WEEKLY_MINUTES TrimMonthlyMinutes:TRIM_MONTHLY_MINUTES \
  TrimPrivacyURL:TRIM_PRIVACY_URL; do
  setting="$(value "${pair#*:}" | sed 's/\$()//g')"
  [ -z "$setting" ] || plutil -replace "${pair%%:*}" -string "$setting" "$app/Info.plist"
done
# Apple's login button only shows in a copy whose signing file allows it.
apple=NO; grep -q applesignin "$work/rights.plist" && apple=YES
plutil -replace TrimAppleSignIn -string "$apple" "$app/Info.plist"
echo "Sign in with Apple: $apple"
cp "$work/profile" "$app/embedded.mobileprovision"
# The parts inside are signed before the app around them.
find "$app" \( -name '*.dylib' -o -name '*.framework' \) -print0 | while IFS= read -r -d '' part; do
  codesign --force --sign "$identity" --timestamp=none "$part" 2>/dev/null || exit 1
done
codesign --force --sign "$identity" --timestamp=none --entitlements "$work/rights.plist" --generate-entitlement-der "$app" 2>/dev/null \
  || stop "this Mac couldn't sign the app. If it asked to use the keychain, allow it and try again."
codesign --verify --deep --strict "$app" || stop "the signature doesn't hold."
echo "Signed"

[ $install -eq 1 ] || exit 0
xcrun devicectl device install app --device "${phone%% *}" "$app" >"$work/install.log" 2>&1 || { tail -15 "$work/install.log"; stop "the iPhone refused it."; }
echo "Installed on the iPhone"
