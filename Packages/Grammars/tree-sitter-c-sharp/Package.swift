// swift-tools-version:5.3
import PackageDescription

let package = Package(
    name: "TreeSitterCSharp",
    products: [
        .library(name: "TreeSitterCSharp", targets: ["TreeSitterCSharp"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "TreeSitterCSharp",
            dependencies: [],
            path: ".",
            sources: [
                "src/parser.c",
                "src/scanner.c",
            ],
            resources: [
                .copy("queries")
            ],
            publicHeadersPath: "bindings/swift",
            cSettings: [.headerSearchPath("src")]
        ),
    ],
    cLanguageStandard: .c11
)
