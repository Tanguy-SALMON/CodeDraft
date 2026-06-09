// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "Syntax",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v26),
    ],
    products: [
        .library(name: "Syntax", targets: [
            "SyntaxFormat",
            "SyntaxParsers",
        ]),
        .library(name: "SyntaxFormat", targets: ["SyntaxFormat"]),
        .library(name: "SyntaxParsers", targets: ["SyntaxParsers"]),
    ],
    dependencies: [
        .package(name: "EditorCore", path: "../EditorCore"),

        .package(url: "https://github.com/apple/swift-argument-parser", from: Version(1, 7, 0)),
        .package(url: "https://github.com/jpsim/Yams", from: Version(6, 2, 0)),
        .package(url: "https://github.com/SimplyDanny/SwiftLintPlugins", from: Version(0, 62, 0)),
        .package(url: "https://github.com/tree-sitter/swift-tree-sitter", exact: Version(0, 10, 0)),

        // Vendored tree-sitter grammar packages (local paths — no remote fetches)
        .package(name: "TreeSitterBash", path: "../Grammars/tree-sitter-bash"),
        .package(name: "TreeSitterC", path: "../Grammars/tree-sitter-c"),
        .package(name: "TreeSitterCPP", path: "../Grammars/tree-sitter-cpp"),
        .package(name: "TreeSitterCSharp", path: "../Grammars/tree-sitter-c-sharp"),
        .package(name: "TreeSitterCSS", path: "../Grammars/tree-sitter-css"),
        .package(name: "TreeSitterGo", path: "../Grammars/tree-sitter-go"),
        .package(name: "TreeSitterHTML", path: "../Grammars/tree-sitter-html"),
        .package(name: "TreeSitterJava", path: "../Grammars/tree-sitter-java"),
        .package(name: "TreeSitterJavaScript", path: "../Grammars/tree-sitter-javascript"),
        .package(name: "TreeSitterKotlin", path: "../Grammars/tree-sitter-kotlin"),
        .package(name: "TreeSitterLatex", path: "../Grammars/tree-sitter-latex"),
        .package(name: "TreeSitterLua", path: "../Grammars/tree-sitter-lua"),
        .package(name: "TreeSitterMake", path: "../Grammars/tree-sitter-make"),
        .package(name: "TreeSitterMarkdown", path: "../Grammars/tree-sitter-markdown"),
        .package(name: "TreeSitterPHP", path: "../Grammars/tree-sitter-php"),
        .package(name: "TreeSitterPython", path: "../Grammars/tree-sitter-python"),
        .package(name: "TreeSitterRuby", path: "../Grammars/tree-sitter-ruby"),
        .package(name: "TreeSitterRust", path: "../Grammars/tree-sitter-rust"),
        .package(name: "TreeSitterScala", path: "../Grammars/tree-sitter-scala"),
        .package(name: "TreeSitterSql", path: "../Grammars/tree-sitter-sql"),
        .package(name: "TreeSitterSwift", path: "../Grammars/tree-sitter-swift"),
        .package(name: "TreeSitterTypeScript", path: "../Grammars/tree-sitter-typescript"),
    ],
    targets: [
        .target(
            name: "SyntaxFormat",
            dependencies: ["EditorCore", "Yams"],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "SyntaxFormatTests",
            dependencies: ["SyntaxFormat", "EditorCore"],
            resources: [.copy("Syntaxes")]
        ),

        .target(
            name: "SyntaxParsers",
            dependencies: [
                "EditorCore",
                "SyntaxFormat",
                .product(name: "SwiftTreeSitterLayer", package: "swift-tree-sitter"),
                .product(name: "TreeSitterBash", package: "TreeSitterBash"),
                .product(name: "TreeSitterC", package: "TreeSitterC"),
                .product(name: "TreeSitterCPP", package: "TreeSitterCPP"),
                .product(name: "TreeSitterCSharp", package: "TreeSitterCSharp"),
                .product(name: "TreeSitterCSS", package: "TreeSitterCSS"),
                .product(name: "TreeSitterGo", package: "TreeSitterGo"),
                .product(name: "TreeSitterHTML", package: "TreeSitterHTML"),
                .product(name: "TreeSitterJava", package: "TreeSitterJava"),
                .product(name: "TreeSitterJavaScript", package: "TreeSitterJavaScript"),
                .product(name: "TreeSitterKotlin", package: "TreeSitterKotlin"),
                .product(name: "TreeSitterLatex", package: "TreeSitterLatex"),
                .product(name: "TreeSitterLua", package: "TreeSitterLua"),
                .product(name: "TreeSitterMake", package: "TreeSitterMake"),
                .product(name: "TreeSitterMarkdown", package: "TreeSitterMarkdown"),
                .product(name: "TreeSitterPHP", package: "TreeSitterPHP"),
                .product(name: "TreeSitterPython", package: "TreeSitterPython"),
                .product(name: "TreeSitterRuby", package: "TreeSitterRuby"),
                .product(name: "TreeSitterRust", package: "TreeSitterRust"),
                .product(name: "TreeSitterScala", package: "TreeSitterScala"),
                .product(name: "TreeSitterSql", package: "TreeSitterSql"),
                .product(name: "TreeSitterSwift", package: "TreeSitterSwift"),
                .product(name: "TreeSitterTypeScript", package: "TreeSitterTypeScript"),
            ],
            resources: [.copy("Queries")]
        ),
        .testTarget(
            name: "SyntaxParsersTests",
            dependencies: ["SyntaxParsers", "EditorCore"],
            resources: [.copy("Samples")]
        ),

        .executableTarget(
            name: "SyntaxMapBuilder",
            dependencies: [
                "SyntaxFormat",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]),

        .executableTarget(
            name: "SyntaxMigrator",
            dependencies: [
                "SyntaxFormat",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]),
    ],
    swiftLanguageModes: [.v6]
)


for target in package.targets {
    target.plugins = (target.plugins ?? []) + [
        .plugin(name: "SwiftLintBuildToolPlugin", package: "SwiftLintPlugins"),
    ]
    target.swiftSettings = (target.swiftSettings ?? []) + [
        .strictMemorySafety(),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
        .enableUpcomingFeature("InferIsolatedConformances"),
    ]
}
