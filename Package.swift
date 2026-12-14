// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PromptBack",
    platforms: [.macOS("15.0")], // Kokoro on CoreML needs macOS 15
    products: [
        .executable(name: "PromptBack", targets: ["PromptBack"]),
    ],
    targets: [
        // Pure logic with no UI: text cleanup, sentence splitting, hook payloads, session rules.
        .target(name: "PromptBackCore"),
        // Kokoro text-to-speech on CoreML, adapted from soniqo/speech-swift (Apache 2.0). See its NOTICE.md.
        .target(name: "KokoroCoreML", exclude: ["LICENSE-speech-swift", "NOTICE.md"]),
        // The menu-bar app.
        .executableTarget(name: "PromptBack", dependencies: ["PromptBackCore", "KokoroCoreML"]),
        // Benchmarks native Kokoro and writes a WAV: swift run -c release kokoro-bench <model dir> <voice> <out.wav>
        .executableTarget(name: "kokoro-bench", dependencies: ["KokoroCoreML", "PromptBackCore"]),
        // Assertion-based checks for PromptBackCore. Runs without Xcode (XCTest needs full Xcode).
        .executableTarget(name: "promptback-selftest", dependencies: ["PromptBackCore"]),
    ]
)
