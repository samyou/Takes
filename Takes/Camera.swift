import AppKit
import AVFoundation

/// The camera, the microphone, and writing them to a file.
///
/// Published values change on the main thread; the capture session is only
/// touched on `queue`. This is not just for speed: stopping the session waits for
/// the main thread, so if the main thread is waiting for the session, both freeze.
final class Camera: NSObject, ObservableObject {
    enum Status: Equatable {
        case off, starting, ready
        case denied(camera: Bool)
        case failed(String)
    }
    enum Phase { case idle, starting, recording, saving }
    struct Device: Identifiable, Hashable { let id: String; let name: String }

    @Published private(set) var status = Status.off
    @Published private(set) var phase = Phase.idle
    @Published private(set) var startedAt: Date?
    @Published private(set) var cameras: [Device] = []
    @Published private(set) var mics: [Device] = []
    @Published private(set) var cameraID = ""
    @Published private(set) var micID = ""
    @Published var alert: String?

    /// Lives as long as the app: adding or removing it would touch the session.
    let preview: AVCaptureVideoPreviewLayer
    private let session = AVCaptureSession()
    /// Called on the main thread with the file being written, or nil when it is done.
    var onFile: ((URL?) -> Void)?
    /// Called once when nothing is being recorded or saved any more.
    var whenIdle: (() -> Void)? { didSet { if phase == .idle { runWhenIdle() } } }

    private let queue = DispatchQueue(label: "camera")
    private let movie = AVCaptureMovieFileOutput()
    private let sound = AVCaptureAudioDataOutput()
    private var turn = 0
    private var target: URL?
    private var activity: NSObjectProtocol?
    private let levelLock = NSLock()
    private var levelValue: Float = 0
    private let isPreview: Bool

