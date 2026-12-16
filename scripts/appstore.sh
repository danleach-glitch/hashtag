#!/bin/zsh
# Builds Hashtag for the App Store: archives the Release build (sandboxed, on the Mac), signs it for
# App Store distribution and makes the package App Store Connect takes.
#
#   scripts/appstore.sh            build and sign the Mac app; leaves build/appstore/Hashtag.pkg to check
#   scripts/appstore.sh --ios      the iPhone app instead; leaves build/appstore-ios/Hashtag.ipa
#   add --upload                   the same, then sends it to App Store Connect (TestFlight first)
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

upload=no platform=macOS scheme=Hashtag out=build/appstore package=pkg
for option in "$@"; do
  case "$option" in
    --upload) upload=yes ;;
    --ios) platform=iOS scheme=HashtagMobile out=build/appstore-ios package=ipa ;;
    *) die "unknown option $option" ;;
  esac
done
[[ -f "$HOME/.hashtag-release/apple.env" ]] && source "$HOME/.hashtag-release/apple.env"
for name in TEAM ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_PATH; do
  [[ -n "${(P)name:-}" ]] || die "$name isn't set (environment or ~/.hashtag-release/apple.env)"
done
[[ -f "$ASC_KEY_PATH" ]] || die "no API key file at ASC_KEY_PATH"
auth=(-allowProvisioningUpdates -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID" -authenticationKeyPath "$ASC_KEY_PATH")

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
print "==> Hashtag $version ($build_number) for $platform"

(cd web && npm ci --silent && npm run build >/dev/null) || die "the web build failed"
# What ships is what is committed: nothing changed, staged or new on the side.
[[ -z "$(git status --porcelain)" ]] || die "there are uncommitted changes (including freshly built web files): commit them first"
xcodegen generate -q

print "==> Archiving"
xcodebuild -project Hashtag.xcodeproj -scheme "$scheme" -configuration Release -destination "generic/platform=$platform" \
  -archivePath "$archive" -derivedDataPath "$DD" "${auth[@]}" \
  DEVELOPMENT_TEAM="$TEAM" CODE_SIGN_STYLE=Automatic CODE_SIGN_IDENTITY="Apple Development" \
  CURRENT_PROJECT_VERSION="$build_number" archive -quiet || die "the archive failed"

# Every iPhone app is sandboxed; a Mac app only if it asks to be.
if [[ $platform == macOS ]]; then
  app="$archive/Products/Applications/Hashtag.app"
  for bundle in "$app" "$app"/Contents/PlugIns/*.appex; do
    entitlements=$(codesign -d --entitlements - "$bundle" 2>/dev/null || true)
    [[ "$entitlements" == *com.apple.security.app-sandbox* ]] || die "$(basename "$bundle") isn't sandboxed"
  done
fi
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
  pkg=$(ls "$out"/*."$package" 2>/dev/null | head -1)
  [[ -n "$pkg" ]] || die "no package was made"
  if [[ $package == pkg ]]; then pkgutil --check-signature "$pkg" | sed -n '1,3p'; fi
  print "==> $pkg ($(du -h "$pkg" | cut -f1)). To send it, run this again with --upload"
fi
