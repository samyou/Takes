import Combine
import Sparkle

/// Finds, downloads and installs new versions, using Sparkle.
///
/// The daily check never opens a window by itself: it only sets `available`, which shows
/// a button. Installing waits until nothing is being recorded or saved.
@MainActor
final class Updates: NSObject, ObservableObject {
    /// The newer version that was found, e.g. "1.3".
    @Published private(set) var available: String?
    @Published private(set) var canCheck = false
    @Published var isAutomatic = false {
        didSet { if isAutomatic != updater.automaticallyChecksForUpdates { updater.automaticallyChecksForUpdates = isAutomatic } }
    }

    private let camera: Camera
    private var waiting: AnyCancellable?
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    private var updater: SPUUpdater { controller.updater }

    init(camera: Camera, isPreview: Bool) {
        self.camera = camera
        super.init()
        #if DEBUG
        available = ProcessInfo.processInfo.environment["SNAPSHOT_UPDATE"]
        #endif
        guard !isPreview else { return }
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.startUpdater()
        isAutomatic = updater.automaticallyChecksForUpdates
    }

    /// Shows what is new, with a button to install it.
    func check() { controller.checkForUpdates(nil) }
}

extension Updates: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock install: @escaping () -> Void) -> Bool {
        guard camera.phase != .idle else { return false }
        waiting = camera.$phase.filter { $0 == .idle }.first().receive(on: DispatchQueue.main).sink { _ in install() }
        return true
    }
}

extension Updates: @preconcurrency SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate { available = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() { available = nil }
}
