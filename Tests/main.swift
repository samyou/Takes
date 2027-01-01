// Checks for file naming and folder reading. Needs no camera. Run from the project folder:
//   swiftc -O -swift-version 5 Takes/{Library,Camera,Look,MovieWriter}.swift Tests/main.swift -o build/takes-tests && build/takes-tests
import AVFoundation

setvbuf(stdout, nil, _IOLBF, 0)       // shows how far it got, even through a pipe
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

/// Feeds the writer in real time, as the camera does. `run` frames with a wrong time come before each of `strays`.
func record(_ name: String, seconds: Int, channels: UInt32, look: Look = Look(), strays: Set<Int> = [], run: Int = 1) async throws -> (saved: Bool, error: Error?, url: URL) {
    let url = folder.appendingPathComponent(name), writer = try MovieWriter(url: url)
    let start = CMClock.hostTimeClock.time, began = Date()
    var sounds = 0
    let adjuster = Adjuster()
    for n in 0..<seconds * 30 {
        while channels > 0, Double(sounds) * 1024 / 48000 < Double(n + 1) / 30 {
            try writer.add(sound: tone(0.1, at: start + CMTime(value: CMTimeValue(sounds * 1024), timescale: 48000), channels: channels))
            sounds += 1
        }
        if strays.contains(n) { for k in 0..<run { try writer.add(frame: frame(k, start: .zero)) } }
        let plain = try frame(n, start: start)
        try writer.add(frame: look.isNeutral ? plain : adjuster.apply(look, to: plain)!)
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

/// Average brightness and color of a frame, and the darkest and lightest points.
func measure(_ buffer: CMSampleBuffer) -> (y: Double, cb: Double, cr: Double, low: Int, high: Int) {
    let image = buffer.imageBuffer!
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    let plane = { (n: Int) in (CVPixelBufferGetBaseAddressOfPlane(image, n)!.assumingMemoryBound(to: UInt8.self), CVPixelBufferGetBytesPerRowOfPlane(image, n)) }
    let (luma, row) = plane(0), (chroma, chromaRow) = plane(1)
    var y = 0, cb = 0, cr = 0, low = 255, high = 0
    for j in stride(from: 0, to: 1080, by: 4) {
        for i in stride(from: 0, to: 1920, by: 4) {
            let l = Int(luma[j * row + i]), c = j / 2 * chromaRow + i
            (y, cb, cr, low, high) = (y + l, cb + Int(chroma[c]), cr + Int(chroma[c + 1]), min(low, l), max(high, l))
        }
    }
    let count = 270.0 * 480
    return (Double(y) / count, Double(cb) / count, Double(cr) / count, low, high)
}
let plain = try frame(0, start: CMTime(value: 7, timescale: 1)), before: (y: Double, cb: Double, cr: Double, low: Int, high: Int)
do {        // tag it like a camera's, and give it some color
    let image = plain.imageBuffer!
    CVBufferSetAttachment(image, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    CVPixelBufferLockBaseAddress(image, [])
    memset(CVPixelBufferGetBaseAddressOfPlane(image, 1)!, 140, CVPixelBufferGetBytesPerRowOfPlane(image, 1) * 540)
    CVPixelBufferUnlockBaseAddress(image, [])
    before = measure(plain)
}
let adjuster = Adjuster()
func adjusted(_ change: (inout Look) -> Void) -> (y: Double, cb: Double, cr: Double, low: Int, high: Int) {
    var look = Look()
    change(&look)
    return measure(adjuster.apply(look, to: plain)!)
}
let same = adjusted { $0.contrast = 0.0001 }
check("adjusting almost nothing changes almost nothing", abs(same.y - before.y) < 1 && abs(same.cb - before.cb) < 1 && abs(same.cr - before.cr) < 1)
check("brightness", adjusted { $0.brightness = 0.5 }.y > before.y + 15 && adjusted { $0.brightness = -0.5 }.y < before.y - 15)
let strong = adjusted { $0.contrast = 0.5 }, flat = adjusted { $0.contrast = -0.5 }
check("contrast", strong.high - strong.low > before.high - before.low + 10 && flat.high - flat.low < before.high - before.low - 10)
let gray = adjusted { $0.saturation = -1 }
check("saturation", abs(gray.cb - 128) < 1 && abs(gray.cr - 128) < 1 && adjusted { $0.saturation = 0.5 }.cr > before.cr + 3)
let warm = adjusted { $0.warmth = 1 }, cool = adjusted { $0.warmth = -1 }
check("warmth", warm.cr > before.cr + 3 && warm.cb < before.cb - 3 && cool.cr < before.cr - 3 && cool.cb > before.cb + 3)
let sharp = adjusted { $0.sharpness = 1 }
check("sharpness keeps the brightness", abs(sharp.y - before.y) < 2 && sharp.high - sharp.low > before.high - before.low)
let everything = Look(brightness: 0.4, contrast: 0.3, saturation: 0.3, warmth: 0.3, sharpness: 0.5)
let timed = adjuster.apply(everything, to: plain)!
check("an adjusted frame keeps its time and size", timed.presentationTimeStamp == plain.presentationTimeStamp && timed.duration == plain.duration
      && timed.formatDescription!.dimensions.width == 1920 && timed.formatDescription!.dimensions.height == 1080)
let began = Date()
for _ in 0..<100 { _ = adjuster.apply(everything, to: plain) }
let each = -began.timeIntervalSinceNow * 10
check("adjusting takes \(String(format: "%.1f", each)) ms a frame", each < 16)

/// The picture one second into a movie.
func still(_ url: URL) async throws -> CMSampleBuffer {
    let asset = AVURLAsset(url: url), reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: try await asset.loadTracks(withMediaType: .video)[0],
                                          outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
    reader.timeRange = CMTimeRange(start: CMTime(value: 1, timescale: 1), duration: .positiveInfinity)
    reader.add(output)
    reader.startReading()
    return output.copyNextSampleBuffer()!
}
let normal = try await record("normal.mov", seconds: 2, channels: 1), bright = try await record("bright.mov", seconds: 2, channels: 1, look: Look(brightness: 0.5))
let (a, b) = (measure(try await still(normal.url)).y, measure(try await still(bright.url)).y)
check("the saved video is adjusted: brightness \(Int(a)) becomes \(Int(b))", normal.saved && bright.saved && bright.error == nil && b > a + 15)

// Cameras can send frames with a wrong time, one or several in a row, most often as they turn on.
try await withThrowingTaskGroup(of: (Int, UInt32, Bool, Error?, URL).self) { group in
    for run in [1, 2, 5] {
        for channels: UInt32 in [0, 1] {
            group.addTask {
                let r = try await record("strays \(run) \(channels).mov", seconds: 3, channels: channels, strays: [0, 60], run: run)
                return (run, channels, r.saved, r.error, r.url)
            }
        }
    }
    for try await (run, channels, saved, error, url) in group {
        let length = try await AVURLAsset(url: url).load(.duration).seconds
        check("\(run) in a row with a wrong time are left out, \(channels) channels: \(String(format: "%.2f", length)) s, \(error?.localizedDescription ?? "no error")",
              saved && error == nil && length > (channels == 0 ? 1.5 : 2.8) && length < 3.1)
    }
}

// While a recording is open the camera stays on for a while, here half a second.
let resting = Camera(isPreview: true, restDelay: 0.5)
resting.start()
resting.pause()
check("the camera stays on when a recording opens", resting.status == .ready)
resting.resume()
try await Task.sleep(for: .seconds(1))
check("going back keeps it on", resting.status == .ready)
resting.pause()
try await Task.sleep(for: .seconds(0.3))
resting.pause()
try await Task.sleep(for: .seconds(0.3))
check("opening another recording starts the time again", resting.status == .ready)
try await Task.sleep(for: .seconds(0.7))
check("it turns off after that", resting.status == .off)
resting.resume()
check("going back turns it on again", resting.status == .ready)

let empty = try MovieWriter(url: folder.appendingPathComponent("empty.mov"))
let nothing = await withCheckedContinuation { done in empty.finish { saved, _ in done.resume(returning: saved) } }
check("no frames means nothing saved", !nothing && !FileManager.default.fileExists(atPath: empty.url.path))

print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
