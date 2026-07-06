import Foundation
import HostKit
import EditKit
import BufferKit
import HighlightKit

// MARK: - CommentingFeature (toggle line-comment, ported from v1's EditorTextView+Commenting)
//
// GLUE seams bound:
// - `registerApp`:  registers Command `edit.toggleComment` (⌘/, matching v1's storyboard key
//   equivalent) — dispatched by the shared `CommandKeyDispatcher`, no bespoke event monitor needed.
// - `wireDocument`: stores `ctx` + the document-info closure per window so the command can reach
//   the buffer, the language (for the comment token) and the front window's current selection.
//
// Selection seam used: `ctx.surfaces.editorSelectionOrCaretByteRange` (added alongside the
// existing `editorSelectedByteRange` in `HostKit/Surfaces.swift` / wired in
// `EditorWindowController.swift`) — unlike the find-bar's seam it never returns `nil` for a bare
// caret, which is v1's primary use case (toggle the current line with no selection at all).
//
// Edit-with-provenance API used: `ctx.editor.applyEdit(_:provenance:undoName:emittingTo:)`
// (`HostKit/TextChange.swift`), the same seam Reformat uses — one undo step, `.programmatic`
// provenance, broadcast via `ctx.changes` so the rich text view writes the result back in one go.
//
// v1 parity notes (see `EditorTextView+Commenting.swift` / `String+Commenting.swift`):
// - Only inline (line) commenting is ported, not block-comment wrap — out of scope per PRP.
// - Toggle direction matches `canUncomment(partly: false)`: uncomment only when EVERY non-blank
//   covered line is already prefixed; otherwise every covered line (blank or not) gets a fresh
//   prefix inserted — including lines that already had one, if the selection was only partially
//   commented. That double-prefixing on partial selections is v1's real behavior, not a bug here.
// - Default insertion point is the absolute line start (v1's `.line` location, i.e.
//   `commentsOutAfterIndent == false`, its shipped default) — before any existing indentation.
// - `appendsCommentSpacer` (a single space after the token) defaults to `true` in v1; CoreNG has
//   no settings pane wired for this yet, so it is hardcoded to `true` here.

#if canImport(AppKit)
import AppKit

@MainActor
public final class CommentingFeature: AppFeature {

    private var controllers: [(key: ObjectIdentifier, ctrl: CommentingController)] = []

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "edit.toggleComment",
                title: "Toggle Comment",
                subtitle: "⌘/ — Comment or uncomment the current line(s)",
                symbolName: "text.quote",
                shortcut: KeyShortcut(
                    key: "/",
                    modifiers: Int(NSEvent.ModifierFlags.command.rawValue)
                ),
                run: { [weak self] in self?.frontController()?.toggle() }
            )
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let key = ObjectIdentifier(ctx.buffer)
        let ctrl = CommentingController(ctx: ctx, info: info)
        controllers.append((key, ctrl))

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers.removeAll { $0.key == key }
                    }
                }
            }
        }
    }

    /// Newest controller attached to the key window; falls back to the newest overall so a
    /// shortcut fired before any window has become key yet still lands somewhere sensible.
    private func frontController() -> CommentingController? { controllers.frontController() }
}

// MARK: - CommentingController

@MainActor
final class CommentingController {
    private let ctx: DocumentContext
    private let info: @MainActor () -> FeatureDocumentInfo

    init(ctx: DocumentContext, info: @escaping @MainActor () -> FeatureDocumentInfo) {
        self.ctx = ctx
        self.info = info
    }

    var hostWindow: NSWindow? { ctx.surfaces.overlayContainerView?()?.window }

    func toggle() {
        guard let selection = ctx.surfaces.editorSelectionOrCaretByteRange?() else {
            ctx.surfaces.showHUD?("text.quote", "Toggle Comment isn't available in this view.")
            return
        }
        guard let token = CommentingEngine.lineCommentToken(for: info().url) else {
            ctx.surfaces.showHUD?("text.quote", "No line-comment syntax for this file.")
            return
        }

        Task(priority: .userInitiated) { [weak self] in
            await self?.apply(selection: selection, token: token)
        }
    }

