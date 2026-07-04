import Foundation
import HostKit
import BufferKit

// MARK: - Go to Line (v1 parity)
//
// Slim overlay, same presentation family as the Find bar: a single line field + "Go" button,
// mounted top-anchored over the editor pane, ⌥⌘L to open (matches v1's Find-menu item),
// Esc/dismiss button to close. Accepts v1's "line" or "line:span" syntax (`FuzzyRange` in v1 —
// see `CodeDraft/Sources/Document Window/Accessory Views/GoToLineView.swift`): a bare number
// jumps to (and selects) that whole line; "10:3" selects 3 lines starting at line 10. Negative
// line numbers count back from the end of the document, same as v1.
//
// Line → byte offset never scans the buffer: `DocumentBuffer.byteOffset(ofLineStart:)` reads the
// existing sparse checkpoint index (huge-file safe), the same primitive the viewport itself uses.

#if canImport(AppKit)
import AppKit
import SwiftUI

@MainActor
public final class GoToLineFeature: AppFeature {

    // Same "newest controller wins the key window" rule as FindFeature — several controllers
    // can be alive across window rebuilds (untitled → saved file re-binds a new DocumentContext).
    private var controllers: [(key: ObjectIdentifier, ctrl: GoToLineController)] = []
    private var shortcutMonitor: Any?

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.commands.register([
            Command(
                id: "goToLine.show",
                title: "Go to Line…",
                subtitle: "Jump the caret to a specific line",
                symbolName: "number",
                shortcut: KeyShortcut(
                    key: "l",
                    modifiers: Int(NSEvent.ModifierFlags([.command, .option]).rawValue)
                ),
                run: { [weak self] in self?.showBar() }
            )
        ])
        installShortcutMonitor()
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = GoToLineController(ctx: ctx)
        let key = ObjectIdentifier(ctx.buffer)
        controllers.append((key: key, ctrl: ctrl))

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

    private func installShortcutMonitor() {
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == [.command, .option], event.charactersIgnoringModifiers?.lowercased() == "l" else {
                return event
            }
            self.showBar()
            return nil
        }
    }

    private func showBar() {
        let keyWin = NSApp.keyWindow ?? NSApp.mainWindow
        let ctrl = controllers.last(where: { $0.ctrl.hostWindow != nil && $0.ctrl.hostWindow === keyWin })?.ctrl
            ?? controllers.last?.ctrl
        ctrl?.show()
    }
}

// MARK: - Query parsing (v1's `FuzzyRange` line:span syntax)

struct GoToLineQuery: Equatable {
    var line: Int
    var span: Int

    static func parse(_ raw: String) -> GoToLineQuery? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let line = Int(parts[0]) else { return nil }
        guard parts.count == 1 || parts[1].isEmpty || Int(parts[1]) != nil else { return nil }
        let span = (parts.count > 1 && !parts[1].isEmpty) ? Int(parts[1])! : 0
        return GoToLineQuery(line: line, span: span)
    }
}

// MARK: - GoToLineController

@MainActor
final class GoToLineController {
    let model = GoToLineBarModel()
    private let ctx: DocumentContext
    private var mountToken: MountToken?
    private var topConstraint: NSLayoutConstraint?

    var hostWindow: NSWindow? { ctx.surfaces.overlayContainerView?()?.window }

    init(ctx: DocumentContext) {
        self.ctx = ctx
        model.onSubmit = { [weak self] in Task { await self?.submit() } }
        model.onDismiss = { [weak self] in self?.hide() }
    }

    func show() {
        if mountToken == nil { mountBar() }
        Task { [weak self] in await self?.seedCurrentLine() }
    }

    /// Prefill the field with the line the caret currently sits on, matching v1's
    /// `string.lineNumber(at: textView.selectedRange.location)` seed.
    private func seedCurrentLine() async {
        guard let range = ctx.surfaces.editorSelectedByteRange?() else { return }
        let lc = await ctx.buffer.lineColumn(atByteOffset: range.lowerBound)
        await MainActor.run { model.text = String(lc.line) }
    }

