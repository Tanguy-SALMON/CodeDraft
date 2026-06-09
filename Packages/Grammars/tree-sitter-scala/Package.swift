// swift-tools-version:5.3
import PackageDescription

let package = Package(
    name: "TreeSitterScala",
    products: [
        .library(name: "TreeSitterScala", targets: ["TreeSitterScala"]),
    ],
    dependencies: [],
    targets: [
        .target(
            name: "TreeSitterScala",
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
