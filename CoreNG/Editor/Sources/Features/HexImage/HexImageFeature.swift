import Foundation
import HostKit
import HighlightKit
import BufferKit

// MARK: - P29 Hex ⇄ Picture
//
// Images open as a raw-byte hex view (ScanEngine over the full file → bytes live in ctx.buffer).
// This feature adds a live picture preview *over* that hex view, toggled by a contextual toolbar
// switcher. Because the preview decodes the same bytes the hex shows, it is inherently reactive:
// every edit yields a TextChange on ctx.changes.stream, which re-decodes and re-renders — a broken
// edit shows as glitch pixels (see ImageDecoder), never a blank error.
//
// Architecture mirrors MinimapFeature: AppFeature → per-document controller → @MainActor model →
// SwiftUI view mounted through a WindowSurfaces seam (here: editorPaneOverlay + setImageToggle).

#if canImport(AppKit)
import AppKit
import SwiftUI
import Combine

// MARK: - Feature

@MainActor
public final class HexImageFeature: AppFeature {

    private var controllers: [ObjectIdentifier: HexImageController] = [:]
    private var themeProvider: ThemeProvider?

    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        themeProvider = app.theme
        app.commands.register([
            Command(
                id: "hexImage.toggle",
                title: "Show Picture / Hex",
                subtitle: "Toggle between the hex view and the rendered image",
                symbolName: "photo",
                run: { [weak self] in self?.toggleFrontDocument() }
            )
        ])
    }

    public func wireDocument(_ ctx: DocumentContext,
                             info: @escaping @MainActor () -> FeatureDocumentInfo) {
        let ctrl = HexImageController(ctx: ctx, info: info, themeProvider: themeProvider)
        let key  = ObjectIdentifier(ctx.buffer)
        controllers[key] = ctrl

        Task {
            for await event in ctx.lifecycle.events {
                if case .willClose = event {
                    await MainActor.run { [weak self] in
                        self?.controllers[key]?.teardown()
                        self?.controllers.removeValue(forKey: key)
                    }
                }
            }
        }
    }

    private func toggleFrontDocument() {
        let key = NSApp.keyWindow
        let ctrl = controllers.values.first(where: { $0.window === key }) ?? controllers.values.first
        ctrl?.toggle()
    }
}

// MARK: - Controller

@MainActor
final class HexImageController {
    private let ctx: DocumentContext
    private let info: () -> FeatureDocumentInfo
    private let themeProvider: ThemeProvider?
    let model = HexImageModel()

    private var isImage = false
    private var showingImage = false
    private var hostingView: NSHostingView<ImagePreviewView>?
    private var decodeTask: Task<Void, Never>?
    private var changeTask: Task<Void, Never>?
    private var themeTask: Task<Void, Never>?

    /// Cap the bytes we read for eligibility + decode so a giant asset never stalls the UI.
    private static let readCap = 64 * 1_024 * 1_024

    init(ctx: DocumentContext, info: @escaping () -> FeatureDocumentInfo, themeProvider: ThemeProvider?) {
        self.ctx = ctx
        self.info = info
        self.themeProvider = themeProvider

        if let tp = themeProvider {
            model.applyTheme(tp.current)
            themeTask = Task { [weak self] in
                guard let tp = self?.themeProvider else { return }
                for await theme in tp.changes {
                    await MainActor.run { [weak self] in self?.model.applyTheme(theme) }
                }
            }
        }

        // Determine eligibility once, then wire live re-decode on edits.
        Task { [weak self] in await self?.probeEligibility() }
    }

    var window: NSWindow? { ctx.surfaces.editorPaneOverlay?()?.window }

    // MARK: Eligibility

    /// Bytes to decode the *picture* from. Prefer `ctx.originalData` (the untouched file bytes) —
    /// `ctx.buffer` has been through FileKit's decode/LF-normalize pipeline, which mangles raw
    /// image bytes (a PNG's `0x89` → `0xC2 0x89`, CR/LF rewritten) and only ever decodes to the
    /// raw-byte "static" placeholder. Falls back to the buffer when no original bytes exist.
    private func sourceBytes() async -> [UInt8]? {
        if let data = ctx.originalData, !data.isEmpty {
            let len = min(data.count, Self.readCap)
            return [UInt8](data.prefix(len))
        }
        let len = min(await ctx.buffer.byteLength, Self.readCap)
        guard len > 0 else { return nil }
        return try? await ctx.buffer.read(byteRange: 0..<len)
    }

    private func probeEligibility() async {
        guard let bytes = await sourceBytes() else { return }
        let url = info().url
        let eligible = ImageDecoder.isImage(bytes, url: url)

        await MainActor.run { [weak self] in
            guard let self else { return }
            self.isImage = eligible
            guard eligible else { return }
            // Advertise the toolbar switcher and mount the (hidden) preview overlay.
            self.ctx.surfaces.setImageToggle?(true, false)
            self.mountOverlay()
            self.scheduleDecode()
            // Re-decode on every buffer edit → the picture reacts to hex changes.
            self.changeTask = Task { [weak self] in
                guard let stream = self?.ctx.changes.stream else { return }
                for await _ in stream {
                    await MainActor.run { [weak self] in self?.scheduleDecode() }
                }
            }
        }
    }

    // MARK: Toggle

