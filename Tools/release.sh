#!/bin/bash
# Makes a notarized copy of the app that other people can download and open.
#
# Needs a paid Apple Developer account signed in under Xcode > Settings > Accounts.
# Usage: Tools/release.sh TEAMID
set -euo pipefail
team="${1:?Usage: Tools/release.sh TEAMID}"
cd "$(dirname "$0")/.."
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
  DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Development" -allowProvisioningUpdates archive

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
ditto -c -k --keepParent "$app" "$out/Takes.zip"
echo "Ready to share: $PWD/$out/Takes.zip"
