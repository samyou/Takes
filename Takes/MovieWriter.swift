import AVFoundation
import VideoToolbox

struct Trouble: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// Writes camera frames and sound to one small movie file. Use it from one queue only.
///
/// AVCaptureMovieFileOutput is simpler, but it pads files with up to 700 KB of zeros a second.
final class MovieWriter {
    let url: URL
    private(set) var isStarted = false
    private let writer: AVAssetWriter
    private let clock: CMClock                      // what the times of frames and sound are measured with
    private var video: AVAssetWriterInput?
    private var audio: AVAssetWriterInput?
    private var waiting: [CMSampleBuffer] = []      // sound not written yet
    private var skipped = 0
    private var lastFrame = CMTime.invalid          // the last one with a right time, written or not
    private var lastWritten = CMTime.negativeInfinity

    init(url: URL, clock: CMClock = .hostTimeClock) throws {
        self.url = url
        self.clock = clock
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)   // keeps the file playable after a crash
    }

    func add(sound buffer: CMSampleBuffer) throws {
        waiting.append(buffer)
        guard isStarted else {
            if waiting.count > 200 { waiting.removeFirst() }
            return
        }
        try writeSound()
    }

    func add(frame buffer: CMSampleBuffer) throws {
        guard buffer.imageBuffer != nil else { return }
        // Cameras can send blank frames with a wrong time, mostly when they turn on, and several in a row.
        // Starting from one would make the movie days long. So a frame counts only if its time is about now,
        // give or take what a busy Mac can fall behind, and it comes right after another one.
        let time = buffer.presentationTimeStamp, gap = (time - lastFrame).seconds
        guard abs((clock.time - time).seconds) < 10 else { return }
        lastFrame = time
        if !isStarted {
            // The first sound says how many channels there are. Don't wait forever for a dead microphone.
            skipped += 1
            guard gap > 0, gap < 1, !waiting.isEmpty || skipped >= 30 else { return }
            try start(with: buffer)
        }
        guard let video, video.isReadyForMoreMediaData, gap > 0, gap < 1, time > lastWritten else { return }
        if !video.append(buffer) { throw failure }
        lastWritten = time
        try writeSound()
    }

    /// `saved` is whether there is a playable file, which can be true even after an error.
    func finish(_ done: @escaping (_ saved: Bool, _ error: Error?) -> Void) {
        guard isStarted else {
            if writer.status == .writing { writer.cancelWriting() }
            return done(false, writer.error)
        }
        let end = { [writer, url] in
            guard writer.status != .completed else { return done(true, nil) }
            Task {
                let length = try? await AVURLAsset(url: url).load(.duration).seconds
                done((length ?? 0) > 0, writer.error)
            }
        }
        guard writer.status == .writing else { return end() }
        video?.markAsFinished()
        audio?.markAsFinished()
        writer.finishWriting { end() }
    }

    private var failure: Error { writer.error ?? Trouble("The file couldn’t be written.") }

    private func writeSound() throws {
        while let audio, let next = waiting.first, audio.isReadyForMoreMediaData {
            if !audio.append(next) { throw failure }
            waiting.removeFirst()
        }
    }

    private func start(with frame: CMSampleBuffer) throws {
        let size = frame.formatDescription!.dimensions
        let shrink = min(1, 1920 / Double(max(size.width, size.height)))
        let even = { (side: Int32) in Int((Double(side) * shrink / 2).rounded()) * 2 }
        let video = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,     // plays everywhere
            AVVideoWidthKey: even(size.width), AVVideoHeightKey: even(size.height),
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                                        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: Self.compression,
        ])
        let source = waiting.first?.formatDescription?.audioStreamBasicDescription?.mChannelsPerFrame ?? 1
        let channels = min(2, max(1, Int(source)))
        let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96_000 * channels,
        ])
        for input in [video, audio] {
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else { throw Trouble("Recording isn’t available with this camera.") }
            writer.add(input)
        }
        guard writer.startWriting() else { throw failure }
        writer.startSession(atSourceTime: frame.presentationTimeStamp)     // cuts off sound from before the first frame
        (self.video, self.audio, isStarted) = (video, audio, true)
    }

    /// Constant quality, so a still picture takes little space: about 5 to 15 MB a minute.
    /// The same as OBS's "High Quality, Medium File Size" setting.
    private static var compression: [String: Any] {
        #if arch(arm64)
        [kVTCompressionPropertyKey_Quality as String: 0.5, AVVideoMaxKeyFrameIntervalDurationKey: 2]
        #else   // Intel Macs can't encode by quality
        [AVVideoAverageBitRateKey: 1_500_000, AVVideoMaxKeyFrameIntervalDurationKey: 2]
        #endif
    }
}
