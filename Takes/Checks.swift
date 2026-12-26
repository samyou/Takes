#if DEBUG
import AppKit
import AVFoundation

/// Development only, not in the released app.
/// CAMERA_CHECK=<report file> switches quickly between the real camera and videos,
/// and reports freezes, playback and microphone level. It records nothing.
@MainActor
enum Checks {
    /// Drawn in place of video, which window snapshots can't capture.
    static let stage = ProcessInfo.processInfo.environment["SNAPSHOT_STAGE"].flatMap { NSImage(contentsOfFile: $0) }

    static func run(camera: Camera, library: Library, player: AVPlayer, select: @escaping (URL?) -> Void) {
        let env = ProcessInfo.processInfo.environment
        if let path = env["SNAPSHOT_PLAY"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { select(library.days.flatMap(\.items).first { $0.url.path == path }?.url) }
        }
        guard let report = env["CAMERA_CHECK"] else { return }
        let beat = Beat(report: report)
        Task {
            for _ in 0..<900 where camera.status != .ready { try? await Task.sleep(for: .milliseconds(100)) }
            guard camera.status == .ready else { beat.finish("camera not ready: \(camera.status)", 1) }
            beat.watch()
            let videos = library.days.flatMap(\.items).map(\.url)
            var played = 0
            for i in 0..<16 {
                select(videos[i % videos.count])
                try? await Task.sleep(for: .milliseconds([60, 300, 900, 1600][i % 4]))
                if player.currentTime().seconds > 0.2 { played += 1 }
                select(nil)
                try? await Task.sleep(for: .milliseconds([1500, 40, 700, 200][i % 4]))
            }
            for _ in 0..<100 where camera.status != .ready { try? await Task.sleep(for: .milliseconds(100)) }
            var levels: [Double] = []
            for _ in 0..<40 { levels.append(camera.level); try? await Task.sleep(for: .milliseconds(100)) }
            beat.finish("switched 16 times, \(played) played, camera \(camera.status), longest stall \(Int(beat.worst * 1000)) ms, "
                + String(format: "level min %.2f max %.2f, %d different values", levels.min()!, levels.max()!, Set(levels).count), 0)
        }
    }

    /// Notices from another thread when the main thread stops responding.
    final class Beat: @unchecked Sendable {
        private let lock = NSLock(), report: String
        private var last = Date(), longest = 0.0
        init(report: String) { self.report = report }
        var worst: Double { lock.withLock { longest } }

        func watch() {
            lock.withLock { last = Date() }
            Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [self] _ in
                lock.withLock { longest = max(longest, -last.timeIntervalSinceNow); last = Date() }
            }
            Thread.detachNewThread { [self] in
                while true {
                    Thread.sleep(forTimeInterval: 0.5)
                    if lock.withLock({ -last.timeIntervalSinceNow }) > 8 { finish("FROZEN", 2) }
                }
            }
        }

        func finish(_ text: String, _ code: Int32) -> Never {
            try? (text + "\n").write(toFile: report, atomically: true, encoding: .utf8)
            exit(code)
        }
    }
}
#endif
