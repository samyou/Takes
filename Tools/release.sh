#!/bin/bash
# Makes a notarized copy of the app that other people can download and open,
# and the appcast that tells older copies about it.
#
# Needs a paid Apple Developer account signed in under Xcode > Settings > Accounts,
# and the key for signing updates in your keychain (account "xyz.samyou.Takes").
# Usage: Tools/release.sh TEAMID NOTES.md
set -euo pipefail
usage="Usage: Tools/release.sh TEAMID NOTES.md"
team="${1:?$usage}"
notes="$(realpath "${2:?$usage}")"
cd "$(dirname "$0")/.."
sparkle=build/dd/SourcePackages/artifacts/sparkle/Sparkle/bin
out=build/release
app="$out/export/Takes.app"
rm -rf "$out"
mkdir -p "$out"

cat > "$out/upload.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>destination</key><string>upload</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$team</string>
</dict></plist>
EOF

xcodebuild -quiet -project Takes.xcodeproj -scheme Takes -configuration Release \
  -derivedDataPath build/dd -destination "generic/platform=macOS" -archivePath "$out/app.xcarchive" \
  DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Development" ENABLE_HARDENED_RUNTIME=YES -allowProvisioningUpdates archive

# Sign for distribution and send to Apple, then wait for the approved copy.
xcodebuild -exportArchive -archivePath "$out/app.xcarchive" \
  -exportOptionsPlist "$out/upload.plist" -allowProvisioningUpdates
echo "Waiting for Apple..."
for try in $(seq 60); do
  xcodebuild -exportNotarizedApp -archivePath "$out/app.xcarchive" -exportPath "$out/export" > "$out/export.log" 2>&1 && break
  sleep 30
done
[ -d "$app" ] || { cat "$out/export.log"; exit 1; }

xcrun stapler validate "$app"
spctl --assess --type execute --verbose "$app"
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Contents/Info.plist"; }
version="$(info CFBundleShortVersionString)"
[ "$(info SUPublicEDKey)" = "$("$sparkle/generate_keys" --account xyz.samyou.Takes -p)" ] ||
  { echo "The update key in your keychain isn't the one in Config/Info.plist."; exit 1; }

mkdir "$out/updates"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/updates/Takes.zip"
cp "$notes" "$out/updates/Takes.md"
"$sparkle/generate_appcast" --account xyz.samyou.Takes --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "https://github.com/samyou/Takes/releases/download/v$version/" \
  --link "https://github.com/samyou/Takes" "$out/updates"
grep -q 'sparkle:edSignature' "$out/updates/appcast.xml" || { echo "The update wasn't signed."; exit 1; }

echo "Ready. To publish it (both files are needed, or updates stop working):"
echo "gh release create v$version $out/updates/Takes.zip $out/updates/appcast.xml --title 'Takes $version' --notes-file '$notes'"
