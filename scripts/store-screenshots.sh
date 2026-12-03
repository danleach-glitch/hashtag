#!/bin/zsh
# Makes the Mac App Store screenshots (2880×1800) in build/store-screenshots: snapshots of the real
# app (a Debug build, HASHTAG_SNAPSHOT at 2x) showing the Orbit sample folder, framed with captions
# by store-screenshots/compose.swift. The listing's text is in docs/appstore/metadata.md.
#
# Uses the app's own defaults (com.danleach.hashtag): they're saved first and put back afterwards.
set -euo pipefail
cd "$(dirname "$0")/.."
here=scripts/store-screenshots
work=$(mktemp -d "${TMPDIR:-/tmp}/hashtag-shots.XXXXXX")
D=com.danleach.hashtag
defaults export $D "$work/defaults.plist" 2>/dev/null || true
cleanup() {
  defaults delete $D 2>/dev/null || true
  [[ -f "$work/defaults.plist" ]] && defaults import $D "$work/defaults.plist"
  rm -rf "$work"
}
trap cleanup EXIT

print "==> Building (Debug)"
xcodebuild -project Hashtag.xcodeproj -scheme Hashtag -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath "$work/dd" build -quiet
app="$work/dd/Build/Products/Debug/Hashtag.app/Contents/MacOS/Hashtag"
folder="$work/Orbit"; cp -R "$here/Orbit" "$folder"
mkdir -p "$work/shots"

# snap <name> <light|dark> <file in folder> [VAR=value …]: one window, restored as if reopened.
snap() {
  local name=$1 theme=$2 file=$3; shift 3
  defaults delete $D 2>/dev/null || true
  defaults write $D introducedGuide -bool true
  defaults write $D lastVersion "$(awk -F'"' '/MARKETING_VERSION/ {print $2; exit}' project.yml)"
  defaults write $D theme $theme
  defaults write $D openWorkspaces -array "$folder"
  defaults write $D openWorkspaceFiles -dict "$folder" "$folder/$file"
  env HASHTAG_SNAPSHOT="$work/shots/$name.png" HASHTAG_SNAPSHOT_QUIT=1 HASHTAG_SNAPSHOT_SCALE=2 "$@" "$app" >/dev/null 2>&1
  [[ -f "$work/shots/$name.png" ]] || { print -u2 "no snapshot for $name"; exit 1; }
  print "    $name"
}

print "==> Snapshots"
# The first launch after a build sometimes catches the toolbar before its glass is drawn.
snap warmup light README.md
snap s1 light README.md HASHTAG_TAB=files
snap s2 light design/architecture.md HASHTAG_TAB=contents
snap s3 light README.md HASHTAG_TAB=files HASHTAG_PALETTE=sync
snap s4 light reference/sync-api.md HASHTAG_TAB=files HASHTAG_MODE=split
snap s5 dark research/conflicts.md HASHTAG_FOCUS=1 HASHTAG_JS='window.scrollBy(0,420); return 1'
snap s6 light notes/weekly-sync.md HASHTAG_TAB=tags HASHTAG_GRAPH="$work/shots/s6graph.png"
snap s7 light notes/weekly-sync.md HASHTAG_TAB=links

print "==> Framing"
out=build/store-screenshots
rm -rf "$out" && mkdir -p "$out"
swiftc -O "$here/compose.swift" -o "$work/compose"
"$work/compose" "$work/shots" "$out"
print "==> $out"
