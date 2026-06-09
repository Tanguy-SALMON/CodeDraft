// swift-tools-version:5.3
import PackageDescription

let package = Package(
    name: "TreeSitterMake",
    products: [
        .library(name: "TreeSitterMake", targets: ["TreeSitterMake"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "TreeSitterMake",
            dependencies: [],
            path: ".",
            sources: [
                "src/parser.c",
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
