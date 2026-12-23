// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClipVoice",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ClipVoiceCore", targets: ["ClipVoiceCore"]),
        .executable(name: "ClipVoice", targets: ["ClipVoice"]),
    ],
    targets: [
        // Shared models/protocols (Core), clipboard history (History), command parser (Commands).
        .target(name: "ClipVoiceCore", path: "Sources/ClipVoiceCore"),
        // Everything that talks to the screen, keyboard, microphone or shows windows.
        .executableTarget(name: "ClipVoice", dependencies: ["ClipVoiceCore"], path: "Sources/ClipVoice"),
        .testTarget(name: "ClipVoiceCoreTests", dependencies: ["ClipVoiceCore"], path: "Tests/ClipVoiceCoreTests"),
    ],
    swiftLanguageModes: [.v5]
)
