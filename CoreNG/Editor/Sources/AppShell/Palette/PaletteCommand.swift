import Foundation
import HostKit

@MainActor
struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    var subtitle: String? = nil
    var keywords: [String] = []
    let action: @MainActor () -> Void
}

extension PaletteCommand {
    init(_ cmd: HostKit.Command) {
        id = cmd.id
        title = cmd.title
        subtitle = cmd.subtitle
        keywords = []
        action = cmd.run
    }
}
