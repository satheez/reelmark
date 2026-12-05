// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Reelmark",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Reelmark",
            path: "Sources/Reelmark",
            linkerSettings: [
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("AVKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
