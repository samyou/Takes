import AppKit
import AVFoundation

/// One video file in the recordings folder.
struct Recording: Identifiable, Hashable, Sendable {
    let url: URL
    let date: Date
    let size: Int64
    let modified: Date
    /// The name is a date and time, so the list can show just the time.
    let isDated: Bool

    var id: URL { url }
}

/// File naming and folder reading. Nothing here touches the interface.
enum RecordingFiles {
    static let extensions: Set<String> = ["mov", "mp4", "m4v"]

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f
    }

    /// Reads "2026-12-26 at 14.03.22" and the similar "2026-12-26 14-03-22".
    static func date(fromName name: String) -> Date? {
        let pattern = #/^(\d{4}-\d\d-\d\d)(?: at |[ _])(\d\d)[.\-](\d\d)[.\-](\d\d)(?: \(\d+\))?$/#
        guard let m = name.wholeMatch(of: pattern) else { return nil }
        return formatter("yyyy-MM-dd HH:mm:ss").date(from: "\(m.1) \(m.2):\(m.3):\(m.4)")
    }

    /// A name that isn't taken yet, so a recording can never replace another.
    static func newURL(in folder: URL, at date: Date = Date()) -> URL {
        let base = formatter("yyyy-MM-dd 'at' HH.mm.ss").string(from: date)
        var url = folder.appendingPathComponent(base + ".mov")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(base) (\(n)).mov")
            n += 1
        }
        return url
    }

    /// Newest first.
    static func scan(_ folder: URL, excluding busy: URL? = nil) throws -> [Recording] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        return try FileManager.default
            .contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)
            .compactMap { url in
                guard extensions.contains(url.pathExtension.lowercased()),
                      url.lastPathComponent != busy?.lastPathComponent,
                      let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true
                else { return nil }
                let modified = v.contentModificationDate ?? .distantPast
                let named = date(fromName: url.deletingPathExtension().lastPathComponent)
                return Recording(url: url, date: named ?? modified, size: Int64(v.fileSize ?? 0),
                                 modified: modified, isDated: named != nil)
            }
            .sorted { ($0.date, $0.url.deletingPathExtension().path) > ($1.date, $1.url.deletingPathExtension().path) }
    }

    static func dayTitle(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        let style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        return date.formatted(calendar.isDate(date, equalTo: now, toGranularity: .year) ? style : style.year())
    }

    static func clock(_ seconds: Double) -> String {
        let s = Int(max(0, seconds).rounded(.down))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The recordings folder and what is in it. Follows changes made outside the app too.
@MainActor
final class Library: ObservableObject {
    struct Day: Identifiable {
        let title: String
        let items: [Recording]
        var id: String { title }
    }

    @Published private(set) var folder: URL
    @Published private(set) var days: [Day] = []
    @Published private(set) var problem: String?
    @Published private(set) var loaded = false

    /// The file being recorded right now; hidden until it is finished.
    var busy: URL?

    private var turn = 0
    private var watcher: DispatchSourceFileSystemObject?
    private var pending: Task<Void, Never>?
    private static let key = "folder"

    static var defaultFolder: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Takes", isDirectory: true)
    }

    init() {
        if let saved = UserDefaults.standard.string(forKey: Self.key) {
            folder = URL(fileURLWithPath: saved, isDirectory: true)
        } else {
            folder = Self.defaultFolder
        }
        if folder == Self.defaultFolder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        watch()
        reload()
    }

    var folderName: String {
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["SNAPSHOT_FOLDER"] { return name }
        #endif
        return (folder.path as NSString).abbreviatingWithTildeInPath
    }
    var isEmpty: Bool { days.isEmpty }
    func contains(_ url: URL) -> Bool { days.contains { $0.items.contains { $0.url == url } } }

    /// nil when recordings can be saved, otherwise what to tell the user.
    func cannotSave() -> String? {
        var isFolder: ObjCBool = false
        if folder == Self.defaultFolder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
            return "The folder \(folderName) is missing. Choose another one, or reconnect its drive."
        }
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            return "The app isn’t allowed to save in \(folderName). Choose another folder."
        }
        return nil
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.message = "Choose where to save recordings"
        panel.prompt = "Use This Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url
        UserDefaults.standard.set(url.path, forKey: Self.key)
        days = []
        loaded = false
        watch()
        reload()
    }

    func reload() {
        turn += 1
        let mine = turn, folder = folder, busy = busy
        Task.detached(priority: .userInitiated) {
            let result = Result { try RecordingFiles.scan(folder, excluding: busy) }
            await MainActor.run {
                guard mine == self.turn else { return }   // something newer is on its way
                self.loaded = true
                switch result {
                case .success(let items):
                    self.problem = nil
                    self.days = Self.group(items)
                case .failure:
                    self.days = []
                    self.problem = "Can’t open \(self.folderName). It may have been moved, or its drive disconnected."
                }
            }
        }
    }

    static func group(_ items: [Recording]) -> [Day] {
        var out: [(String, [Recording])] = []
        for item in items {
            let title = RecordingFiles.dayTitle(item.date)
            if out.last?.0 == title { out[out.count - 1].1.append(item) } else { out.append((title, [item])) }
        }
        return out.map { Day(title: $0.0, items: $0.1) }
    }

    func trash(_ url: URL) -> String? {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            reload()
            return nil
        } catch {
            return "Couldn’t move it to the Trash. \(error.localizedDescription)"
        }
    }

    private func watch() {
        watcher?.cancel()
        watcher = nil
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.pending?.cancel()
                self?.pending = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(300))
                    if !Task.isCancelled { self?.reload() }
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watcher = source
    }
}

/// Lengths and thumbnails, read once per file as rows come into view.
@MainActor
final class Previews {
    struct Info { var seconds: Double?; var image: NSImage? }
    static let shared = Previews()
    private var known: [String: Info] = [:]

    private func key(_ r: Recording) -> String { "\(r.url.path)|\(r.modified.timeIntervalSince1970)" }
    func cached(_ r: Recording) -> Info? { known[key(r)] }

    func load(_ r: Recording) async -> Info {
        if let hit = known[key(r)] { return hit }
        let asset = AVURLAsset(url: r.url)
        var info = Info()
        if let d = try? await asset.load(.duration), d.isNumeric { info.seconds = d.seconds }
        guard let seconds = info.seconds, !Task.isCancelled else { return info }
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 240, height: 240)
        maker.requestedTimeToleranceBefore = .positiveInfinity
        maker.requestedTimeToleranceAfter = .positiveInfinity
        let at = CMTime(seconds: min(1, seconds / 2), preferredTimescale: 600)
        if let frame = try? await maker.image(at: at).image { info.image = NSImage(cgImage: frame, size: .zero) }
        if !Task.isCancelled { known[key(r)] = info }
        return info
    }
}
