import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var camera: Camera
    @EnvironmentObject private var library: Library
    @State private var selection: URL?
    @State private var player = AVPlayer()

    private var isBusy: Bool { camera.phase != .idle }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                stage
                controls.padding(.vertical, 16)
            }
            .padding([.horizontal, .top], 20)
            .frame(minWidth: 620)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            sidebar.frame(width: 320)
        }
        .frame(minHeight: 460)
        .onAppear {
            camera.start()
            #if DEBUG
            Checks.run(camera: camera, library: library, player: player) { selection = $0 }
            #endif
        }
        .onChange(of: selection) { _, url in show(url) }
        .onChange(of: library.days.flatMap(\.items)) { _, items in
            if let selection, !items.contains(where: { $0.url == selection }) { self.selection = nil }
        }
        .alert("Takes", isPresented: Binding(get: { camera.alert != nil }, set: { if !$0 { camera.alert = nil } })) {
            Button("OK") {}
        } message: { Text(camera.alert ?? "") }
        .focusedSceneValue(\.recorder, RecorderActions(isRecording: camera.phase == .recording, canRecord: canRecord, toggle: toggle))
    }

    // MARK: Video

    private var stage: some View {
        ZStack {
            Color(white: 0.05)
            // Always present, only hidden: see the note on Camera.
            CameraPreview(layer: camera.preview)
                .opacity(selection == nil && camera.status == .ready ? 1 : 0)
                .accessibilityLabel("Camera preview")
                .accessibilityHidden(selection != nil)
            if selection != nil { PlayerView(player: player) } else { message }
            #if DEBUG
            if let picture = Checks.stage { Image(nsImage: picture).resizable().scaledToFit() }
            #endif
        }
        .overlay(alignment: .topLeading) {
            if let start = camera.startedAt {
                TimelineView(.periodic(from: start, by: 1)) { now in
                    HStack(spacing: 8) {
                        Circle().fill(.red).frame(width: 10, height: 10)
                        Text(RecordingFiles.clock(now.date.timeIntervalSince(start) + 0.05)).monospacedDigit().fontWeight(.semibold)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.65), in: Capsule())
                }
                .padding(14)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var message: some View {
        switch camera.status {
        case .off, .ready: EmptyView()
        case .starting: ProgressView().controlSize(.large).colorScheme(.dark)
        case .denied(let isCamera):
            Notice(text: "Takes needs your \(isCamera ? "camera" : "microphone"). Turn it on in System Settings, then reopen the app.",
                   button: "Open System Settings") {
                let pane = isCamera ? "Privacy_Camera" : "Privacy_Microphone"
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
            }
        case .failed(let text): Notice(text: text, button: "Try Again") { camera.start() }
        }
    }

    private struct Notice: View {
        let text: String, button: String
        let action: () -> Void
        var body: some View {
            VStack(spacing: 14) {
                Text(text).multilineTextAlignment(.center).frame(maxWidth: 360)
                Button(button, action: action)
            }
            .font(.title3).foregroundStyle(.white).colorScheme(.dark).padding(24)
        }
    }

    // MARK: Controls

    private var canRecord: Bool {
        camera.phase == .recording || (camera.phase == .idle && (camera.status == .ready || selection != nil))
    }

    private var controls: some View {
        HStack(spacing: 16) {
            HStack {
                if selection != nil {
                    Button("Back to Camera") { selection = nil }.keyboardShortcut(.cancelAction)
                } else {
                    picker("Camera", camera.cameras, camera.cameraID, camera.use(camera:))
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)

            Button(action: toggle) {
                Label(recordTitle, systemImage: isBusy ? "stop.fill" : "circle.fill")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 22).frame(height: 48)
                    .foregroundStyle(.white)
                    .background(Color(red: 0.88, green: 0.19, blue: 0.15), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(canRecord ? 1 : 0.5)
            .disabled(!canRecord)
            .keyboardShortcut("r", modifiers: [])
            .help("Shortcut: R")
            .fixedSize()

            HStack {
                Spacer(minLength: 0)
                if let url = selection {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    Button("Delete") { delete(url) }
                } else {
                    LevelMeter(camera: camera)
                    picker("Microphone", camera.mics, camera.micID, camera.use(mic:))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .controlSize(.large)
        .background {
            if selection != nil {       // space bar plays and pauses, wherever the focus is
                Button("Play or Pause") { player.rate == 0 ? player.play() : player.pause() }
                    .keyboardShortcut(.space, modifiers: []).opacity(0).accessibilityHidden(true)
            }
        }
    }

    private var recordTitle: String {
        switch camera.phase {
        case .idle: "Record"
        case .starting: "Starting"
        case .recording: "Stop"
        case .saving: "Saving"
        }
    }

    private func picker(_ title: String, _ devices: [Camera.Device], _ current: String, _ choose: @escaping (String) -> Void) -> some View {
        Picker(title, selection: Binding(get: { current }, set: choose)) {
            ForEach(devices) { Text($0.name).tag($0.id) }
        }
        .labelsHidden().frame(maxWidth: 190).disabled(isBusy || devices.isEmpty)
    }

    // MARK: List

    private var sidebar: some View {
        VStack(spacing: 0) {
            Text("Recordings").font(.title3.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 6)
            if library.isEmpty {
                Text(library.problem ?? (library.loaded ? "Press Record to start. Each recording saves itself and shows up here." : ""))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(18)
            } else {
                List(selection: $selection) {
                    ForEach(library.days) { day in
                        Section(day.title) {
                            ForEach(day.items) { item in
                                Row(item: item).contextMenu {
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
                                    Button("Move to Trash") { delete(item.url) }
                                }
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .onDeleteCommand { if let selection { delete(selection) } }
                .disabled(isBusy)
            }
            Divider()
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Saving to").font(.callout).foregroundStyle(.secondary)
                    Button(library.folderName) { NSWorkspace.shared.open(library.folder) }
                        .buttonStyle(.plain).multilineTextAlignment(.leading).help("Open this folder")
                }
                Spacer(minLength: 0)
                Button("Change…") { library.chooseFolder() }.disabled(isBusy)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .background(.background.secondary)
    }

    private struct Row: View {
        let item: Recording
        @State private var info: Previews.Info?

        var body: some View {
            let info = info ?? Previews.shared.cached(item)
            HStack(spacing: 12) {
                ZStack {
                    Color(white: 0.05)
                    if let image = info?.image { Image(nsImage: image).resizable().scaledToFill() }
                }
                .frame(width: 88, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.isDated ? item.date.formatted(date: .omitted, time: .standard) : item.url.lastPathComponent)
                        .fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                    Text([info?.seconds.map(RecordingFiles.clock), item.size.formatted(.byteCount(style: .file))].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(.vertical, 3)
            .help(item.url.lastPathComponent)
            .accessibilityElement(children: .combine)
            .task(id: item) { self.info = await Previews.shared.load(item) }
        }
    }

    // MARK: Actions

    private func show(_ url: URL?) {
        if let url {
            camera.pause()
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
            player.play()
        } else {
            player.pause()
            player.replaceCurrentItem(with: nil)
            if camera.status != .ready, camera.phase == .idle { camera.start() }
        }
    }

    private func toggle() {
        if camera.phase == .recording { return camera.stop() }
        guard canRecord else { return }
        if let problem = library.cannotSave() { camera.alert = problem; return }
        player.pause()
        camera.record(to: RecordingFiles.newURL(in: library.folder))
        selection = nil
    }

    private func delete(_ url: URL) {
        if selection == url { selection = nil }
        if let problem = library.trash(url) { camera.alert = problem }
    }
}

/// Moves with your voice, so you know the microphone hears you.
private struct LevelMeter: View {
    let camera: Camera
    private let width = 60.0
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 15)) { _ in
            // Read here, not inside a nested closure: SwiftUI would not run that again.
            let level = camera.status == .ready ? camera.level : 0
            Capsule().fill(.quaternary)
                .overlay(alignment: .leading) { Rectangle().fill(.green).frame(width: width * level) }
                .clipShape(Capsule())
        }
        .frame(width: width, height: 8)
        .help("Microphone level")
        .accessibilityHidden(true)
    }
}

/// Live picture, mirrored like a mirror. The saved video is not mirrored.
private struct CameraPreview: NSViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = true
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {}
}
