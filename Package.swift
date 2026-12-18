// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NotchClip",
    platforms: [
        .macOS("15.4") // the paste-permission API needs 15.4
    ],
    targets: [
        // Pure logic with no UI, so it can be unit tested.
        .target(
            name: "NotchClipCore",
            path: "Sources/NotchClipCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "NotchClip",
            dependencies: ["NotchClipCore"],
            path: "Sources/NotchClip",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "NotchClipCoreTests",
            dependencies: ["NotchClipCore"],
            path: "Tests/NotchClipCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
