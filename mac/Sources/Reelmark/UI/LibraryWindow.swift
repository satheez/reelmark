import AppKit
import SwiftUI

/// The Recordings window: every video in the save folder, grouped by day.
@MainActor
final class LibraryWindow {
    static let shared = LibraryWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "Recordings"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 580, height: 420)
            window.contentView = NSHostingView(rootView: LibraryView(store: .shared))
            if !window.setFrameUsingName("ReelmarkLibrary") { window.center() }
            window.setFrameAutosaveName("ReelmarkLibrary")
            self.window = window
        }
        RecordingsStore.shared.refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: - Library view

private struct LibraryView: View {
    @ObservedObject var store: RecordingsStore
    @State private var search = ""
    @State private var selection: Set<URL> = []
    @State private var renaming: Recording?
    @State private var newName = ""
    @State private var errorMessage: String?
    @FocusState private var gridFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if store.recordings.isEmpty {
                emptyState
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                grid
            }
        }
        .frame(minWidth: 580, minHeight: 420)
        .alert("Rename Recording", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Couldn't rename", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Recordings")
                    .font(.system(size: 22, weight: .bold))
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 16)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $search)
                    .textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary.opacity(0.7)))
            .frame(width: 220)

            Button {
                try? FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
                NSWorkspace.shared.open(store.folder)
            } label: {
                Image(systemName: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .help("Open the recordings folder in Finder")
        }
        .padding(.horizontal, 24)
        .padding(.top, 38)   // room for the window buttons in the transparent title bar
        .padding(.bottom, 14)
    }

    private var summary: String {
        let folder = (store.folder.path as NSString).abbreviatingWithTildeInPath
        guard !store.recordings.isEmpty else { return folder }
        let count = store.recordings.count == 1 ? "1 recording" : "\(store.recordings.count) recordings"
        let size = ByteCountFormatter.string(fromByteCount: store.totalBytes, countStyle: .file)
        return "\(count) · \(size) · \(folder)"
    }

    // MARK: Grid

    private var filtered: [Recording] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return store.recordings }
        return store.recordings.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private struct DaySection: Identifiable {
        let day: Date
        var items: [Recording]
        var id: Date { day }
    }

    /// Recordings grouped by the day they were made, newest day first.
    private var sections: [DaySection] {
        var result: [DaySection] = []
        let calendar = Calendar.current
        for item in filtered {
            let day = calendar.startOfDay(for: item.created)
            if result.last?.day == day {
                result[result.count - 1].items.append(item)
            } else {
                result.append(DaySection(day: day, items: [item]))
            }
        }
        return result
    }

    private var grid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(Self.dayTitle(section.day))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210, maximum: 320), spacing: 18)],
                                  alignment: .leading, spacing: 20) {
                            ForEach(section.items) { item in
                                RecordingCard(
                                    recording: item,
                                    isSelected: selection.contains(item.url),
                                    onSelect: { select(item) },
                                    onOpen: { NSWorkspace.shared.open(item.url) },
                                    onTrim: { trim(item) },
                                    onExport: { format in export(item, as: format) },
                                    onRename: { startRename(item) },
                                    onTrash: { trash(item) }
                                )
                            }
                        }
                    }
                }
            }
            .padding(24)
        }
        .background {
            // Clicking empty space clears the selection.
            Color.clear.contentShape(Rectangle()).onTapGesture { selection = [] }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($gridFocused)
        .onDeleteCommand { trash(selectedItems) }
        .onKeyPress(.return) {
            guard !selectedItems.isEmpty else { return .ignored }
            for item in selectedItems { NSWorkspace.shared.open(item.url) }
            return .handled
        }
        .onAppear { gridFocused = true }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No recordings yet", systemImage: "film.stack")
        } description: {
            Text("Recordings you make are saved to \((store.folder.path as NSString).abbreviatingWithTildeInPath) and appear here.")
        } actions: {
            HStack {
                Button("Record Full Screen") { RecorderController.shared.recordFullScreen() }
                Button("Record Area") { RecorderController.shared.recordArea() }
            }
        }
    }

    // MARK: Actions

    private var selectedItems: [Recording] {
        store.recordings.filter { selection.contains($0.url) }
    }

    /// Click selects one; ⌘-click adds or removes; ⇧-click extends.
    private func select(_ item: Recording) {
        gridFocused = true
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(item.url) { selection.remove(item.url) } else { selection.insert(item.url) }
        } else if flags.contains(.shift), let anchor = filtered.firstIndex(where: { selection.contains($0.url) }),
                  let index = filtered.firstIndex(of: item) {
            let range = min(anchor, index)...max(anchor, index)
            selection = Set(filtered[range].map(\.url))
        } else {
            selection = [item.url]
        }
    }

    private func trim(_ item: Recording) {
        Task {
            _ = await TrimWindow.run(url: item.url)
            store.refresh()
        }
    }

    private func export(_ item: Recording, as format: ShareFormat) {
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        Task { await ShareExporter.run(item.url, as: format, on: screen) }
    }

    private func startRename(_ item: Recording) {
        newName = item.name
        renaming = item
    }

    private func commitRename() {
        guard let item = renaming else { return }
        renaming = nil
        do {
            try store.rename(item, to: newName)
            selection = []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Trashing a selected card trashes the whole selection; otherwise just that card.
    private func trash(_ item: Recording) {
        trash(selection.contains(item.url) ? selectedItems : [item])
    }

    private func trash(_ items: [Recording]) {
        guard !items.isEmpty else { return }
        store.moveToTrash(items)
        selection.subtract(items.map(\.url))
    }

    private static func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        if calendar.isDate(day, equalTo: .now, toGranularity: .year) {
            return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return day.formatted(.dateTime.day().month(.wide).year())
    }
}

// MARK: - Card

private struct RecordingCard: View {
    let recording: Recording
    let isSelected: Bool
    let onSelect: () -> Void
    let onOpen: () -> Void
    let onTrim: () -> Void
    let onExport: (ShareFormat) -> Void
    let onRename: () -> Void
    let onTrash: () -> Void

    @State private var info: ThumbnailCache.Info?
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            thumbnail
            VStack(alignment: .leading, spacing: 2) {
                Text(recording.name)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: onOpen)
        .onTapGesture(perform: onSelect)
        .onDrag { NSItemProvider(contentsOf: recording.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open", action: onOpen)
            Button("Trim…", action: onTrim)
            Menu("Export") {
                Button(ShareFormat.hd1080.menuTitle) { onExport(.hd1080) }
                Button(ShareFormat.hd720.menuTitle) { onExport(.hd720) }
                Divider()
                if (info?.duration ?? 0) <= ShareFormat.gifMaxSeconds {
                    Button(ShareFormat.gif.menuTitle) { onExport(.gif) }
                } else {
                    Button("GIF (trim to under a minute first)") {}.disabled(true)
                }
            }
            Button("Rename…", action: onRename)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([recording.url]) }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([recording.url as NSURL])
            }
            Divider()
            Button("Move to Trash", role: .destructive, action: onTrash)
        }
        .task(id: recording) {
            info = await ThumbnailCache.shared.info(for: recording)
        }
        .help("Double-click to open. Drag into another app to share.")
    }

    private var thumbnail: some View {
        Color.black
            .aspectRatio(16 / 10, contentMode: .fit)
            .overlay {
                if let image = info?.image {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(systemName: "film")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.35))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                                  lineWidth: isSelected ? 3 : 1)
            }
            .overlay(alignment: .bottomLeading) {
                if let duration = info?.duration, duration > 0 {
                    Text(Self.format(duration))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.6), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(8)
                }
            }
            .overlay(alignment: .topTrailing) {
                if hovering {
                    HStack(spacing: 4) {
                        hoverButton("scissors", "Trim", action: onTrim)
                        hoverButton("folder", "Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([recording.url])
                        }
                        hoverButton("trash", "Move to Trash", action: onTrash)
                    }
                    .padding(6)
                    .transition(.opacity)
                }
            }
            .overlay {
                if hovering {
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.45), in: Circle())
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeOut(duration: 0.15), value: hovering)
    }

    private func hoverButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .help(title)
    }

    private var details: String {
        let time = recording.created.formatted(date: .omitted, time: .shortened)
        let size = ByteCountFormatter.string(fromByteCount: recording.bytes, countStyle: .file)
        return "\(time) · \(recording.url.pathExtension.uppercased()) · \(size)"
    }

    static func format(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}
