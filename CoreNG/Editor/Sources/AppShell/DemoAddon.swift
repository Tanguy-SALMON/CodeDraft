import AppKit
import SwiftUI
import HostKit
import HighlightKit

// DemoAddon — activated when EDITOR_DEMO_ADDON=1 is set in the environment.
// Uses HostKit PUBLIC API only; the editor core modules are never touched directly.
@MainActor
enum DemoAddon {
    static func bootstrapIfEnabled(appContext: AppContext, openCoordinator: OpenCoordinator) {
        guard ProcessInfo.processInfo.environment["EDITOR_DEMO_ADDON"] == "1" else { return }
        registerCommand(appContext: appContext)
        addOpenInterceptor(appContext: appContext)
        observeOpenCoordinator(openCoordinator: openCoordinator, appContext: appContext)
    }

    // 1. Register a demo command that appears in the menu and palette
    private static func registerCommand(appContext: AppContext) {
        appContext.commands.register([
            Command(
                id: "demo.hello",
                title: "Demo: Hello World",
                subtitle: "Registered by DemoAddon",
                symbolName: "sparkles",
                run: {
                    let alert = NSAlert()
                    alert.messageText = "DemoAddon says hello!"
                    alert.informativeText = "This command was registered via HostKit.CommandRegistry."
                    alert.runModal()
                }
            )
        ])
        // Contribute a status chip to the status strip
        appContext.status.contribute(chip: StatusStripChip(
            id: "demo.chip",
            label: "Demo",
            symbolName: "sparkles"
        ))
    }

    // 2. Register an OpenInterceptor for *.demo files
    private static func addOpenInterceptor(appContext: AppContext) {
        appContext.openRouter.add(DemoInterceptor())
    }

    // 3. Observe new document windows via notification — hook called from buildUI
    private static func observeOpenCoordinator(openCoordinator: OpenCoordinator, appContext: AppContext) {
        // Wire is called per-window from EditorWindowController.buildUI when addon is active
        // (no separate polling needed — see wireDocument called from EWC)
        _ = openCoordinator // retained
    }

    // Called from EditorWindowController.buildUI when the demo addon is active
    static func wireDocument(ctx: DocumentContext, wc: EditorWindowController) {
        // Observe lifecycle events
        Task {
            for await event in ctx.lifecycle.events {
                print("[DemoAddon] lifecycle: \(event) for \(wc.fileURL?.lastPathComponent ?? "Untitled")")
            }
        }

        // Observe text changes with provenance
        Task {
            for await changes in ctx.changes.stream {
                for c in changes {
                    print("[DemoAddon] text-change range=\(c.range) insertedLength=\(c.insertedLength) provenance=\(c.provenance)")
                }
            }
        }

        // Paint a gutter decoration on the first line with click-to-revert
        let decorationID = "demo.gutter.line0"
        ctx.decorations.add(Decoration(
            id: decorationID,
            range: 0..<1,
            kind: .gutterMarker(symbolName: "sparkles", tint: ThemeColor(r: 0.4, g: 0.6, b: 1.0, a: 1.0)),
            revert: {
                ctx.decorations.remove(id: decorationID)
                print("[DemoAddon] Decoration reverted via click")
            }
        ))

        // Mount a small premium SwiftUI inspector panel via WindowSurfaces
        let token = ctx.surfaces.mount(DemoInspectorView(), in: .inspector)
        if let effectView = ctx.surfaces.mountedView(for: token),
           let contentView = wc.window?.contentView {
            effectView.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(effectView)
            NSLayoutConstraint.activate([
                effectView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                effectView.topAnchor.constraint(equalTo: contentView.topAnchor),
                effectView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                effectView.widthAnchor.constraint(equalToConstant: 220),
            ])
        }
    }
}

// Intercepts .demo files — returns a small plain-text transformation
private struct DemoInterceptor: OpenInterceptor {
    func intercept(_ url: URL) async -> OpenOutcome? {
        guard url.pathExtension == "demo" else { return nil }
        // Transform: create a temp file with demo content
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        let content = "[DemoAddon transformed: \(url.lastPathComponent)]\n"
        try? content.write(to: tmp, atomically: true, encoding: .utf8)
        return .openTransformed(temp: tmp, displayName: url.lastPathComponent + " (demo)", syntax: "plain")
    }
}

// Small premium SwiftUI inspector view — uses system materials + SF symbols (UX-00)
private struct DemoInspectorView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "sparkles")
                    .foregroundStyle(.secondary)
                Text("Demo Inspector")
                    .font(.headline)
                    .foregroundStyle(.primary)
            }
            .padding(.bottom, 4)

            Divider()

            Text("Mounted via WindowSurfaces.inspector")
                .font(.caption)
                .foregroundStyle(.secondary)

            Text("DemoAddon is active.\nSet EDITOR_DEMO_ADDON=1 to enable.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
