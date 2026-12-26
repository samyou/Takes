# Takes

A simple Mac app for recording yourself on camera and watching it back.

![Takes while recording, with the timer, microphone level and list of recordings](docs/recording.png)

- Press **Record** (or R) to start and **Stop** to finish. Each recording saves itself as a new file, named by date and time.
- Files are small: 1080p video takes about 5 to 10 MB a minute.
- Every video in your recordings folder is listed by day. Click one to play it.
- Choose any folder with **Change…**. Everything stays on your Mac.

![Takes playing a recording picked from the list](docs/playback.png)

<sub>The people in these pictures are illustrated sample footage.</sub>

Written in Swift with SwiftUI and AVFoundation. No other dependencies. Needs macOS 14 or later.

## Install

1. Download [Takes.zip](https://github.com/samyou/Takes/releases/latest/download/Takes.zip) and open it.
2. Drag **Takes** to your Applications folder and open it.
3. Allow the camera and microphone when your Mac asks.

## Build

Open `Takes.xcodeproj` in Xcode and press Run, or:

```sh
xcodebuild -project Takes.xcodeproj -scheme Takes -configuration Release -derivedDataPath build/dd build
```

The app is then in `build/dd/Build/Products/Release`.

## Test

```sh
mkdir -p build
swiftc -swift-version 5 Takes/{Library,Camera,MovieWriter}.swift Tests/main.swift -o build/takes-tests && build/takes-tests
```

## Share a notarized copy

This needs a paid Apple Developer account. Sign in to it in Xcode, then run `Tools/release.sh TEAMID`. The result is `build/release/Takes.zip`.

## License

[MIT](LICENSE)
