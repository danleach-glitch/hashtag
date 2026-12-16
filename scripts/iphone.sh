#!/bin/zsh
# Builds the iPhone app and installs it on a paired iPhone (Developer Mode on, on the same network).
#
#   scripts/iphone.sh            build for reading: no debugging hooks
#   scripts/iphone.sh --debug    with the HASHTAG_OPEN / HASHTAG_JS hooks (see CLAUDE.md)
#
# Needs the same private details as appstore.sh, in the environment or ~/.hashtag-release/apple.env.
# IPHONE picks a phone by name or id when more than one is paired.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { print -u2 "iphone.sh: $*"; exit 1; }

config=Release
[[ "${1:-}" == "--debug" ]] && config=Debug
[[ -f "$HOME/.hashtag-release/apple.env" ]] && source "$HOME/.hashtag-release/apple.env"
for name in TEAM ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH; do
  [[ -n "${(P)name:-}" ]] || die "$name isn't set (environment or ~/.hashtag-release/apple.env)"
done

DD="${TMPDIR:-/tmp}/hashtag-iphone-dd"
list="$DD.json"
trap 'rm -rf "${DD:?}" "$list"' EXIT
xcrun devicectl list devices --json-output "$list" >/dev/null
phone=$(WANTED="${IPHONE:-}" /usr/bin/python3 -I -c '
import json, os, sys
want = os.environ["WANTED"]
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hw, name = d["hardwareProperties"], d["deviceProperties"].get("name", "")
    if hw.get("deviceType") == "iPhone" and hw.get("reality") == "physical" and want in ("", name, hw.get("udid"), d["identifier"]):
        print(hw["udid"]); break' "$list")
[[ -n "$phone" ]] || die "no paired iPhone found"

xcodegen generate -q
print "==> Building ($config)"
xcodebuild -project Hashtag.xcodeproj -scheme HashtagMobile -configuration "$config" -destination "id=$phone" \
  -derivedDataPath "$DD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" -authenticationKeyPath "$ASC_KEY_PATH" \
  DEVELOPMENT_TEAM="$TEAM" build -quiet || die "the build failed"
print "==> Installing"
xcrun devicectl device install app --device "$phone" "$DD/Build/Products/$config-iphoneos/Hashtag.app" >/dev/null
print "==> Hashtag is on the iPhone"
