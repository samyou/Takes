import SwiftUI

@main
struct TakesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Takes", id: "main") {
            ContentView()
                .environmentObject(delegate.camera)
                .environmentObject(delegate.library)
                .environmentObject(delegate.updates)
        }
        .defaultSize(width: 1180, height: 760)
        .commands { RecorderCommands(library: delegate.library, updates: delegate.updates) }
    }
}

struct RecorderActions {
    var isRecording: Bool
    var isBusy: Bool
    var isWatching: Bool
    var canPress: Bool
    var press: () -> Void
}

private struct RecorderKey: FocusedValueKey { typealias Value = RecorderActions }
extension FocusedValues {
    var recorder: RecorderActions? {
        get { self[RecorderKey.self] }
        set { self[RecorderKey.self] = newValue }
    }
}

private struct RecorderCommands: Commands {
    let library: Library
    @ObservedObject var updates: Updates
    @FocusedValue(\.recorder) private var recorder
    @AppStorage(ListPlace.key) private var listPlace = ListPlace.right

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updates.check() }.disabled(!updates.canCheck || recorder?.isBusy == true)
            Toggle("Check for Updates Automatically", isOn: $updates.isAutomatic)
        }
        CommandGroup(replacing: .newItem) {
            Button(recorder?.isRecording == true ? "Stop Recording" : recorder?.isWatching == true ? "Back to Camera" : "Start Recording") { recorder?.press() }
                .keyboardShortcut("n").disabled(recorder?.canPress != true)
            Divider()
            Button("Open Recordings Folder") { NSWorkspace.shared.open(library.folder) }.keyboardShortcut("o")
            Button("Change Recordings Folder…") { library.chooseFolder() }.disabled(recorder?.isRecording != false)
        }
        CommandGroup(before: .toolbar) {
            Picker("Recordings List", selection: $listPlace) {
                Text("On the Right").tag(ListPlace.right)
                Text("At the Bottom").tag(ListPlace.bottom)
            }
            Divider()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    #if DEBUG
    /// Draws the window to a PNG without using the camera, for checking the layout.
    private let snapshot = ProcessInfo.processInfo.environment["SNAPSHOT"]
    /// For trying out updates: a setting, because the app opens again without its environment.
    private let withoutCamera = UserDefaults.standard.bool(forKey: "withoutCamera")
    #else
    private let snapshot: String? = nil
    private let withoutCamera = false
    #endif

    lazy var camera = Camera(isPreview: snapshot != nil || withoutCamera)
    lazy var library = Library()
    lazy var updates = Updates(camera: camera, isPreview: snapshot != nil)

    func applicationDidFinishLaunching(_ notification: Notification) {
        camera.onFile = { [library] url in
            library.busy = url
            library.reload()
        }
        if let snapshot { takeSnapshot(to: snapshot) }
    }

    func applicationDidBecomeActive(_ notification: Notification) { library.reload() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// Finish writing the file before quitting.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard camera.phase != .idle else { return .terminateNow }
        camera.whenIdle = { sender.reply(toApplicationShouldTerminate: true) }
        camera.stop()
        return .terminateLater
    }

    private func takeSnapshot(to path: String) {
        Task {
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.isVisible }) {   // just fits a widescreen picture
                window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 1180, height: 593)), display: true)
            }
            try? await Task.sleep(for: .seconds(4))
            // The content view's parent includes the title bar.
            if let view = NSApp.windows.first(where: { $0.isVisible })?.contentView?.superview,
               let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
                // How much green is on screen, a few times: it must change as the meter moves.
                var greens: [Int] = []
                for _ in 0..<8 {
                    view.cacheDisplay(in: view.bounds, to: image)
                    var count = 0
                    if let p = image.bitmapData {
                        let step = image.samplesPerPixel
                        for i in stride(from: 0, to: image.bytesPerRow * image.pixelsHigh - step, by: step)
                        where Int(p[i + 1]) > Int(p[i]) + 60 && Int(p[i + 1]) > Int(p[i + 2]) + 60 { count += 1 }
                    }
                    greens.append(count)
                    try? await Task.sleep(for: .milliseconds(300))
                }
                print("meter", Set(greens).count > 2 ? "moves" : "STUCK", greens)
            }
            exit(0)
        }
    }
}