    private func mountBar() {
        let view = GoToLineBarView(model: model)
        let token = ctx.surfaces.mount(view, in: .overlay(anchor: "top"))
        mountToken = token

        let pane = ctx.surfaces.editorPaneOverlay?()
        let host: NSView? = pane ?? (hostWindow ?? NSApp.keyWindow ?? NSApp.mainWindow)?.contentView
        guard let effectView = ctx.surfaces.mountedView(for: token), let host else { return }

        effectView.translatesAutoresizingMaskIntoConstraints = false
        guard effectView.superview == nil else { return }
        host.addSubview(effectView)

        // Same muted slide-down entrance as the Find bar (14pt tuck → 0, eased).
        let top = effectView.topAnchor.constraint(equalTo: host.safeAreaLayoutGuide.topAnchor, constant: -14)
        topConstraint = top
        NSLayoutConstraint.activate([
            top,
            effectView.centerXAnchor.constraint(equalTo: host.centerXAnchor),
            effectView.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
        ])
        host.layoutSubtreeIfNeeded()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            top.constant = 0
        } else {
            NSAnimationContext.runAnimationGroup { anim in
                anim.duration = 0.2
                anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                anim.allowsImplicitAnimation = true
                top.animator().constant = 0
                host.layoutSubtreeIfNeeded()
            }
        }
    }

    func hide() {
        guard let token = mountToken else { return }
        if let top = topConstraint, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { anim in
                anim.duration = 0.15
                anim.timingFunction = CAMediaTimingFunction(name: .easeIn)
                anim.allowsImplicitAnimation = true
                top.animator().constant = -14
                top.firstItem.flatMap { ($0 as? NSView)?.superview?.layoutSubtreeIfNeeded() }
            }
        }
        topConstraint = nil
        ctx.surfaces.unmount(token)
        mountToken = nil
    }

    /// Submits the current field text: parses, resolves a byte range against the buffer's
    /// line index, then scrolls + selects. Invalid input beeps and stays open, exactly like
    /// v1's `GoToLineView.submit()`.
    private func submit() async {
        guard
            let query = GoToLineQuery.parse(model.text),
            let range = await resolveByteRange(for: query)
        else {
            NSSound.beep()
            model.shakeToken &+= 1
            return
        }
        ctx.surfaces.scrollToByteRange?(range)
        hide()
    }

    /// Line → byte range, read entirely off `DocumentBuffer`'s existing checkpoint index
    /// (`byteOffset(ofLineStart:)`) — never a linear scan, so this stays cheap on huge files.
    private func resolveByteRange(for query: GoToLineQuery) async -> Range<Int>? {
        guard query.line != 0 else { return 0 ..< 0 }

        let totalLines = await ctx.buffer.lineCount
        let target = query.line > 0 ? query.line : totalLines + query.line + 1
        guard target >= 1 else { return nil }

        let byteLength = await ctx.buffer.byteLength
        guard target <= totalLines else { return byteLength ..< byteLength }

        let extraLines = query.span > 1 ? query.span - 1 : 0
        let lastLine = target + extraLines
        guard lastLine <= totalLines else { return nil }

        let start = await ctx.buffer.byteOffset(ofLineStart: target)
        let end = lastLine < totalLines
            ? await ctx.buffer.byteOffset(ofLineStart: lastLine + 1)
            : byteLength
        return start ..< end
    }
}

// MARK: - GoToLineBarModel

@MainActor
final class GoToLineBarModel: ObservableObject {
    @Published var text: String = ""
    @Published var shakeToken: Int = 0

    var onSubmit: (() -> Void)?
    var onDismiss: (() -> Void)?
}

// MARK: - GoToLineBarView

struct GoToLineBarView: View {
    @ObservedObject var model: GoToLineBarModel
    private enum Focus { case field }
    @FocusState private var focus: Focus?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "number")
                .foregroundStyle(.secondary)
                .imageScale(.small)

            TextField("Line", text: $model.text, prompt: Text("Line Number"))
                .textFieldStyle(.plain)
                .font(.system(size: 13).monospacedDigit())
                .multilineTextAlignment(.leading)
                .focused($focus, equals: .field)
                .onSubmit { model.onSubmit?() }
                .modifier(ShakeEffect(shakes: CGFloat(model.shakeToken)))
                .animation(.default, value: model.shakeToken)

            Button("Go") { model.onSubmit?() }
                .buttonStyle(.borderless)
                .keyboardShortcut(.return, modifiers: [])

            Button {
                model.onDismiss?()
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close Go to Line")
            .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Go to Line")
        .onAppear { focus = .field }
    }
}

/// A muted horizontal shake for invalid input — cheaper and less jarring than a modal alert.
private struct ShakeEffect: GeometryEffect {
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        let translation = 6 * sin(shakes * .pi * 2)
        return ProjectionTransform(CGAffineTransform(translationX: shakes == shakes.rounded() ? 0 : translation, y: 0))
    }
}

#else
// Stub for non-AppKit targets
@MainActor
public final class GoToLineFeature: AppFeature {
    public init() {}
}
#endif
