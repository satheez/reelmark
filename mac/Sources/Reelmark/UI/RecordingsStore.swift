@preconcurrency import AVFoundation
import AppKit
import Combine

/// One video in the recordings folder.
struct Recording: Identifiable, Hashable {
    let url: URL
    let created: Date
    let modified: Date
    let bytes: Int64

    var id: URL { url }
    var name: String { url.deletingPathExtension().lastPathComponent }
}

/// The videos in the save folder, newest first. Watches the folder, so files added, renamed or
/// deleted in Finder show up straight away. The recording in progress is left out until it's saved.
@MainActor
final class RecordingsStore: ObservableObject {
    static let shared = RecordingsStore()

    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var folder: URL = Prefs.saveFolder

    var totalBytes: Int64 { recordings.reduce(0) { $0 + $1.bytes } }

    private var watcher: DispatchSourceFileSystemObject?
    private var watchedFolder: URL?
    private var refreshTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []

    private init() {}

    func start() {
        refresh()
        // The save folder can be changed in Settings.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, Prefs.saveFolder != self.folder else { return }
                    self.refresh()
                }
            }
            .store(in: &cancellables)
        // A recording that just finished joins the list.
        RecorderController.shared.$activeOutputURL
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh() }
            }
            .store(in: &cancellables)
    }

    func refresh() {
        let folder = Prefs.saveFolder
        if folder != self.folder { self.folder = folder }
        if watcher == nil || watchedFolder != folder { watch(folder) }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                                options: [.skipsHiddenFiles])) ?? []
        let active = RecorderController.shared.activeOutputURL?.standardizedFileURL
        let items = urls.compactMap { url -> Recording? in
            guard ["mp4", "mov"].contains(url.pathExtension.lowercased()),
                  url.standardizedFileURL != active,
                  let values = try? url.resourceValues(forKeys: keys),
                  values.isRegularFile == true else { return nil }
            let modified = values.contentModificationDate ?? .distantPast
            return Recording(url: url, created: values.creationDate ?? modified, modified: modified,
                             bytes: Int64(values.fileSize ?? 0))
        }
        .sorted { $0.created > $1.created }
        if items != recordings { recordings = items }
    }

    // MARK: Actions

    enum RenameError: LocalizedError {
        case invalidName, alreadyExists(String)
        var errorDescription: String? {
            switch self {
            case .invalidName: "Names can't be empty or contain “/” or “:”."
            case .alreadyExists(let name): "There's already a recording called “\(name)”."
            }
        }
    }

    func rename(_ recording: Recording, to newName: String) throws {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"), !name.hasPrefix(".") else {
            throw RenameError.invalidName
        }
        guard name != recording.name else { return }
        let target = recording.url.deletingLastPathComponent()
            .appendingPathComponent(name).appendingPathExtension(recording.url.pathExtension)
        // A change of letter case only is the same file on a case-insensitive disk, and allowed.
        if FileManager.default.fileExists(atPath: target.path),
           target.path.lowercased() != recording.url.path.lowercased() {
            throw RenameError.alreadyExists(name)
        }
        try FileManager.default.moveItem(at: recording.url, to: target)
        refresh()
    }

    /// Moves to the Trash, so it can still be put back from there.
    func moveToTrash(_ items: [Recording]) {
        for item in items {
            try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
        }
        refresh()
    }

    // MARK: Watching the folder

    private func watch(_ folder: URL) {
        watcher?.cancel()
        watcher = nil
        watchedFolder = folder
        let descriptor = Darwin.open(folder.path, O_EVTONLY)
        guard descriptor >= 0 else { return }   // the folder doesn't exist yet; tried again on the next refresh
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, .delete, .rename], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        watcher = source
    }

    /// Several file changes usually arrive together (e.g. while saving), so wait a moment and refresh once.
    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            refresh()
        }
    }
}

/// Thumbnails and durations for the library, loaded once per file version.
@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()

    struct Info {
        let image: NSImage?
        let duration: Double
    }

    private var cache: [Recording: Info] = [:]

    func info(for recording: Recording) async -> Info {
        if let hit = cache[recording] { return hit }
        let asset = AVURLAsset(url: recording.url)
        let seconds = (try? await asset.load(.duration))?.seconds ?? 0
        let duration = seconds.isFinite ? seconds : 0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 520, height: 520)
        let time = CMTime(seconds: min(1, duration / 2), preferredTimescale: 600)
        let image = (try? await generator.image(at: time).image).map {
            NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
        }
        let info = Info(image: image, duration: duration)
        cache[recording] = info
        return info
    }
}
