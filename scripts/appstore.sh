#!/bin/zsh
# Builds Hashtag for the Mac App Store: archives the sandboxed Release build, signs it for App
# Store distribution and makes the installer package App Store Connect takes.
#
#   scripts/appstore.sh            build and sign; leaves build/appstore/Hashtag.pkg to check
#   scripts/appstore.sh --upload   the same, then sends it to App Store Connect (TestFlight first)
#
# Needs, in the environment or in ~/.hashtag-release/apple.env (private: never commit it):
#   TEAM                                    the Apple developer team id
#   ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH an App Store Connect API key with the Admin role:
#                                           Xcode uses it to make the distribution certificate and
#                                           profiles it needs, and to upload
# The app record must already exist in App Store Connect with the bundle id com.danleach.hashtag.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { print -u2 "appstore.sh: $*"; exit 1; }

upload=no
[[ "${1:-}" == "--upload" ]] && upload=yes
[[ -f "$HOME/.hashtag-release/apple.env" ]] && source "$HOME/.hashtag-release/apple.env"
for name in TEAM ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH; do
  [[ -n "${(P)name:-}" ]] || die "$name isn't set (environment or ~/.hashtag-release/apple.env)"
done
[[ -f "$ASC_KEY_PATH" ]] || die "no API key file at ASC_KEY_PATH"
auth=(-allowProvisioningUpdates -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" -authenticationKeyPath "$ASC_KEY_PATH")

out=build/appstore
DD="${TMPDIR:-/tmp}/hashtag-appstore-dd"
archive="$DD/Hashtag.xcarchive"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# Building registers the app with this Mac; forget it and the build folder however the script ends.
cleanup() { "$LSREGISTER" -u "$DD/Build/Intermediates.noindex/ArchiveIntermediates/Hashtag/InstallationBuildProductsLocation/Applications/Hashtag.app" 2>/dev/null || true; rm -rf "${DD:?}"; }
trap cleanup EXIT
rm -rf "$out" && mkdir -p "$out"

# Every upload needs a build number higher than the last: the time, to the minute.
build_number=$(date -u +%Y%m%d%H%M)
version=$(awk -F'"' '/MARKETING_VERSION/ {print $2; exit}' project.yml)
print "==> Hashtag $version ($build_number)"

(cd web && npm ci --silent && npm run build >/dev/null) || die "the web build failed"
# What ships is what is committed: nothing changed, staged or new on the side.
[[ -z "$(git status --porcelain)" ]] || die "there are uncommitted changes (including freshly built web files): commit them first"
xcodegen generate -q

print "==> Archiving"
xcodebuild -project Hashtag.xcodeproj -scheme Hashtag -configuration Release -destination 'generic/platform=macOS' \
  -archivePath "$archive" -derivedDataPath "$DD" "${auth[@]}" \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
  CURRENT_PROJECT_VERSION="$build_number" archive -quiet || die "the archive failed"

app="$archive/Products/Applications/Hashtag.app"
for bundle in "$app" "$app"/Contents/PlugIns/*.appex; do
  entitlements=$(codesign -d --entitlements - "$bundle" 2>/dev/null || true)
  [[ "$entitlements" == *com.apple.security.app-sandbox* ]] || die "$(basename "$bundle") isn't sandboxed"
done
# Kept beside the package: its symbols read crash reports for this build.
ditto "$archive" "$out/Hashtag-$build_number.xcarchive"

print "==> Signing for the App Store"
destination=export
[[ $upload == yes ]] && destination=upload
cat > "$DD/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$destination</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
EOF
xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$DD/ExportOptions.plist" -exportPath "$out" "${auth[@]}" -quiet \
  || die "the export failed (xcodebuild's log above says why)"

if [[ $upload == yes ]]; then
  print "==> Sent to App Store Connect: build $build_number appears under TestFlight once Apple has processed it (usually 10 to 30 minutes)."
else
  pkg=$(ls "$out"/*.pkg 2>/dev/null | head -1)
  [[ -n "$pkg" ]] || die "no installer package was made"
  pkgutil --check-signature "$pkg" | sed -n '1,3p'
  print "==> $pkg ($(du -h "$pkg" | cut -f1)). To send it: scripts/appstore.sh --upload"
fi
