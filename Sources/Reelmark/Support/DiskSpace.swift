import AppKit

/// Free-space checks for the folder recordings are saved to.
enum DiskSpace {
    /// Below this, a recording won't start.
    static let refuseBelow: Int64 = 300_000_000
    /// Below this during a recording, Reelmark stops and saves what it has.
    static let stopBelow: Int64 = 200_000_000
    /// Ask before starting if the free space would last less than this, at the current settings.
    static let warnBelowMinutes = 10

    /// Free space on the volume holding `folder`, in bytes.
    static func available(at folder: URL) -> Int64? {
        // The folder may not exist yet; measure the nearest folder that does.
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    static func volumeName(at folder: URL) -> String {
        var url = folder
        while !FileManager.default.fileExists(atPath: url.path), url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
        }
        return (try? url.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? "the disk"
    }

    static var isCriticallyLow: Bool {
        guard let free = available(at: Prefs.saveFolder) else { return false }
        return free < stopBelow
    }

    /// Returns true if a recording may start. Warns, or refuses, when space is low.
    @MainActor
    static func confirmEnoughToStart() -> Bool {
        let folder = Prefs.saveFolder
        guard let free = available(at: folder) else { return true }
        let freeText = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        let volume = volumeName(at: folder)

        if free < refuseBelow {
            let alert = NSAlert()
            alert.alertStyle = .critical
            alert.messageText = "Not enough disk space"
            alert.informativeText = "Only \(freeText) is free on “\(volume)”. Free up some space, or choose another folder in Settings → Output."
            NSApp.activate()
            alert.runModal()
            return false
        }

        // Full-screen bitrate is the worst case; still screens use far less.
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let plan = EncodingPlan(sourcePoints: screen.frame.size, scale: screen.backingScaleFactor)
        let bytesPerSecond = Double(plan.bitrate + 192_000) / 8
        let minutes = Int(Double(free - stopBelow) / bytesPerSecond / 60)
        guard minutes < warnBelowMinutes else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Disk space is low"
        alert.informativeText = "\(freeText) is free on “\(volume)”, which may only last about \(max(minutes, 1)) minutes at your current settings. Reelmark stops and saves the recording if space runs out."
        alert.addButton(withTitle: "Record Anyway")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
