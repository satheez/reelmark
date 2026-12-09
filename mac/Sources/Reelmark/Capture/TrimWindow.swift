@preconcurrency import AVFoundation
import AVKit
import AppKit

/// Trims the start and end of a recording with the same handles QuickTime Player uses.
/// The video is copied, not re-encoded, so saving takes a moment even for long recordings.
@MainActor
enum TrimWindow {
    private static var current: NSWindow?

    /// Returns true if the file was trimmed and replaced.
    static func run(url: URL) async -> Bool {
        current?.close()

        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)

        let playerView = AVPlayerView()
        playerView.player = player
        playerView.controlsStyle = .inline
        playerView.showsFullScreenToggleButton = false

        // Size the window to the video, within a comfortable maximum.
        let videoSize = (try? await asset.loadTracks(withMediaType: .video).first?.load(.naturalSize))
            ?? CGSize(width: 1280, height: 720)
        let scale = min(900 / max(videoSize.width, 1), 560 / max(videoSize.height, 1), 1)
        let contentSize = NSSize(width: max(560, videoSize.width * scale), height: max(320, videoSize.height * scale))

        // No close button: the trim bar's Trim and Cancel buttons are the way out.
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: contentSize),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Trim “\(url.deletingPathExtension().lastPathComponent)”"
        window.isReleasedWhenClosed = false
        window.contentView = playerView
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        current = window

        defer {
            player.replaceCurrentItem(with: nil)
            window.close()
            current = nil
        }

        // Trimming can start once the player has loaded the file.
        for _ in 0..<50 where !playerView.canBeginTrimming {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard playerView.canBeginTrimming else { return false }

        let confirmed = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            playerView.beginTrimming { result in
                cont.resume(returning: result == .okButton)
            }
        }
        guard confirmed else { return false }

        let duration = (try? await asset.load(.duration)) ?? .zero
        let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
        let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : duration
        let range = CMTimeRange(start: start, end: end)
        guard range.duration > .zero, range.duration < duration else { return false }

        window.title = "Saving…"
        do {
            try await export(asset: asset, range: range, replacing: url)
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "The recording couldn't be trimmed"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return false
        }
    }

    private static func export(asset: AVURLAsset, range: CMTimeRange, replacing url: URL) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
            throw CaptureError.writerFailed("This file can't be trimmed.")
        }
        session.timeRange = range
        let fileType: AVFileType = url.pathExtension.lowercased() == "mov" ? .mov : .mp4
        let tempURL = url.deletingLastPathComponent()
            .appendingPathComponent(".reelmark-trim-\(UUID().uuidString).\(url.pathExtension)")
        do {
            try await session.export(to: tempURL, as: fileType)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: tempURL)
        } catch {
            try? FileManager.default.removeItem(at: tempURL)
            throw error
        }
    }
}