    init(isPreview: Bool = false) {
        self.isPreview = isPreview
        preview = AVCaptureVideoPreviewLayer(session: session)
        super.init()
        preview.videoGravity = .resizeAspect
        sound.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                               AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
        movie.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)   // keeps the file playable after a crash
        sound.setSampleBufferDelegate(self, queue: DispatchQueue(label: "level"))
        let center = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.devicesChanged() }
        }
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            self?.fail("The camera stopped. \(error?.localizedDescription ?? "")")
        }
    }

    // MARK: Turning on and off

    func start() {
        guard !isPreview else {
            status = .ready
            cameras = [Device(id: "1", name: "MacBook Pro Camera")]
            mics = [Device(id: "1", name: "MacBook Pro Microphone")]
            (cameraID, micID) = ("1", "1")
            #if DEBUG
            if ProcessInfo.processInfo.environment["SNAPSHOT_RECORDING"] != nil {
                phase = .recording
                startedAt = Date(timeIntervalSinceNow: -83)
            }
            #endif
            return
        }
        turn += 1
        let mine = turn
        if status != .ready { status = .starting }
        Task { @MainActor in
            let camera = await AVCaptureDevice.requestAccess(for: .video)
            let mic = await AVCaptureDevice.requestAccess(for: .audio)
            guard mine == self.turn else { return }
            guard camera, mic else {
                self.status = .denied(camera: !camera)
                self.cancelStart()
                return
            }
            self.configure(mine)
        }
    }

    /// Turns the camera light off, e.g. while watching a recording.
    func pause() {
        guard phase == .idle else { return }
        turn += 1
        status = .off
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    func use(camera id: String) { UserDefaults.standard.set(id, forKey: "camera"); start() }
    func use(mic id: String) { UserDefaults.standard.set(id, forKey: "mic"); start() }

    private static func find(_ media: AVMediaType) -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = media == .video
            ? [.builtInWideAngleCamera, .external, .continuityCamera] : [.microphone, .external]
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: media, position: .unspecified).devices
    }

    private func configure(_ mine: Int) {
        let wantedCamera = UserDefaults.standard.string(forKey: "camera")
        let wantedMic = UserDefaults.standard.string(forKey: "mic")
        queue.async { [self] in
            let cams = Self.find(.video), inputs = Self.find(.audio)
            // The Mac's own camera wins over a nearby iPhone unless the user picked one.
            let cam = cams.first { $0.uniqueID == wantedCamera } ?? cams.first { $0.deviceType == .builtInWideAngleCamera } ?? cams.first
            let mic = inputs.first { $0.uniqueID == wantedMic } ?? AVCaptureDevice.default(for: .audio) ?? inputs.first
            var problem: String?
            if let cam, let mic {
                do { try connect(cam, mic) } catch { problem = "The camera didn’t start. \(error.localizedDescription)" }
            } else {
                problem = cam == nil ? "No camera found. Connect one and try again." : "No microphone found. Connect one and try again."
            }
            if problem == nil {
                if !session.isRunning { session.startRunning() }
                if !session.isRunning { problem = "The camera didn’t start. Another app may be using it." }
            }
            DispatchQueue.main.async { [self] in
                guard mine == turn else { return }
                cameras = cams.map { Device(id: $0.uniqueID, name: $0.localizedName) }
                mics = inputs.map { Device(id: $0.uniqueID, name: $0.localizedName) }
                cameraID = cam?.uniqueID ?? ""
                micID = mic?.uniqueID ?? ""
                if let problem { fail(problem) } else { status = .ready; if target != nil { begin() } }
            }
        }
    }

    private func connect(_ cam: AVCaptureDevice, _ mic: AVCaptureDevice) throws {
        let current = session.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device.uniqueID }
        guard Set(current) != [cam.uniqueID, mic.uniqueID] else { return }
        let video = try AVCaptureDeviceInput(device: cam), audio = try AVCaptureDeviceInput(device: mic)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach(session.removeInput)
        session.sessionPreset = .high
        for input in [video, audio] {
            guard session.canAddInput(input) else { throw Trouble("\(input.device.localizedName) can’t be used.") }
            session.addInput(input)
        }
        if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
        for output in [movie, sound] as [AVCaptureOutput] where !session.outputs.contains(output) {
            guard session.canAddOutput(output) else { throw Trouble("Recording isn’t available with this camera.") }
            session.addOutput(output)
        }
        if let mirror = preview.connection, mirror.isVideoMirroringSupported {
            mirror.automaticallyAdjustsVideoMirroring = false
            mirror.isVideoMirrored = true
        }
        if let link = movie.connection(with: .video) {
            if link.isVideoMirroringSupported {      // only the preview is a mirror
                link.automaticallyAdjustsVideoMirroring = false
                link.isVideoMirrored = false
            }
            movie.setOutputSettings([
                AVVideoCodecKey: AVVideoCodecType.h264,     // plays everywhere
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],     // about 45 MB a minute
            ], for: link)
        }
    }

    private struct Trouble: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private func fail(_ text: String) {
        status = .failed(text)
        cancelStart()
    }

    private func cancelStart() {
        guard phase == .starting else { return }
        target = nil
        setPhase(.idle)
    }

    private func devicesChanged() {
        guard phase == .idle, status != .off, !isPreview else { return }
        start()
    }

    // MARK: Recording

    func record(to url: URL) {
        guard phase == .idle, !isPreview else { return }
        setPhase(.starting)
        target = url
        if status == .ready { begin() } else { start() }
    }

    private func begin() {
        guard phase == .starting, let url = target else { return }
        target = nil
        onFile?(url)
        queue.async { [self] in
            guard session.isRunning, movie.connection(with: .video)?.isActive == true else {
                DispatchQueue.main.async { [self] in
                    onFile?(nil)
                    setPhase(.idle)
                    alert = "The camera isn’t ready. Try again."
                }
                return
            }
            movie.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stop() {
        guard phase == .recording else { return }
        setPhase(.saving)
        queue.async { [movie] in movie.stopRecording() }
    }

    private func setPhase(_ new: Phase) {
        phase = new
        if new == .recording, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Recording")
        }
        if new == .idle {
            startedAt = nil
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            runWhenIdle()
        }
    }

    private func runWhenIdle() {
        guard let action = whenIdle else { return }
        whenIdle = nil
        action()
    }

    /// Microphone loudness from 0 to 1.
    var level: Double {
        // Without a camera, a made-up level that keeps changing, to check the meter moves.
        if isPreview { return abs(sin(Date().timeIntervalSinceReferenceDate * 1.3)) }
        return levelLock.withLock { Double(levelValue) }
    }
}

extension Camera: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo url: URL, from connections: [AVCaptureConnection]) {
        DispatchQueue.main.async { [self] in
            guard phase == .starting else { return }
            startedAt = Date()
            setPhase(.recording)
            // Quit was chosen while the recording was still starting.
            if whenIdle != nil { stop() }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo url: URL, from connections: [AVCaptureConnection], error: Error?) {
        let saved = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool ?? false)
        DispatchQueue.main.async { [self] in
            onFile?(nil)
            setPhase(.idle)
            if let error {
                alert = saved ? "Recording stopped early, but everything up to then was saved. \(error.localizedDescription)"
                              : "This recording didn’t save. \(error.localizedDescription)"
            }
        }
    }
}

extension Camera: AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Self.loudness(of: buffer)
        levelLock.withLock { levelValue = max(now, levelValue * 0.85) }
    }

    /// 0 for silence, 1 for a loud voice. Expects 32-bit float samples.
    static func loudness(of buffer: CMSampleBuffer) -> Float {
        guard let data = buffer.dataBuffer else { return 0 }
        var sum: Float = 0, count = 0
        try? data.withContiguousStorage { raw in
            for sample in raw.bindMemory(to: Float.self) { sum += sample * sample; count += 1 }
        }
        guard count > 0, sum > 0 else { return 0 }
        let db = 10 * log10(sum / Float(count))
        return min(1, max(0, (db + 55) / 40))
    }
}
