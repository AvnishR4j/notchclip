// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NotchClip",
    platforms: [
        .macOS(.v26)
    ],
    targets: [
        .executableTarget(
            name: "NotchClip",
            path: "Sources/NotchClip",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
