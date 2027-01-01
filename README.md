# Takes

A simple Mac app for recording yourself on camera and watching it back.

![Takes while recording, with the timer, picture adjustment button, microphone level and list of recordings](docs/recording.png)

- Press **Record** (or R) to start and **Stop** to finish. Each recording saves itself as a new file, named by date and time.
- Files are small: 1080p video takes about 5 to 15 MB a minute.
- Adjust brightness, contrast, saturation, warmth and sharpness with the sliders button. You see the change live, and it is saved in the video.
- Every video in your recordings folder is listed by day. Click one to play it, then **Back to Camera** (or R) to see yourself again before the next recording. The camera stays on for two minutes while you watch, so it is there at once when you go back. The list can be on the right, or along the bottom to save space on a small screen.
- Choose any folder with **Change…**. Your recordings stay on your Mac.
- Takes looks for a new version on GitHub once a day, and shows an **Update** button when there is one. You can turn this off in the Takes menu.

Written in Swift with SwiftUI and AVFoundation. [Sparkle](https://sparkle-project.org) installs updates. Needs macOS 14 or later.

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
swiftc -O -swift-version 5 Takes/{Library,Camera,Look,MovieWriter}.swift Tests/main.swift -o build/takes-tests && build/takes-tests
```

## Share a notarized copy

This needs a paid Apple Developer account, signed in to in Xcode, and the key that signs updates in your keychain. Raise both version numbers in the project, write the release notes in a file, then run `Tools/release.sh TEAMID NOTES.md`. It makes `Takes.zip` and `appcast.xml` in `build/release/updates` and prints the command that publishes them. Every release needs both files: the app reads `appcast.xml` to find updates.

## License

[MIT](LICENSE)
