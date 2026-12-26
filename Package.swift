// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BackgroundLock",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "BackgroundLock", resources: [.process("Resources")]),
        .testTarget(name: "BackgroundLockTests", dependencies: ["BackgroundLock"])
    ],
    swiftLanguageModes: [.v5]
)