    func toggle() {
        guard isImage else { return }
        showingImage.toggle()
        ctx.surfaces.setImageToggle?(true, showingImage)
        if showingImage {
            // Decode the current bytes and reveal the overlay only once the real picture is
            // ready — revealing first (as before) briefly faded in a stale/nil/static frame.
            Task { [weak self] in
                await self?.decodeNow()
                self?.setOverlayVisible(true, animated: true)
            }
        } else {
            setOverlayVisible(false, animated: true)
        }
    }

    // MARK: Decode (debounced, off-main)

    private func scheduleDecode() {
        decodeTask?.cancel()
        decodeTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            await self?.decodeNow()
        }
    }

    private func decodeNow() async {
        guard let bytes = await sourceBytes() else { return }
        // CGImage isn't Sendable, so decode in-context (bytes are capped at readCap). ImageIO's
        // own work is C-level and brief for typical assets; the read above already happened async.
        let result = ImageDecoder.decode(bytes)
        model.apply(result)
    }

    // MARK: Overlay mount / visibility

    private func mountOverlay() {
        guard let pane = ctx.surfaces.editorPaneOverlay?(), hostingView == nil else { return }
        let hv = NSHostingView(rootView: ImagePreviewView(model: model))
        hv.translatesAutoresizingMaskIntoConstraints = false
        hv.isHidden = true
        hv.alphaValue = 0
        pane.addSubview(hv)
        NSLayoutConstraint.activate([
            hv.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            hv.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            hv.topAnchor.constraint(equalTo: pane.topAnchor),
            hv.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
        ])
        hostingView = hv
    }

    private func setOverlayVisible(_ visible: Bool, animated: Bool) {
        guard let hv = hostingView else { return }
        if visible { hv.isHidden = false }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = animated ? 0.12 : 0
            c.allowsImplicitAnimation = true
            hv.animator().alphaValue = visible ? 1 : 0
        } completionHandler: { [weak hv] in
            if !visible { hv?.isHidden = true }
        }
    }

    func teardown() {
        decodeTask?.cancel(); changeTask?.cancel(); themeTask?.cancel()
        ctx.surfaces.setImageToggle?(false, false)
        hostingView?.removeFromSuperview()
        hostingView = nil
    }
}

// MARK: - Model

@MainActor
final class HexImageModel: ObservableObject {
    @Published var image: NSImage?
    @Published var summary: String = ""
    @Published var corrupted: Bool = false
    @Published var note: String = ""

    // Theme-driven backdrop tint.
    @Published var isDark: Bool = true
    @Published var accent: Color = .accentColor

    func apply(_ result: DecodeResult) {
        switch result {
        case .empty:
            image = nil; summary = "No data"; corrupted = false; note = ""
        case .ok(let cg, let meta):
            image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            summary = meta.summary(); corrupted = false; note = ""
        case .partial(let cg, let meta):
            image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            summary = meta.summary(); corrupted = true; note = "Incomplete image — showing what decoded"
        case .corrupt(let cg, let n):
            image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            summary = "Raw bytes"; corrupted = true; note = n
        }
    }

    func applyTheme(_ theme: Theme) {
        if let bg = theme.background { isDark = (bg.r + bg.g + bg.b) / 3 < 0.5 }
        if let a = theme.accent { accent = Color(red: a.r, green: a.g, blue: a.b) }
    }
}

// MARK: - SwiftUI Preview

struct ImagePreviewView: View {
    @ObservedObject var model: HexImageModel
    @State private var pillVisible = true

    var body: some View {
        ZStack {
            Checkerboard(isDark: model.isDark)
                .ignoresSafeArea()

            if let img = model.image {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.none)          // show pixels honestly (no smoothing of glitches)
                    .aspectRatio(contentMode: .fit)
                    .padding(24)
                    .overlay(alignment: .topTrailing) {
                        if model.corrupted { corruptionBadge }
                    }
                    .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
                    .transition(.opacity)
            }

            VStack {
                Spacer()
                infoPill
                    .padding(.bottom, 16)
                    .opacity(pillVisible ? 1 : 0)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.image)
        .onAppear { flashPill() }
    }

    private var infoPill: some View {
        Text(model.summary.isEmpty ? "—" : model.summary)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(model.accent.opacity(0.25), lineWidth: 1))
    }

    private var corruptionBadge: some View {
        Label(model.note, systemImage: "exclamationmark.triangle.fill")
            .labelStyle(.iconOnly)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(8)
            .background(.ultraThinMaterial, in: Circle())
            .help(model.note)
            .padding(30)
    }

    private func flashPill() {
        pillVisible = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation(.easeInOut(duration: 0.4)) { pillVisible = false }
        }
    }
}

/// The classic transparency checkerboard, tinted low-contrast to the active appearance.
private struct Checkerboard: View {
    let isDark: Bool
    var body: some View {
        Canvas { ctx, size in
            let s: CGFloat = 12
            let a = isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.05)
            let b = isDark ? Color.white.opacity(0.02) : Color.black.opacity(0.02)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(b))
            var y: CGFloat = 0, row = 0
            while y < size.height {
                var x: CGFloat = (row.isMultiple(of: 2) ? 0 : s)
                while x < size.width {
                    ctx.fill(Path(CGRect(x: x, y: y, width: s, height: s)), with: .color(a))
                    x += 2 * s
                }
                y += s; row += 1
            }
        }
    }
}

#else

@MainActor
public final class HexImageFeature: AppFeature {
    public init() {}
}

#endif