    private func apply(selection: Range<Int>, token: String) async {
        // Capture the buffer revision before reading `source`; the apply below is gated on it,
        // so if an edit lands between this read and the apply, `source` (and the whole-buffer
        // range built from it) can't be spliced into shifted content — the op aborts instead.
        let rev = await ctx.buffer.revision
        let byteLen = await ctx.buffer.byteLength
        guard byteLen > 0 else { return }

        let source: [UInt8]
        do {
            source = try await ctx.buffer.read(byteRange: 0 ..< byteLen)
        } catch {
            return
        }

        guard let result = CommentingEngine.toggleLineComment(
            source: source,
            selection: selection,
            token: Array(token.utf8),
            appendsSpacer: true
        ), result != source else { return }

        let edit = EditCommand(
            range: 0 ..< source.count,
            removedBytes: source,
            insertedBytes: result,
            timestamp: ContinuousClock.now
        )

        do {
            try await ctx.editor.applyEdit(
                [edit],
                provenance: .programmatic(tag: "toggleComment"),
                undoName: "Toggle Comment",
                ifRevision: rev,
                emittingTo: ctx.changes
            )
        } catch BufferError.staleRevision {
            // Buffer changed under us between the read and the apply — drop the op; user can retry.
        } catch is EditSessionError {
            ctx.surfaces.showHUD?("lock.fill", "File is locked")
        } catch {
            // Non-fatal.
        }
    }
}

#else
@MainActor
public final class CommentingFeature: AppFeature {
    public init() {}
}
#endif

// MARK: - CommentingEngine (pure, testable byte-level toggle)

enum CommentingEngine {

    /// Resolves the current document's line-comment token the same way sibling features resolve
    /// language (Reformat, Minimap, DraftSearch): from the represented file's name/extension via
    /// `HighlightKit.Language`. Returns `nil` for untitled scratches or languages with no line
    /// comment (e.g. JSON, CSS, HTML/XML, Markdown, plain text) — matching v1, which likewise
    /// no-ops when a syntax defines no comment delimiters.
    static func lineCommentToken(for url: URL?) -> String? {
        guard let url else { return nil }
        guard let language = Language.forFileName(url.lastPathComponent) ?? Language.forExtension(url.pathExtension) else {
            return nil
        }
        return lineCommentTokensByLanguage[language.name]
    }

    /// Toggles a line-comment prefix across every line the `selection` byte range touches.
    ///
    /// - Parameters:
    ///   - source: The full document, as UTF-8 bytes.
    ///   - selection: The byte range to act on — may be zero-length (a bare caret).
    ///   - token: The line-comment token's UTF-8 bytes (e.g. `"//"`).
    ///   - appendsSpacer: Whether a single space follows the token when inserting, and is
    ///     consumed along with it when removing.
    /// - Returns: The whole new document, or `nil` when `token` is empty.
    static func toggleLineComment(source: [UInt8], selection: Range<Int>, token: [UInt8], appendsSpacer: Bool) -> [UInt8]? {
        guard !token.isEmpty else { return nil }

        let count = source.count
        let lo = max(0, min(selection.lowerBound, count))
        let hi = max(lo, min(selection.upperBound, count))

        let regionStart = lineStart(of: lo, in: source)
        let lastByteTouched = hi > lo ? hi - 1 : lo
        let regionEndLineStart = lineStart(of: min(lastByteTouched, max(count - 1, 0)), in: source)
        let regionEnd = lineEnd(afterLineStart: regionEndLineStart, in: source)

        var lineRanges: [Range<Int>] = []
        var cursor = regionStart
        while cursor < regionEnd {
            let end = lineEnd(afterLineStart: cursor, in: source)
            lineRanges.append(cursor ..< end)
            cursor = end
        }
        if lineRanges.isEmpty {
            lineRanges = [regionStart ..< regionEnd]
        }

        let infos = lineRanges.map { LineInfo(range: $0, source: source, token: token, appendsSpacer: appendsSpacer) }
        let nonBlank = infos.filter { !$0.isBlank }
        let shouldUncomment = !nonBlank.isEmpty && nonBlank.allSatisfy { $0.tokenMatch != nil }

        var result: [UInt8] = []
        result.reserveCapacity(count + token.count * infos.count)
        result.append(contentsOf: source[0 ..< regionStart])

        let spacer: [UInt8] = appendsSpacer ? [0x20] : []
        for info in infos {
            if shouldUncomment {
                if let match = info.tokenMatch {
                    result.append(contentsOf: source[info.range.lowerBound ..< match.lowerBound])
                    result.append(contentsOf: source[match.upperBound ..< info.range.upperBound])
                } else {
                    result.append(contentsOf: source[info.range])
                }
            } else {
                result.append(contentsOf: token)
                result.append(contentsOf: spacer)
                result.append(contentsOf: source[info.range])
            }
        }
        result.append(contentsOf: source[regionEnd...])

        return result
    }

