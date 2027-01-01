import AVKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var camera: Camera
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var updates: Updates
    @State private var selection: URL?
    @State private var player = AVPlayer()
    @State private var isAdjusting = false
    @AppStorage(ListPlace.key) private var listPlace = ListPlace.right
    @FocusState private var isStripFocused: Bool
    /// Scroll bars that are always shown, as with a mouse, need room under the strip.
    @State private var hasFixedScrollBars = NSScroller.preferredScrollerStyle == .legacy

    private var isBusy: Bool { camera.phase != .idle }

    var body: some View {
        // One layout that changes direction, so the camera view is never remade.
        let layout = listPlace == .right ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            VStack(spacing: 0) {
                stage
                controls.padding(.vertical, listPlace == .right ? 16 : 10)
            }
            .padding(.horizontal, 20).padding(.top, listPlace == .right ? 20 : 10)
            .frame(minWidth: 620)
            .background(Color(nsColor: .windowBackgroundColor))
            Divider()
            switch listPlace {
            case .right: sidebar.frame(width: 320)
            case .bottom: strip
            }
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
        .focusedSceneValue(\.recorder, RecorderActions(isRecording: camera.phase == .recording, isBusy: isBusy, isWatching: isWatching, canPress: canPress, press: press))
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

    /// A recording is open instead of the camera. The main button then goes back to the camera,
    /// so you always see yourself before you record.
    private var isWatching: Bool { selection != nil && !isBusy }

    private var canPress: Bool {
        isWatching || camera.phase == .recording || (camera.phase == .idle && camera.status == .ready)
    }

    private var controls: some View {
        HStack(spacing: 16) {
            HStack {
                if selection == nil {
                    picker("Camera", camera.cameras, camera.cameraID, camera.use(camera:))
                    Button { isAdjusting.toggle() } label: {
                        Image(systemName: "slider.horizontal.3").foregroundStyle(camera.look.isNeutral ? Color.primary : Color.accentColor)
                    }
                    .help("Adjust the picture")
                    .accessibilityLabel("Adjust Picture")
                    .popover(isPresented: $isAdjusting, arrowEdge: .bottom) { LookPanel(look: $camera.look) }     // below, to keep the picture in view
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)

            Button(action: press) {
                Label(mainTitle, systemImage: isWatching ? "video.fill" : isBusy ? "stop.fill" : "circle.fill")
                    .font(.title3.weight(.semibold))
                    .padding(.horizontal, 22).frame(height: 48)
                    .foregroundStyle(isWatching ? Color.primary : .white)
                    .background(isWatching ? Color.primary.opacity(0.12) : Color(red: 0.88, green: 0.19, blue: 0.15), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .opacity(canPress ? 1 : 0.5)
            .disabled(!canPress)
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
            if selection != nil {       // shortcuts that work wherever the focus is
                Group {
                    Button("Play or Pause") { player.rate == 0 ? player.play() : player.pause() }
                        .keyboardShortcut(.space, modifiers: [])
                    Button("Close") { selection = nil }.keyboardShortcut(.cancelAction)
                }
                .opacity(0).accessibilityHidden(true)
            }
        }
    }

    private var mainTitle: String {
        if isWatching { return "Back to Camera" }
        return switch camera.phase {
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
            HStack {
                Text("Recordings").font(.title3.bold())
                Spacer(minLength: 0)
                updateButton
                placeButton
            }
            .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 6)
            if library.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(18)
            } else {
                List(selection: $selection) {
                    ForEach(library.days) { day in
                        Section(day.title) {
                            ForEach(day.items) { item in
                                Row(item: item).contextMenu { actions(for: item) }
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

    /// The list along the bottom, for small screens: as low as it can be, to leave room for the picture.
    private var strip: some View {
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                Text("Recordings").font(.headline)
                updateButton
                Spacer(minLength: 0)
                Text("Saving to").foregroundStyle(.secondary)
                Button(library.folderName) { NSWorkspace.shared.open(library.folder) }
                    .buttonStyle(.plain).lineLimit(1).truncationMode(.middle).help("Open this folder")
                Button("Change…") { library.chooseFolder() }.disabled(isBusy)
                placeButton
            }
            .font(.callout).controlSize(.small)
            .padding(.horizontal, 20)
            if library.isEmpty {
                Text(emptyText).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 20)
            } else {
                cards
            }
        }
        .padding(.top, 6)
        .frame(height: hasFixedScrollBars ? 148 : 134)
        .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
            hasFixedScrollBars = NSScroller.preferredScrollerStyle == .legacy
        }
        .background(.background.secondary)
    }

    private var cards: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 6) {
                    ForEach(library.days) { day in
                        ForEach(day.items) { item in
                            let isFirst = item == day.items.first
                            VStack(alignment: .leading, spacing: 0) {
                                // The day's name may reach over the next card of the same day.
                                Text(isFirst ? day.title : " ").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    .fixedSize()
                                    .frame(width: day.items.count > 1 ? Row.cardWidth : nil, alignment: .leading)
                                    .padding(.leading, 5)
                                    .accessibilityHidden(!isFirst)
                                Button { selection = item.url; isStripFocused = true } label: {
                                    Row(item: item, isCard: true)
                                        .padding(.horizontal, 5).padding(.vertical, 4)
                                        .background(selection == item.url ? Color.accentColor.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .focusable(false)
                                .accessibilityAddTraits(selection == item.url ? .isSelected : [])
                                .contextMenu { actions(for: item) }
                            }
                            .padding(.leading, isFirst && day.id != library.days.first?.id ? 10 : 0)
                            .id(item.url)
                        }
                    }
                }
                .padding(.horizontal, 15)
            }
            .focusable()
            .focused($isStripFocused)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                if direction == .left { move(-1) } else if direction == .right { move(1) }
            }
            .onDeleteCommand { if let selection { delete(selection) } }
            .onChange(of: selection, initial: true) { _, url in
                if let url { withAnimation { scroller.scrollTo(url) } }
            }
            .disabled(isBusy)
            .opacity(isBusy ? 0.5 : 1)
        }
    }

    private var emptyText: String {
        library.problem ?? (library.loaded ? "Press Record to start. Each recording saves itself and shows up here." : "")
    }

    /// Only there when a newer version was found.
    @ViewBuilder private var updateButton: some View {
        if let version = updates.available {
            Button("Update to \(version)") { updates.check() }
                .buttonStyle(.borderedProminent).controlSize(.small).fixedSize()
                .disabled(isBusy)
                .help("See what is new and install it")
        }
    }

    private var placeButton: some View {
        let other: ListPlace = listPlace == .right ? .bottom : .right
        return Button { listPlace = other } label: { Image(systemName: other.symbol) }
            .buttonStyle(.borderless)
            .help("Move the list \(other == .right ? "to the right" : "to the bottom")")
            .accessibilityLabel("Move List \(other.title)")
    }

    @ViewBuilder private func actions(for item: Recording) -> some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        Button("Move to Trash") { delete(item.url) }
    }

    private struct Row: View {
        static let cardWidth = 100.0
        let item: Recording
        /// Smaller, with the text on and under the picture, for the strip.
        var isCard = false
        @State private var info: Previews.Info?

        var body: some View {
            let info = info ?? Previews.shared.cached(item)
            let length = info?.seconds.map(RecordingFiles.clock), size = item.size.formatted(.byteCount(style: .file))
            let name = Text(item.isDated ? item.date.formatted(date: .omitted, time: .standard) : item.url.lastPathComponent)
                .fontWeight(.semibold)
            let picture = ZStack {
                Color(white: 0.05)
                if let image = info?.image { Image(nsImage: image).resizable().scaledToFill() }
            }
            Group {
                if isCard {
                    VStack(alignment: .leading, spacing: 2) {
                        picture.frame(width: Self.cardWidth, height: 56)
                            .overlay(alignment: .bottomTrailing) {
                                if let length {
                                    Text(length).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                                        .padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 4)).padding(3)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        name.font(.caption).lineLimit(1).truncationMode(.middle).frame(width: Self.cardWidth, alignment: .leading)
                    }
                } else {
                    HStack(spacing: 12) {
                        picture.frame(width: 88, height: 50).clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            name.lineLimit(1).truncationMode(.middle)
                            Text([length, size].compactMap { $0 }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
            .help(isCard ? "\(item.url.lastPathComponent), \(size)" : item.url.lastPathComponent)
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
            camera.resume()
        }
    }

    /// Selects the recording before or after the current one, for the arrow keys.
    private func move(_ step: Int) {
        let urls = library.days.flatMap(\.items).map(\.url)
        guard let now = urls.firstIndex(where: { $0 == selection }) else { selection = urls.first; return }
        if urls.indices.contains(now + step) { selection = urls[now + step] }
    }

    /// What the main button does: back to the camera, record or stop.
    private func press() {
        if camera.phase == .recording { return camera.stop() }
        guard canPress else { return }
        if isWatching { selection = nil; return }
        if let problem = library.cannotSave() { camera.alert = problem; return }
        camera.record(to: RecordingFiles.newURL(in: library.folder))
    }

    private func delete(_ url: URL) {
        if selection == url { selection = nil }
        if let problem = library.trash(url) { camera.alert = problem }
    }
}

/// Where the list of recordings is.
enum ListPlace: String, CaseIterable {
    case right, bottom
    static let key = "listPlace"
    var title: String { self == .right ? "to the Right" : "to the Bottom" }
    var symbol: String { self == .right ? "sidebar.right" : "rectangle.bottomthird.inset.filled" }
}

/// Sliders for the camera's picture. They also change what is recorded.
private struct LookPanel: View {
    @Binding var look: Look

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                row("Brightness", $look.brightness)
                row("Contrast", $look.contrast)
                row("Saturation", $look.saturation)
                row("Warmth", $look.warmth)
                row("Sharpness", $look.sharpness, from: 0)
            }
            HStack {
                Text("Used for new recordings.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Reset") { look = Look() }.disabled(look.isNeutral)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private func row(_ title: String, _ value: Binding<Double>, from low: Double = -1) -> some View {
        // Easy to put back to exactly zero.
        let snapped = Binding(get: { value.wrappedValue }, set: { value.wrappedValue = abs($0) < 0.04 ? 0 : ($0 * 100).rounded() / 100 })
        return GridRow {
            Text(title)
            Slider(value: snapped, in: low...1) { Text(title) }.labelsHidden()
            Text(Int((value.wrappedValue * 100).rounded()), format: .number.sign(strategy: low < 0 ? .always(includingZero: false) : .automatic))
                .monospacedDigit().foregroundStyle(.secondary).frame(width: 38, alignment: .trailing)
        }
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
