// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PromptBack",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "PromptBack", targets: ["PromptBack"]),
    ],
    targets: [
        // Pure logic with no UI: text cleanup, sentence splitting, hook payloads, session rules.
        .target(name: "PromptBackCore"),
        // The menu-bar app.
        .executableTarget(name: "PromptBack", dependencies: ["PromptBackCore"]),
        // Assertion-based checks for PromptBackCore. Runs without Xcode (XCTest needs full Xcode).
        .executableTarget(name: "promptback-selftest", dependencies: ["PromptBackCore"]),
    ]
)
