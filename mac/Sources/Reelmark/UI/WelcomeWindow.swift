import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor
final class WelcomeWindow {
    static let shared = WelcomeWindow()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 560),
                                  styleMask: [.titled, .closable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: WelcomeView { [weak self] in self?.close() })
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        UserDefaults.standard.set(true, forKey: Keys.didShowWelcome)
        window?.close()
    }
}

private struct WelcomeView: View {
    let onDone: () -> Void
    @State private var screenGranted = Permissions.hasScreenRecording
    @State private var micStatus = Permissions.microphoneStatus
    let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 84, height: 84)
                Text("Welcome to Reelmark")
                    .font(.system(size: 22, weight: .semibold))
                Text("Record your screen from the menu bar. Allow screen recording to get started.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 36)
            .padding(.horizontal, 32)

            VStack(spacing: 10) {
                PermissionRow(
                    icon: "rectangle.dashed.badge.record", tint: .red,
                    title: "Screen Recording", detail: "Required to capture your screen.",
                    granted: screenGranted, actionTitle: "Allow"
                ) { Permissions.requestScreenRecording() }

                PermissionRow(
                    icon: "mic.fill", tint: .orange,
                    title: "Microphone", detail: "Optional. Only needed to record your voice.",
                    granted: micStatus == .authorized,
                    actionTitle: micStatus == .notDetermined ? "Allow" : "Open Settings"
                ) {
                    if micStatus == .notDetermined {
                        Task { _ = await Permissions.ensureMicrophone(); micStatus = Permissions.microphoneStatus }
                    } else {
                        Permissions.openMicrophoneSettings()
                    }
                }

                if !screenGranted {
                    HStack(spacing: 6) {
                        Image(systemName: "info.circle")
                        Text("After allowing access, quit Reelmark and open it again.")
                        Spacer(minLength: 0)
                        Button("Quit Reelmark") { NSApp.terminate(nil) }
                            .buttonStyle(.link)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 24)

            VStack(alignment: .leading, spacing: 8) {
                Text("Shortcuts")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(HotkeyAction.allCases) { action in
                    HStack {
                        Text(action.title)
                        Spacer()
                        Text(ShortcutStore.shortcut(for: action)?.display ?? "None")
                            .font(.system(.callout, design: .rounded).weight(.medium))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .font(.callout)
                }
            }
            .padding(.horizontal, 32)
            .padding(.top, 22)

            Spacer(minLength: 20)

            Button(action: onDone) {
                Text(screenGranted ? "Get Started" : "Later")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .padding(.horizontal, 32)
            .padding(.bottom, 28)
        }
        .frame(width: 460, height: 560)
        .onReceive(refresh) { _ in
            screenGranted = Permissions.hasScreenRecording
            micStatus = Permissions.microphoneStatus
        }
    }
}

private struct PermissionRow: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                Button(actionTitle, action: action)
            }
        }
        .padding(12)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
