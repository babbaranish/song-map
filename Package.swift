// swift-tools-version: 6.0
import PackageDescription

let v5: [SwiftSetting] = [.swiftLanguageMode(.v5)]
let package = Package(
    name: "SongMap",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "SongMapCore", swiftSettings: v5),
        .executableTarget(name: "SongMap", dependencies: ["SongMapCore"], swiftSettings: v5),
        .executableTarget(name: "check", dependencies: ["SongMapCore"], swiftSettings: v5),
    ]
)