    // MARK: Private helpers

    private struct LineInfo {
        let range: Range<Int>
        let isBlank: Bool
        /// Byte range of the token (+ its trailing spacer, if present) when this line already
        /// starts with `token` after its leading tabs/spaces — `nil` otherwise.
        let tokenMatch: Range<Int>?

        init(range: Range<Int>, source: [UInt8], token: [UInt8], appendsSpacer: Bool) {
            self.range = range

            var contentEnd = range.upperBound
            if contentEnd > range.lowerBound, source[contentEnd - 1] == 0x0A {
                contentEnd -= 1
                if contentEnd > range.lowerBound, source[contentEnd - 1] == 0x0D { contentEnd -= 1 }
            } else if contentEnd > range.lowerBound, source[contentEnd - 1] == 0x0D {
                contentEnd -= 1
            }

            var wsEnd = range.lowerBound
            while wsEnd < contentEnd, source[wsEnd] == 0x20 || source[wsEnd] == 0x09 { wsEnd += 1 }

            self.isBlank = wsEnd == contentEnd

            if !isBlank, contentEnd - wsEnd >= token.count, Array(source[wsEnd ..< wsEnd + token.count]) == token {
                var matchEnd = wsEnd + token.count
                if appendsSpacer, matchEnd < contentEnd, source[matchEnd] == 0x20 { matchEnd += 1 }
                self.tokenMatch = wsEnd ..< matchEnd
            } else {
                self.tokenMatch = nil
            }
        }
    }

    /// Byte index of the start of the line containing `index` (scans back to the byte after the
    /// nearest preceding `\n`, or 0). LF-based — CRLF is handled when trimming line content, a
    /// lone CR (classic Mac line endings) is not treated as its own terminator.
    private static func lineStart(of index: Int, in source: [UInt8]) -> Int {
        var i = index
        while i > 0, source[i - 1] != 0x0A { i -= 1 }
        return i
    }

    /// Byte index just past the end of the line starting at `start`, including its `\n` when present.
    private static func lineEnd(afterLineStart start: Int, in source: [UInt8]) -> Int {
        var i = start
        let n = source.count
        while i < n, source[i] != 0x0A { i += 1 }
        if i < n { i += 1 }
        return i
    }

    /// Line-comment token per `HighlightKit.Language.name`. Languages without an entry (JSON,
    /// HTML/XML, CSS family, Markdown, plain text, OCaml, reStructuredText, …) have no supported
    /// line-comment syntax here — matching v1's behavior when a syntax defines no delimiters.
    private static let lineCommentTokensByLanguage: [String: String] = [
        // `//` family
        "Swift": "//", "C": "//", "C++": "//", "Objective-C": "//",
        "JavaScript": "//", "TypeScript": "//", "Go": "//", "Rust": "//",
        "Java": "//", "Kotlin": "//", "C#": "//", "PHP": "//", "Scala": "//",
        "Dart": "//", "Groovy": "//", "Solidity": "//", "Zig": "//",
        "GLSL": "//", "HLSL": "//", "Metal": "//", "Proto": "//",
        "D": "//", "Haxe": "//", "Vala": "//", "Arduino": "//", "QML": "//",
        "Prisma": "//", "Jsonnet": "//", "CUE": "//", "Verilog": "//",
        "Pascal": "//", "F#": "//", "Bicep": "//",

        // `#` family
        "Python": "#", "Ruby": "#", "Shell Script": "#", "YAML": "#",
        "TOML": "#", "INI": "#", "Terraform": "#", "Config": "#",
        "Perl": "#", "R": "#", "GraphQL": "#", "Elixir": "#", "Nix": "#",
        "PowerShell": "#", "Nushell": "#", "CMake": "#", "Makefile": "#",
        "Julia": "#", "Nim": "#", "Crystal": "#", "Tcl": "#",

        // `--` family
        "SQL": "--", "Lua": "--", "Haskell": "--", "Ada": "--", "Dhall": "--",
        "VHDL": "--", "AppleScript": "--", "Elm": "--",

        // `;` family
        "Lisp": ";", "Scheme": ";", "Racket": ";", "Clojure": ";", "Assembly": ";",

        // one-off tokens
        "Erlang": "%", "LaTeX": "%", "Fortran": "!", "Vim Script": "\"",
        "Batch": "REM",
    ]
}
