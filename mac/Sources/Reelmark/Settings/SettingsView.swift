import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, capture, video, audio, camera, output, shortcuts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .capture: "Capture"
        case .video: "Video"
        case .audio: "Audio"
        case .camera: "Camera"
        case .output: "Output"
        case .shortcuts: "Shortcuts"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape.fill"
        case .capture: "viewfinder"
        case .video: "video.fill"
        case .audio: "waveform"
        case .camera: "person.crop.circle.fill"
        case .output: "folder.fill"
        case .shortcuts: "keyboard.fill"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .capture: .red
        case .video: .blue
        case .audio: .orange
        case .camera: .green
        case .output: .teal
        case .shortcuts: .indigo
        }
    }
}

struct SettingsView: View {
    /// The section shown when Settings opens. The README screenshots start on Video.
    static var startSection: SettingsSection = .general
    @State private var section: SettingsSection? = SettingsView.startSection

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $section) { item in
                Label {
                    Text(item.title)
                } icon: {
                    SettingsIcon(symbol: item.icon, tint: item.tint)
                }
                .tag(item)
            }
            .navigationSplitViewColumnWidth(190)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail(for: section ?? .general)
                .navigationTitle((section ?? .general).title)
        }
        .frame(width: 720, height: 520)
        .onAppear { NSApp.activate() }
    }

    @ViewBuilder
    private func detail(for section: SettingsSection) -> some View {
        switch section {
        case .general: GeneralPane()
        case .capture: CapturePane()
        case .video: VideoPane()
        case .audio: AudioPane()
        case .camera: CameraPane()
        case .output: OutputPane()
        case .shortcuts: ShortcutsPane()
        }
    }
}

struct SettingsIcon: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
