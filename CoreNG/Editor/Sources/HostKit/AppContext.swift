import Foundation
import BufferKit
import EditKit
import SearchKit

public struct AppContext: Sendable {
    public let commands: CommandRegistry
    public let openRouter: OpenRouter
    public let theme: ThemeProvider
    public let status: StatusContributions

    public init(commands: CommandRegistry, openRouter: OpenRouter, theme: ThemeProvider, status: StatusContributions) {
        self.commands = commands
        self.openRouter = openRouter
        self.theme = theme
        self.status = status
    }

    @MainActor
    public func makeDocumentContext(buffer: DocumentBuffer, editor: Editor, search: SearchEngine,
                                    originalData: Data? = nil) -> DocumentContext {
        DocumentContext(buffer: buffer, editor: editor, search: search,
                        surfaces: WindowSurfaces(), originalData: originalData)
    }
}
