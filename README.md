# Takes

A simple Mac app for recording yourself on camera and watching it back.

- Press **Record** (or R) to start and **Stop** to finish. Each recording saves itself as a new file, named by date and time.
- Every video in your recordings folder is listed by day. Click one to play it.
- Choose any folder with **Change…**. Everything stays on your Mac.

Written in Swift with SwiftUI and AVFoundation. No other dependencies. Needs macOS 14 or later.

## Build

Open `Takes.xcodeproj` in Xcode and press Run, or:

```sh
xcodebuild -project Takes.xcodeproj -scheme Takes -configuration Release -derivedDataPath build/dd build
```

The app is then in `build/dd/Build/Products/Release`.

## Test

```sh
mkdir -p build
swiftc -swift-version 5 Takes/{Library,Camera}.swift Tests/main.swift -o build/takes-tests && build/takes-tests
```

## Share a notarized copy

This needs a paid Apple Developer account. The steps are at the top of `Tools/release.sh`, which has not been tested yet.
