/// HighlightKit — incremental lexer-based syntax highlighter for macOS text editors.
///
/// Architecture:
///   HighlightController  (public API, owns mode/theme decisions)
///       └── HighlightEngine  (actor, owns lexing state and span cache)
///               └── Highlighter protocol  (seam for future tree-sitter backend)
///                       ├── SwiftLexer
///                       ├── JsonLexer
///                       ├── CLexer
///                       └── GenericLexer
///
/// See Lexer.swift for the tree-sitter seam documentation.
public enum HighlightKit {}
