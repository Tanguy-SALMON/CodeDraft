import Foundation

/// Bridge so the app-level Runner command can run an *untitled scratch*: the window
/// controller (in AppShell) conforms and, on demand, archives the scratch to a draft
/// (detecting its language), adopts that draft as the backing file, and returns its URL.
///
/// This keeps the module boundary intact — `RunnerFeature` (Features) never references
/// `EditorWindowController` (AppShell); it only sees this protocol via the key window's
/// `windowController`.
@MainActor
public protocol ScratchRunProviding: AnyObject {
    /// A runnable file URL for the front document. For a file/draft-backed document this is
    /// its URL; for an untitled scratch with content it saves a draft first and returns it.
    /// Returns `nil` when there is nothing runnable.
    func runnableURL() async -> URL?
}
