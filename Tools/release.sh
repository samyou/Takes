#!/bin/bash
# Makes a notarized copy of the app that other people can download and open.
#
# Once, before the first run:
#   1. Join the Apple Developer Program.
#   2. In Xcode > Settings > Accounts, sign in and create a "Developer ID Application" certificate.
#   3. Store your notarization login in the keychain (it asks for an app-specific password):
#        xcrun notarytool store-credentials takes --apple-id YOU@EXAMPLE.COM --team-id TEAMID
#
# Then: Tools/release.sh TEAMID
set -euo pipefail
team="${1:?Usage: Tools/release.sh TEAMID}"
cd "$(dirname "$0")/.."
out=build/release
app="$out/export/Takes.app"
rm -rf "$out"
mkdir -p "$out"

cat > "$out/options.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$team</string>
</dict></plist>
EOF

xcodebuild -quiet -project Takes.xcodeproj -scheme Takes -configuration Release \
  -derivedDataPath build/dd -destination "generic/platform=macOS" -archivePath "$out/app.xcarchive" \
  DEVELOPMENT_TEAM="$team" CODE_SIGN_IDENTITY="Apple Development" -allowProvisioningUpdates archive
xcodebuild -quiet -exportArchive -archivePath "$out/app.xcarchive" -exportPath "$out/export" \
  -exportOptionsPlist "$out/options.plist" -allowProvisioningUpdates

ditto -c -k --keepParent "$app" "$out/upload.zip"
xcrun notarytool submit "$out/upload.zip" --keychain-profile takes --wait
xcrun stapler staple "$app"
rm "$out/upload.zip"
ditto -c -k --keepParent "$app" "$out/Takes.zip"
spctl --assess --type execute --verbose "$app"
echo "Ready to share: $PWD/$out/Takes.zip"
