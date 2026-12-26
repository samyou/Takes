// Checks for file naming and folder reading. Needs no camera. Run from the project folder:
//   swiftc -swift-version 5 Takes/{Library,Camera,MovieWriter}.swift Tests/main.swift -o build/takes-tests && build/takes-tests
import AVFoundation

var failures = 0
func check(_ name: String, _ ok: Bool) {
    print(ok ? "PASS" : "FAIL", name)
    if !ok { failures += 1 }
}

let folder = FileManager.default.temporaryDirectory.appendingPathComponent("takes-tests-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: folder) }

let now = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 14, minute: 3, second: 22))!
let first = RecordingFiles.newURL(in: folder, at: now)
check("name is the date and time", first.lastPathComponent == "2026-12-26 at 14.03.22.mov")
try Data("a".utf8).write(to: first)
let second = RecordingFiles.newURL(in: folder, at: now)
check("same second gets a new name", second.lastPathComponent == "2026-12-26 at 14.03.22 (2).mov")
try Data("b".utf8).write(to: second)

for name in ["2026-12-26 at 14.03.22", "2026-12-26 at 14.03.22 (2)", "2026-12-26 14-03-22"] {
    check("reads “\(name)”", RecordingFiles.date(fromName: name) == now)
}
check("ignores other names", RecordingFiles.date(fromName: "Interview") == nil && RecordingFiles.date(fromName: "2026-12-26 at 14.03.22 talk") == nil)

for name in ["2026-12-25 09-00-00.mp4", "Interview.MOV", "notes.txt", ".hidden.mov"] {
    try Data("c".utf8).write(to: folder.appendingPathComponent(name))
}
try FileManager.default.createDirectory(at: folder.appendingPathComponent("folder.mov"), withIntermediateDirectories: true)
let old = Calendar.current.date(byAdding: .year, value: -2, to: now)!
try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: folder.appendingPathComponent("Interview.MOV").path)
let names = try RecordingFiles.scan(folder).map(\.url.lastPathComponent)
check("lists only videos, newest first", names == [second, first].map(\.lastPathComponent) + ["2026-12-25 09-00-00.mp4", "Interview.MOV"])
check("hides the file being recorded", try !RecordingFiles.scan(folder, excluding: first).contains { $0.url.lastPathComponent == first.lastPathComponent })
check("missing folder is an error", (try? RecordingFiles.scan(folder.appendingPathComponent("gone"))) == nil)

let day: (Int) -> Date = { Calendar.current.date(byAdding: .day, value: $0, to: now)! }
check("day titles", RecordingFiles.dayTitle(now, now: now) == "Today" && RecordingFiles.dayTitle(day(-1), now: now) == "Yesterday")
check("older years show the year", RecordingFiles.dayTitle(old, now: now).contains("2024") && !RecordingFiles.dayTitle(day(-5), now: now).contains("2026"))
check("clock", RecordingFiles.clock(5.9) == "0:05" && RecordingFiles.clock(754) == "12:34" && RecordingFiles.clock(3661) == "1:01:01")

func tone(_ amplitude: Float, at time: CMTime = .zero, channels: UInt32 = 1) throws -> CMSampleBuffer {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, interleaved: true, channelLayout: AVAudioChannelLayout(layoutTag: kAudioChannelLayoutTag_DiscreteInOrder | channels)!)
    let samples = (0..<1024 * Int(channels)).map { amplitude * sin(Float($0 / Int(channels)) * 0.1) }
    let block = try CMBlockBuffer(length: 4096 * Int(channels))
    try samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
    return try CMSampleBuffer(dataBuffer: block, formatDescription: format.formatDescription, numSamples: 1024,
                              sampleTimings: [CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: time, decodeTimeStamp: .invalid)], sampleSizes: [4 * Int(channels)])
}
let silent = Camera.loudness(of: try tone(0)), quiet = Camera.loudness(of: try tone(0.01)), speech = Camera.loudness(of: try tone(0.1)), loud = Camera.loudness(of: try tone(0.9))
check("voice meter: silence \(silent), quiet \(quiet), speech \(speech), loud \(loud)", silent == 0 && quiet > 0.1 && quiet < speech && speech < loud && loud == 1)

/// A soft gradient with a moving square and a little noise, like a camera.
func frame(_ n: Int, start: CMTime) throws -> CMSampleBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil, 1920, 1080, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
    let image = made!
    CVPixelBufferLockBaseAddress(image, [])
    let luma = CVPixelBufferGetBaseAddressOfPlane(image, 0)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
    var seed = UInt32(n + 1)
    for y in 0..<1080 {
        for x in 0..<1920 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let square = (400..<700).contains(y) && (n * 4..<n * 4 + 300).contains(x)
            luma[y * row + x] = UInt8((square ? 180 : 60 + x / 30) + Int(seed >> 30))
        }
    }
    memset(CVPixelBufferGetBaseAddressOfPlane(image, 1)!, 128, CVPixelBufferGetBytesPerRowOfPlane(image, 1) * 540)
    CVPixelBufferUnlockBaseAddress(image, [])
    return try CMSampleBuffer(imageBuffer: image, formatDescription: CMVideoFormatDescription(imageBuffer: image),
                              sampleTiming: CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: start + CMTime(value: CMTimeValue(n), timescale: 30), decodeTimeStamp: .invalid))
}

/// Feeds the writer in real time, as the camera does.
func record(_ name: String, seconds: Int, channels: UInt32) async throws -> (saved: Bool, error: Error?, url: URL) {
    let url = folder.appendingPathComponent(name), writer = try MovieWriter(url: url)
    let start = CMTime(value: 1000, timescale: 1), began = Date()
    var sounds = 0
    for n in 0..<seconds * 30 {
        while channels > 0, Double(sounds) * 1024 / 48000 < Double(n + 1) / 30 {
            try writer.add(sound: tone(0.1, at: start + CMTime(value: CMTimeValue(sounds * 1024), timescale: 48000), channels: channels))
            sounds += 1
        }
        try writer.add(frame: frame(n, start: start))
        let wait = Double(n) / 30 + began.timeIntervalSinceNow
        if wait > 0 { try await Task.sleep(for: .seconds(wait)) }
    }
    let result = await withCheckedContinuation { done in writer.finish { done.resume(returning: ($0, $1)) } }
    return (result.0, result.1, url)
}

// 0 is a microphone that sends nothing, 4 is an audio interface. They run side by side.
try await withThrowingTaskGroup(of: (UInt32, Bool, Error?, URL).self) { group in
    for channels: UInt32 in [0, 1, 2, 4] {
        group.addTask { let r = try await record("written \(channels).mov", seconds: 6, channels: channels); return (channels, r.saved, r.error, r.url) }
    }
    for try await (channels, saved, error, url) in group {
        let asset = AVURLAsset(url: url), size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize!
        let length = try await asset.load(.duration).seconds
        var media: Int64 = 0
        for track in try await asset.load(.tracks) { media += try await track.load(.totalSampleDataLength) }
        let extra = size - Int(media)
        check("\(channels) channels: saved, \(String(format: "%.2f", length)) s, \(size / 1024) KB, \(extra / 1024) KB not picture or sound",
              saved && error == nil && length > (channels == 0 ? 4.5 : 5.9) && length < 6.1 && extra < 60_000 && size < 6 * 500_000)
    }
}
let empty = try MovieWriter(url: folder.appendingPathComponent("empty.mov"))
let nothing = await withCheckedContinuation { done in empty.finish { saved, _ in done.resume(returning: saved) } }
check("no frames means nothing saved", !nothing && !FileManager.default.fileExists(atPath: empty.url.path))

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
