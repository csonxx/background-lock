// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "BackgroundLock",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    targets: [
        // Sparkle's official SwiftPM distribution. Keep the release and checksum paired.
        .binaryTarget(name: "Sparkle",
                      url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.1/Sparkle-for-Swift-Package-Manager.zip",
                      checksum: "a2117a9371eae8058cee212525e16c0613b553ab068e66e70642e3b0a3ef9628"),
        .executableTarget(name: "BackgroundLock", dependencies: ["Sparkle"],
                          resources: [.process("Resources")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "BackgroundLockTests", dependencies: ["BackgroundLock"])
    ],
    swiftLanguageModes: [.v5]
)
