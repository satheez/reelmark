@preconcurrency import AVFoundation
import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Share-ready versions of a recording, saved next to it.
enum ShareFormat: CaseIterable, Identifiable {
    case hd1080, hd720, gif

    var id: Self { self }

    /// GIFs get big fast, so they're offered for short clips only.
    static let gifMaxSeconds: Double = 60

    var menuTitle: String {
        switch self {
        case .hd1080: "Smaller Copy (1080p)"
        case .hd720: "Smaller Copy (720p)"
        case .gif: "GIF"
        }
    }

    var progressTitle: String {
        switch self {
        case .hd1080: "Making a 1080p copy…"
        case .hd720: "Making a 720p copy…"
        case .gif: "Making a GIF…"
        }
    }

    fileprivate var nameSuffix: String? {
        switch self {
        case .hd1080: "1080p"
        case .hd720: "720p"
        case .gif: nil
        }
    }

    fileprivate var fileExtension: String { self == .gif ? "gif" : "mp4" }
}

/// Makes share-ready copies: smaller H.264 MP4s that play everywhere (Slack, email, browsers),
/// or GIFs of short clips. Shows a progress card with Cancel while it works.
@MainActor
enum ShareExporter {
    private static var isRunning = false
    private static var panel: NSPanel?

    /// Exports `source` and shows the result in the preview card. Returns the new file, or nil if it was
    /// cancelled or failed (failures are reported to the user).
    @discardableResult
    static func run(_ source: URL, as format: ShareFormat, on screen: NSScreen) async -> URL? {
        guard !isRunning else { NSSound.beep(); return nil }
        isRunning = true
        defer { isRunning = false }

        let destination = uniqueURL(for: source, format: format)
        let model = ExportProgressModel(title: format.progressTitle)
        let work = Task { () throws -> Void in
            switch format {
            case .gif:
                try await GIFMaker.make(from: source, to: destination) { model.progress = $0 }
            case .hd1080:
                try await exportMovie(source, to: destination, preset: AVAssetExportPreset1920x1080, model: model)
            case .hd720:
                try await exportMovie(source, to: destination, preset: AVAssetExportPreset1280x720, model: model)
            }
        }
        model.onCancel = { work.cancel() }
        showProgress(model, on: screen)
        defer { hideProgress() }

        do {
            try await work.value
        } catch {
            try? FileManager.default.removeItem(at: destination)
            if !work.isCancelled {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Couldn't export the recording"
                alert.informativeText = error.localizedDescription
                NSApp.activate()
                alert.runModal()
            }
            return nil
        }

        hideProgress()
        await PreviewPresenter.shared.show(url: destination, on: screen)
        return destination
    }

    private static func exportMovie(_ source: URL, to destination: URL, preset: String,
                                    model: ExportProgressModel) async throws {
        let asset = AVURLAsset(url: source)
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw CaptureError.writerFailed("This recording can't be exported.")
        }
        session.shouldOptimizeForNetworkUse = true
        let poll = Task { @MainActor in
            while !Task.isCancelled {
                model.progress = Double(session.progress)
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
        defer { poll.cancel() }
        try await session.export(to: destination, as: .mp4)
    }

    /// "Name (720p).mp4" next to the original, or "Name (720p) 2.mp4" if that's taken.
    private static func uniqueURL(for source: URL, format: ShareFormat) -> URL {
        let folder = source.deletingLastPathComponent()
        var base = source.deletingPathExtension().lastPathComponent
        if let suffix = format.nameSuffix { base += " (\(suffix))" }
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(format.fileExtension)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(n)").appendingPathExtension(format.fileExtension)
            n += 1
        }
        return candidate
    }

    // MARK: Progress card

    private static func showProgress(_ model: ExportProgressModel, on screen: NSScreen) {
        hideProgress()
        let panel = FloatingPanel.make(ExportProgressCard(model: model), level: .floating, movable: false)
        let visible = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: visible.maxX - panel.frame.width - 16, y: visible.minY + 16))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private static func hideProgress() {
        panel?.orderOut(nil)
        panel = nil
    }
}

@MainActor
final class ExportProgressModel: ObservableObject {
    let title: String
    @Published var progress: Double = 0
    var onCancel: () -> Void = {}

    init(title: String) { self.title = title }
}

private struct ExportProgressCard: View {
    @ObservedObject var model: ExportProgressModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.title)
                    .font(.system(size: 12.5, weight: .medium))
                Spacer()
                Text("\(Int((model.progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: min(max(model.progress, 0), 1))
                .progressViewStyle(.linear)
            HStack {
                Spacer()
                Button("Cancel") { model.onCancel() }
                    .controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 272)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))
        .padding(8)
    }
}

// MARK: - GIF

/// Turns a short clip into a looping GIF. Runs off the main thread; frames are read one at a time,
/// so memory stays low however long the clip is.
enum GIFMaker {
    static let framesPerSecond = 15.0
    /// Longest side in pixels. Screen text stays readable and the file stays shareable.
    static let maxDimension: CGFloat = 720

    static func make(from source: URL, to destination: URL,
                     progress: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else {
            throw CaptureError.writerFailed("This recording has no video to turn into a GIF.")
        }
        guard seconds <= ShareFormat.gifMaxSeconds + 1 else {
            throw CaptureError.writerFailed("GIFs are for clips under a minute. Trim the recording first.")
        }
        let frameCount = max(1, Int((seconds * framesPerSecond).rounded(.down)))

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxDimension, height: maxDimension)
        let tolerance = CMTime(seconds: 0.5 / framesPerSecond, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        guard let gif = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString,
                                                        frameCount, nil) else {
            throw CaptureError.writerFailed("Couldn't create the GIF file.")
        }
        let loopForever = [kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]]
        CGImageDestinationSetProperties(gif, loopForever as CFDictionary)
        let delay = 1 / framesPerSecond
        let frameProperties = [kCGImagePropertyGIFDictionary as String: [
            kCGImagePropertyGIFDelayTime as String: delay,
            kCGImagePropertyGIFUnclampedDelayTime as String: delay,
        ]] as CFDictionary

        // The file was created for exactly `frameCount` frames; if one can't be read, repeat the last.
        var previous: CGImage?
        for index in 0..<frameCount {
            try Task.checkCancellation()
            let time = CMTime(seconds: Double(index) / framesPerSecond, preferredTimescale: 600)
            let frame = (try? await generator.image(at: time).image) ?? previous
            guard let frame else { throw CaptureError.writerFailed("Couldn't read the video.") }
            CGImageDestinationAddImage(gif, frame, frameProperties)
            previous = frame
            if index % 5 == 0 { await progress(Double(index + 1) / Double(frameCount) * 0.9) }
        }
        try Task.checkCancellation()
        guard CGImageDestinationFinalize(gif) else { throw CaptureError.writerFailed("Couldn't finish the GIF.") }
        await progress(1)
    }
}
