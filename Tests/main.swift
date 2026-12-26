// Checks for file naming and folder reading. Needs no camera. Run from the project folder:
//   swiftc -swift-version 5 Takes/{Library,Camera}.swift Tests/main.swift -o build/takes-tests && build/takes-tests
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

func tone(_ amplitude: Float) throws -> CMSampleBuffer {
    let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: true)!
    let samples = (0..<1024).map { amplitude * sin(Float($0) * 0.1) }
    let block = try CMBlockBuffer(length: 4096)
    try samples.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
    return try CMSampleBuffer(dataBuffer: block, formatDescription: format.formatDescription, numSamples: 1024,
                              sampleTimings: [CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48000), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)], sampleSizes: [4])
}
let silent = Camera.loudness(of: try tone(0)), quiet = Camera.loudness(of: try tone(0.01)), speech = Camera.loudness(of: try tone(0.1)), loud = Camera.loudness(of: try tone(0.9))
check("voice meter: silence \(silent), quiet \(quiet), speech \(speech), loud \(loud)", silent == 0 && quiet > 0.1 && quiet < speech && speech < loud && loud == 1)
print(failures == 0 ? "All passed" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
