// swift-tools-version: 6.1
import PackageDescription

// All module targets are declared up front so feature agents only add files inside
// their own Sources/<Module> directory — never editing this manifest (conflict-free
// parallel execution). Dependency edges mirror PRPs/PRP-00 §4.
//
// Language mode v5 is a deliberate, documented bootstrap choice: it keeps the build
// green across ~8 modules authored by separate agents. Hardening to Swift 6 strict
// concurrency (the doctrine target) is tracked as follow-up.
let package = Package(
    name: "Editor",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TextCore", targets: ["AppShell"]),
        .executable(name: "Bench", targets: ["Bench"]),
        .library(name: "BufferKit", targets: ["BufferKit"]),
        .library(name: "EditKit", targets: ["EditKit"]),
        .library(name: "FileKit", targets: ["FileKit"]),
        .library(name: "RenderKit", targets: ["RenderKit"]),
        .library(name: "HighlightKit", targets: ["HighlightKit"]),
        .library(name: "SearchKit", targets: ["SearchKit"]),
        .library(name: "ProfileKit", targets: ["ProfileKit"]),
        .library(name: "HostKit", targets: ["HostKit"]),
        .library(name: "Features", targets: ["Features"]),
        .library(name: "BenchKit", targets: ["BenchKit"]),
    ],
    targets: [
        .target(name: "BufferKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "EditKit", dependencies: ["BufferKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "FileKit", dependencies: ["BufferKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "HighlightKit", dependencies: ["BufferKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "RenderKit", dependencies: ["BufferKit", "EditKit", "HighlightKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "SearchKit", dependencies: ["BufferKit", "EditKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "ProfileKit", dependencies: ["BufferKit", "EditKit", "FileKit", "RenderKit", "HighlightKit", "SearchKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "HostKit", dependencies: ["BufferKit", "EditKit", "FileKit", "RenderKit", "HighlightKit", "SearchKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        // All ported CodeDraft features live here (one folder each). Depends on the full
        // engine surface via HostKit so feature agents never edit this manifest.
        .target(name: "Features", dependencies: ["HostKit", "BufferKit", "EditKit", "FileKit", "RenderKit", "HighlightKit", "SearchKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "AppShell", dependencies: ["BufferKit", "EditKit", "FileKit", "RenderKit", "HighlightKit", "SearchKit", "ProfileKit", "HostKit", "Features"], resources: [.copy("Resources/Fonts")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "BenchKit", dependencies: ["BufferKit", "FileKit", "RenderKit", "ProfileKit", "HighlightKit", "EditKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Bench", dependencies: ["BufferKit", "BenchKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "BufferKitTests", dependencies: ["BufferKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "EditKitTests", dependencies: ["EditKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "FileKitTests", dependencies: ["FileKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "RenderKitTests", dependencies: ["RenderKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "HighlightKitTests", dependencies: ["HighlightKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SearchKitTests", dependencies: ["SearchKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ProfileKitTests", dependencies: ["ProfileKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "HostKitTests", dependencies: ["HostKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "FeaturesTests", dependencies: ["Features"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AppShellTests", dependencies: ["BufferKit", "EditKit", "FileKit", "RenderKit", "HighlightKit", "SearchKit", "ProfileKit", "HostKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "BenchTests", dependencies: ["BenchKit", "BufferKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
