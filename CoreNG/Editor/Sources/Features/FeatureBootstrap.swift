import Foundation
import HostKit

/// Lightweight, current snapshot of a document window's identity, handed to features
/// at wire time. Features live *below* AppShell and cannot see `EditorWindowController`,
/// so AppShell injects this via a closure that is re-read on demand (always current).
public struct FeatureDocumentInfo: Sendable {
    public var url: URL?
    public var displayName: String?
    public init(url: URL?, displayName: String?) {
        self.url = url
        self.displayName = displayName
    }
    /// `true` when the document is an unsaved scratch (no file on disk yet).
    public var isUntitledScratch: Bool { url == nil }
}

/// App-level capabilities a feature may need that only AppShell can provide
/// (opening files, etc.). Injected once at launch so features never reach up into AppShell.
public struct FeatureServices: Sendable {
    /// Open a file URL through the app's standard open pipeline (interceptors still run).
    public var openURL: @MainActor @Sendable (URL) -> Void

    /// Show a RunnerHUD toast in the key window. AppShell fills this with a closure that
    /// calls `RunnerHUD.show(in: NSApp.keyWindow?.contentView, ...)`. Features that operate
    /// at app level (e.g. RunnerFeature) use this instead of reaching into AppShell directly.
    /// Parameters: (sfSymbolName, message). No-op when no key window is available.
    public var showHUDInKeyWindow: @MainActor @Sendable (String, String) -> Void

    public init(
        openURL: @escaping @MainActor @Sendable (URL) -> Void,
        showHUDInKeyWindow: @escaping @MainActor @Sendable (String, String) -> Void = { _, _ in }
    ) {
        self.openURL = openURL
        self.showHUDInKeyWindow = showHUDInKeyWindow
    }
}

/// The contract each ported feature implements. Both hooks are optional — a feature
/// overrides only the seams it uses.
@MainActor public protocol AppFeature {
    /// Wire app-wide seams once at launch: commands, open interceptors, status items.
    func registerApp(_ app: AppContext, services: FeatureServices)
    /// Wire per-document seams when a document window is built: lifecycle, text changes,
    /// decorations, surfaces. `info` is re-read on demand and is always current.
    func wireDocument(_ ctx: DocumentContext, info: @escaping @MainActor () -> FeatureDocumentInfo)
}

public extension AppFeature {
    func registerApp(_ app: AppContext, services: FeatureServices) {}
    func wireDocument(_ ctx: DocumentContext, info: @escaping @MainActor () -> FeatureDocumentInfo) {}
}

/// The single registration entry point. AppShell calls `registerAll` once at launch and
/// `wireDocument` per window. Adding a feature means appending one line to `makeFeatures()` —
/// AppShell is never edited again.
@MainActor public enum FeatureBootstrap {

    private static var features: [AppFeature] = []

    /// Build the feature set. This is the *only* place the roster lives.
    private static func makeFeatures(_ services: FeatureServices) -> [AppFeature] {
        [
            DraftsFeature(store: .shared),
            DraftSearchFeature(store: .shared, services: services),
            // Wave 1
            FavoritesFeature(),
            ExtractionFeature(),
            // ChatFeature(),  // AI Chat parked for now — re-enable once the core feels solid.
            RunnerFeature(),
            PasteToDraftFeature(),
            SnippetsFeature(),
            SemanticFeature(),
            // Wave 2
            ThemesFeature(),
            ReformatFeature(),
            // Wave 3
            ChangeMarkersFeature(),
            CommentingFeature(),
            LineOpsFeature(),
            FindFeature(),
            FindMultiFeature(),
            FindResultsFeature(),
            GoToLineFeature(),
            MinimapFeature(),
            EditorGridFeature(),
            HexImageFeature(),
            MarkdownReadFeature(),
            SurroundSelectionFeature(),
        ]
    }

    /// Called once from `AppDelegate` after `AppContext` is built.
    public static func registerAll(_ app: AppContext, services: FeatureServices) {
        features = makeFeatures(services)
        for feature in features {
            feature.registerApp(app, services: services)
        }
    }

    /// Called per document window from `EditorWindowController` once its `DocumentContext` exists.
    public static func wireDocument(_ ctx: DocumentContext,
                                    info: @escaping @MainActor () -> FeatureDocumentInfo) {
        for feature in features {
            feature.wireDocument(ctx, info: info)
        }
    }
}
