import AppKit
import RenderKit
import FileKit
import BufferKit
import HighlightKit
import ProfileKit
import HostKit
import Features
import SearchKit
import EditKit
import UniformTypeIdentifiers

enum SaveReview { case save, discard, cancel }

/// Set `EDITOR_OPEN_TRACE=1` to print per-phase open timing to stderr — used to locate an
/// environment-specific open stall (slow volume, iCloud materialisation, etc.).
private let traceOpen = ProcessInfo.processInfo.environment["EDITOR_OPEN_TRACE"] == "1"

final class EditorWindowController: NSWindowController, NSWindowDelegate, NSWindowRestoration {
    var fileURL: URL?
    var displayName: String?
    var onClose: () -> Void = {}
    var isDirty: Bool { window?.isDocumentEdited ?? false }
    /// An untitled, untouched, plain (no folder navigator) window — safe to repurpose for the
    /// next file open instead of spawning a redundant blank window.
    // NOTE: every window — even a brand-new empty one — grows a `navigatorVC` the first time
    // `buildUI()` runs (it's created unconditionally in the split-view setup, just collapsed/
    // hidden in "file mode"). So `navigatorVC == nil` is only true for the brief async window
    // before that first build completes; a few hundred ms later (e.g. by the time an Open
    // Recent click lands) it's always false, and the reuse check below never matches. What
    // actually distinguishes a real folder window is whether the navigator has a root set.
    var isReusableEmpty: Bool { fileURL == nil && !isDirty && navigatorVC?.rootURL == nil }
    weak var coordinator: OpenCoordinator?
    private var openResult: OpenResult?
    // Kept for HostKit (RenderKit untouched)
    private(set) var renderView: DocumentRenderView? = nil
    private var fileWatcher: FileWatcher?
    private var watchTask: Task<Void, Never>?
    private var statusStrip: StatusStripView?
    private weak var pinToolbarItem: NSToolbarItem?
    private weak var peekToolbarItem: NSToolbarItem?
    private weak var readToolbarItem: NSToolbarItem?
    private var inlineBanner: InlineBannerView?
    private var policy: Policy?

    // Active editing surface (either RichTextSurface or ViewportSurface)
    private var surface: (any EditingSurface)?

    // Native docked sidebars (Navigator | Editor) via NSSplitViewController.
    private var navigatorVC: FileTreeViewController?
    /// A folder root requested before the split view was built (applied in buildUI).
    private var pendingNavigatorRoot: URL?
    private var splitVC: NSSplitViewController?
    private var leftItem: NSSplitViewItem?
    /// The center editor pane. Swapped in place when the user opens another file from the
    /// navigator, so the folder tree (and its expansion) survives the switch.
    private var centerItem: NSSplitViewItem?

    // HostKit per-document context
    private(set) var docContext: DocumentContext?
    private var lifecycleTask: Task<Void, Never>?
    private var themeTask: Task<Void, Never>?
    private var autosaveTask: Task<Void, Never>?
    // Saves 5s after the last edit if untouched, and immediately on focus loss (see
    // scheduleIdleAutosave()/windowDidResignKey).
    private var idleAutosaveTask: Task<Void, Never>?
    // Per-window jump history (⌃⌘←/⌃⌘→) — recorded for free wherever ctx.surfaces.scrollToByteRange
    // is called (Find next/prev, Find Results row click, Go to Line), so every jump source gets
    // back/forward navigation without each feature needing its own bookkeeping.
    private var navBackStack: [Int] = []
    private var navForwardStack: [Int] = []
    private var inspectorToken: MountToken?

    // Text-Model Bridge (P00): coalesced mirror of the NSTextView into the HostKit buffer seam.
    private var mirrorTask: Task<Void, Never>?
    private var mirrorScheduled = false
    // Precise per-edit changes captured since the last mirror flush (rich tier).
    private var pendingChanges: [TextChange] = []
    // Write-back (P00b): observes ctx.changes, reflects programmatic edits into the NSTextView.
    private var writebackTask: Task<Void, Never>?
    // Per-window open stopwatch (wall-clock) — reported to the status strip once the UI is built.
    private var openStart: CFAbsoluteTime?

    // Language tracked for theme changes
    private var currentLanguage: Language?

    static func empty(coordinator: OpenCoordinator) -> EditorWindowController {
        make(url: nil, displayName: nil, coordinator: coordinator)
    }

    static func forFile(url: URL, coordinator: OpenCoordinator) -> EditorWindowController {
        make(url: url, displayName: nil, coordinator: coordinator)
    }

    static func forFile(url: URL, displayName: String, coordinator: OpenCoordinator) -> EditorWindowController {
        make(url: url, displayName: displayName, coordinator: coordinator)
    }

    private static func make(url: URL?, displayName: String?, coordinator: OpenCoordinator) -> EditorWindowController {
        let title = displayName ?? url?.lastPathComponent ?? "Untitled"
        let w = makeWindow(title: title)
        w.representedURL = url
        let wc = EditorWindowController(window: w)
        wc.coordinator = coordinator
        wc.fileURL = url
        wc.displayName = displayName
        w.delegate = wc
        w.setFrameAutosaveName("EditorWindow")
        Self.sizeAndCenter(w)
        wc.setupToolbar(w)
        Task { @MainActor in await wc.loadContent(url: url) }
        return wc
    }

    /// Repurposes this (empty, untouched) window for a newly-opened file, instead of the
    /// caller spawning a brand-new window. See `isReusableEmpty`.
    func reopen(url: URL, displayName: String? = nil) {
        fileURL = url
        self.displayName = displayName
        let title = displayName ?? url.lastPathComponent
        window?.title = title
        window?.representedURL = url
        Task { @MainActor in await loadContent(url: url) }
    }

    /// Open at a comfortable fraction of the screen (60% wide × 70% tall), centred. Must be
    /// re-applied after `w.contentViewController = split` (the first-build branch in
    /// `buildUI()`) — assigning a window's FIRST content view controller makes AppKit resize
    /// the window to that view controller's fitting size, silently undoing this sizing right
    /// after the window briefly showed the correct size (confirmed live 2026-07-04: window
    /// flashed 60/70 sized, then snapped back narrow once buildUI ran).
    private static func sizeAndCenter(_ w: NSWindow) {
        let vf = (w.screen ?? NSScreen.main)?.visibleFrame ?? w.frame
        let size = NSSize(width: max(w.minSize.width, vf.width * 0.60),
                          height: max(w.minSize.height, vf.height * 0.70))
        w.setFrame(NSRect(x: vf.midX - size.width / 2,
                          y: vf.midY - size.height / 2,
                          width: size.width, height: size.height),
                   display: false)
    }

    private static func makeWindow(title: String) -> NSWindow {
        let w = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        w.title = title
        // Windows are managed by OpenCoordinator, not AppKit state restoration.
        // The previous restoration wiring (restoreWindow → done(nil,nil) for an
        // untitled doc) was a fragile half-path AppKit invoked on every bundle
        // launch; we manage/reopen windows ourselves (Recents), so leave it off.
        w.isRestorable = false
        // Do NOT insert .fullSizeContentView. With toolbarStyle = .unified, the OS
        // already merges the titlebar and toolbar into one bar and the content view
        // starts BELOW it. Adding fullSizeContentView extends the content view behind
        // the toolbar, requiring explicit safe-area pinning everywhere and making the
        // status strip bleed into the toolbar region — exactly the "toolbar items float
        // detached" symptom. Let AppKit manage the layout boundary naturally.
        // titleVisibility = .visible keeps the document title in the unified toolbar center.
        w.titleVisibility = .visible
        w.isOpaque = true
        w.backgroundColor = NSColor.windowBackgroundColor
        // Small floor only to keep the toolbar from clipping its own controls — not a
        // deliberate "minimum usable editor size." Was 680×460, which blocked resizing to
        // anything meaningfully smaller than a normal window.
        w.minSize = NSSize(width: 320, height: 200)
        return w
    }

    private static func wordCount(_ s: String) -> Int {
        s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }

    /// Document totals from the last real text edit. Selection changes reuse these instead of
    /// re-splitting the whole document — a full-doc word count on every arrow-key press made
    /// caret movement O(document) in multi-MB files.
    private var cachedDocChars: Int?
    private var cachedDocWords: Int?

    /// Pushes character + word counts to the status strip from whatever `sf.liveText` currently
    /// holds — `nil` for the viewport surface, which the strip renders as "not available".
    /// `recountDocument: false` (selection-only changes) reuses the cached document totals.
    private func pushCounts(from sf: any EditingSurface, to strip: StatusStripView,
                            recountDocument: Bool = true) {
        guard let text = sf.liveText else {
            strip.updateCounts(chars: nil, words: nil)
            return
        }
        if recountDocument || cachedDocChars == nil {
            cachedDocChars = text.count
            cachedDocWords = Self.wordCount(text)
        }
        let selected = (sf as? RichTextSurface)?.selectedText
        strip.updateCounts(
            chars: cachedDocChars, words: cachedDocWords,
            selectedChars: selected?.count, selectedWords: selected.map(Self.wordCount)
        )
    }

    private func loadContent(url: URL?) async {
        openStart = CFAbsoluteTimeGetCurrent()
        let t0 = CFAbsoluteTimeGetCurrent()
        func lap(_ label: String) {
            guard traceOpen else { return }
            fputs("[OPEN] \(label): +\(Int((CFAbsoluteTimeGetCurrent() - t0) * 1000))ms\n", stderr)
        }
        lap("loadContent start")
        var result: OpenResult? = nil
        var builtSurface: (any EditingSurface)? = nil
        var lang: Language? = nil

        if let url {
            do {
                let svc = FileService()
                let r = try await svc.open(url)
                lap("svc.open done")
                result = r
                openResult = r
                let profile = Profiler.profile(open: r)
                let pol = resolvePolicy(for: profile)
                policy = pol
                // Images now route through the hex/text viewport tier (hex-first, with the
                // rendered picture available as a HexImageFeature toggle overlay). Remember it so
                // the viewport surface gets a byte-exact save passthrough of the original bytes.
                let isImageDoc = profile.kind == .image
                lap("profile+policy done")

                lang = Language.forFileName(url.lastPathComponent) ?? Language.forExtension(url.pathExtension)
                currentLanguage = lang

                let appearance = window?.effectiveAppearance
                let appCtx = coordinator?.appContext
                let currentTheme: Theme
                let isDark: Bool
                if let tp = appCtx?.theme {
                    currentTheme = tp.current
                    isDark = currentTheme == .defaultDark
                } else {
                    isDark = appearance?.name == NSAppearance.Name.darkAqua
                    currentTheme = isDark ? .defaultDark : .defaultLight
                }

                let surfKind = SurfaceRouter.kind(for: pol)
                if surfKind == .rich {
                    // Bounded read — only for files that resolve to rich tier (small)
                    let byteLen = await r.buffer.byteLength
                    var text = ""
                    if byteLen > 0, let bytes = try? await r.buffer.read(byteRange: 0..<byteLen) {
                        text = String(bytes: bytes, encoding: .utf8) ?? String(decoding: bytes, as: UTF8.self)
                    }
                    // Fallback: no extension match (drafts, scripts) → sniff the shebang line.
                    if lang == nil, let firstLine = text.split(separator: "\n", maxSplits: 1).first {
                        lang = Language.forShebang(String(firstLine))
                        currentLanguage = lang
                    }
                    builtSurface = RichTextSurface(text: text, language: lang, theme: currentTheme)
                    lap("rich surface built (\(text.count) chars)")
                } else if surfKind == .hugeText {
                    // Clean-room large-file tier: never reads 0..<byteLength — LargeTextView
                    // fetches only the visible line window from the buffer on demand.
                    builtSurface = LargeTextSurface(buffer: r.buffer, language: lang, dark: isDark)
                    lap("large-text surface built")
                } else if surfKind == .image {
                    // Decode from `r.originalData` (the untouched mmap'd bytes) — NOT
                    // `r.buffer`, which FileKit has already run through a decode/LF-normalize
                    // pipeline that corrupts non-UTF8 binary content like a picture's bytes.
                    // ImageIO decode of a large photo can take real time, so it runs off the
                    // main actor rather than blocking the rest of this open sequence.
                    let originalData = r.originalData
                    let image = await Task.detached(priority: .userInitiated) {
                        NSImage(data: originalData)
                    }.value
                    let bg = ImageSurface.backgroundColor(for: currentTheme)
                    builtSurface = ImageSurface(originalBytes: originalData, image: image, background: bg)
                    lap("image surface built (\(image == nil ? "decode failed" : "\(Int(image!.size.width))x\(Int(image!.size.height))"))")
                } else {
                    // Viewport branch: never reads 0..<byteLength. For an image, hand the
                    // untouched original bytes to the surface so ⌘S writes them back byte-exact
                    // instead of the lossy decode/LF-normalize buffer (which would corrupt it).
                    builtSurface = ViewportSurface(buffer: r.buffer, policy: pol, language: lang,
                                                   theme: currentTheme,
                                                   rawBytesForSave: isImageDoc ? r.originalData : nil)
                    lap("viewport surface built")
                }

                let (stream, watcher) = makeFileWatcher(url: url)
                fileWatcher = watcher
                watchTask?.cancel()
                watchTask = Task { [weak self] in
                    for await change in stream {
                        await MainActor.run { self?.handleFileChange(change) }
                    }
                }

                let langName = lang?.name
                await MainActor.run {
                    self.statusStrip?.update(from: r.metadata, policy: pol)
                    if let n = langName { self.statusStrip?.updateLanguage(n) }
                }
            } catch {
                await MainActor.run { self.showOpenError(error) }
            }
        }

        // Fallback to rich surface with empty text if no URL or open failed
        if builtSurface == nil {
            let currentTheme = coordinator?.appContext?.theme.current
                ?? (window?.effectiveAppearance.name == NSAppearance.Name.darkAqua ? .defaultDark : .defaultLight)
            builtSurface = RichTextSurface(text: "", language: lang, theme: currentTheme)
        }

        lap("before buildUI")
        await MainActor.run {
            let b0 = CFAbsoluteTimeGetCurrent()
            self.buildUI(surface: builtSurface!, openResult: result, language: lang)
            if traceOpen { fputs("[OPEN] buildUI took \(Int((CFAbsoluteTimeGetCurrent() - b0) * 1000))ms\n", stderr) }
        }
        lap("after buildUI")
    }

    @MainActor
    private func buildUI(surface sf: any EditingSurface, openResult: OpenResult?, language: Language?) {
        guard let w = window else { return }

        self.surface = sf

        let banner = InlineBannerView()
        self.inlineBanner = banner
        banner.isHidden = true

        let strip = StatusStripView()
        self.statusStrip = strip
        if let r = openResult { strip.update(from: r.metadata, policy: policy) }
        if let n = language?.name { strip.updateLanguage(n) }
        if let ms = AppDelegate.launchMillis { strip.setLaunch(ms: ms) }
        strip.updateSurfaceKind(sf.kind)

        // Character + word counts, not caret position — the viewport surface's liveText is nil
        // (it streams a buffer that may be multi-GB and must never be read whole), so counts are
        // simply unavailable there rather than forcing a full-file read on every keystroke.
        pushCounts(from: sf, to: strip)
        sf.onTextChange = { [weak self, weak w, weak sf, weak strip] in
            w?.isDocumentEdited = true
            if let self, let sf, let strip { self.pushCounts(from: sf, to: strip) }
        }

        // Drop a file onto the editor → open it (interceptors run, e.g. office/binary extraction).
        (sf as? RichTextSurface)?.onOpenFileURLs = { [weak self] urls in
            guard let self else { return }
            var remaining = urls
            // Dropping onto a blank, untouched window loads the first file INTO this window
            // instead of always spawning a new one — reuses the same in-place load the file
            // navigator uses when switching documents (openRouter interceptors still apply),
            // gated on "no file yet + no unsaved edits" so a drop can never clobber work.
            if self.fileURL == nil, !self.isDirty, let first = remaining.first {
                remaining.removeFirst()
                self.openFromNavigator(first)
            }
            for url in remaining {
                // Dropping a folder fills *this* window's navigator (legacy behaviour) rather
                // than spawning a new window; files still route through the open pipeline.
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    self.showNavigator(root: url)
                } else {
                    self.coordinator?.open(url: url)
                }
            }
        }

        // Wire viewport strip + window to LiveEditController if viewport surface
        if let vp = sf as? ViewportSurface, let w = window {
            vp.wireStatus(strip, window: w)
        }

        // Center editor pane: banner (top) + editor row + flush docked status bar (bottom).
        let editorView = sf.view
        // Do NOT set translatesAutoresizingMaskIntoConstraints = false on editorView here —
        // NSStackView manages its arranged subviews' layout internally; overriding TAMIC on
        // a subview while it is owned by a stack view causes conflicting constraints that
        // collapse the view to zero height.

        // Editor row: [ editor | minimap slot ]. The slot is an empty accessory docked to the
        // right of the scroll view. The Minimap feature mounts into it (via the
        // editorTrailingContainer seam) so it sits *beside* the text and narrows it — matching
        // the legacy app, where the minimap is a sibling in a horizontal stack rather than an
        // overlay that hides the rightmost columns. Empty, the slot collapses to zero width.
        let minimapSlot = NSView()
        minimapSlot.translatesAutoresizingMaskIntoConstraints = false
        let slotCollapse = minimapSlot.widthAnchor.constraint(equalToConstant: 0)
        slotCollapse.priority = .defaultHigh   // yields to the mounted minimap's required 80 pt width
        slotCollapse.isActive = true
        minimapSlot.setContentHuggingPriority(.required, for: .horizontal)
        minimapSlot.setContentCompressionResistancePriority(.required, for: .horizontal)
        let editorRow = NSStackView(views: [editorView, minimapSlot])
        editorRow.orientation = .horizontal
        editorRow.spacing = 0
        editorRow.distribution = .fill
        editorView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        editorView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let centerStack = NSStackView(views: [banner, editorRow])
        centerStack.orientation = .vertical
        centerStack.spacing = 0
        centerStack.distribution = .fill
        // Banner hugs its intrinsic height; the editor row expands to fill all remaining slack —
        // all the way to the container's true bottom edge, so both the editor and the minimap's
        // own backgrounds extend under the status strip rather than stopping short of it.
        banner.setContentHuggingPriority(.required, for: .vertical)
        banner.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        editorRow.setContentHuggingPriority(.defaultLow, for: .vertical)
        editorRow.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        // Horizontal: the editor row must expand to fill the full pane width.
        editorRow.setContentHuggingPriority(.defaultLow, for: .horizontal)
        editorRow.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let centerVC = NSViewController()
        let centerContainer = NSView()
        centerContainer.wantsLayer = true
        centerVC.view = centerContainer
        centerStack.translatesAutoresizingMaskIntoConstraints = false
        centerContainer.addSubview(centerStack)
        // Pin the stack to the container's full bounds (not safeArea) so the split-view
        // pane itself clips to the toolbar safe area — using safeArea here introduced a
        // gap between the top of the stack and the container edge which left the editor
        // pane undersize.
        NSLayoutConstraint.activate([
            centerStack.topAnchor.constraint(equalTo: centerContainer.topAnchor),
            centerStack.leadingAnchor.constraint(equalTo: centerContainer.leadingAnchor),
            centerStack.trailingAnchor.constraint(equalTo: centerContainer.trailingAnchor),
            centerStack.bottomAnchor.constraint(equalTo: centerContainer.bottomAnchor),
        ])

        // Status strip floats OVER the editor row rather than sitting in the vertical stack as
        // a sibling — it has no opaque background of its own (only its pill-shaped island
        // does), so the editor/minimap backgrounds beneath show through around the pill. This
        // makes both genuinely extend to the window's true bottom instead of stopping just
        // above a reserved stack row (previously only the editor's background happened to match
        // the window background, hiding the seam — the minimap's distinct shading exposed it).
        strip.translatesAutoresizingMaskIntoConstraints = false
        centerContainer.addSubview(strip)
        NSLayoutConstraint.activate([
            strip.leadingAnchor.constraint(equalTo: centerContainer.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: centerContainer.trailingAnchor),
            strip.bottomAnchor.constraint(equalTo: centerContainer.bottomAnchor),
        ])

        // Native 3-pane split: flush sidebars the editor lays out *between*.
        // On the first build we create the split + navigator; on an in-place reload (the user
        // clicked another file in the navigator) we keep the split and its navigator — with its
        // expansion state intact — and swap only the center editor pane.
        let ci = NSSplitViewItem(viewController: centerVC)
        ci.holdingPriority = .defaultLow   // center absorbs resize slack
        if let split = splitVC {
            if let old = centerItem { split.removeSplitViewItem(old) }
            split.addSplitViewItem(ci)
            self.centerItem = ci
        } else {
            let navigator = FileTreeViewController()
            navigator.onOpenFile = { [weak self] url in self?.openFromNavigator(url) }
            self.navigatorVC = navigator

            let split = NSSplitViewController()
            let li = NSSplitViewItem(sidebarWithViewController: navigator)
            li.canCollapse = true; li.minimumThickness = 180; li.maximumThickness = 360
            split.addSplitViewItem(li)
            split.addSplitViewItem(ci)
            li.isCollapsed = true   // file mode: navigator hidden, editor full-width
            self.splitVC = split
            self.leftItem = li
            self.centerItem = ci
            w.contentViewController = split
            // Assigning a window's FIRST content view controller makes AppKit resize the
            // window to that view controller's fitting size — undoing the 60/70 sizing
            // applied at window-creation time. Re-apply it now.
            Self.sizeAndCenter(w)

            // Apply a folder root requested before the split existed (e.g. an opened archive).
            if let root = pendingNavigatorRoot {
                pendingNavigatorRoot = nil
                showNavigator(root: root)
            }
        }

        sf.focus()

        // HostKit DocumentContext
        if let appCtx = coordinator?.appContext {
            // Window reuse (untitled → file open via `reopen`) rebuilds the context on a
            // window that never closes — tear the old one down first, or every feature
            // registry keyed off `.willClose` keeps the dead entry forever (leak + the
            // dictionary-based registries could route commands to the dead context).
            docContext?.lifecycle.emit(.willClose)

            let buffer = openResult?.buffer ?? DocumentBuffer.empty()
            let editSession = EditSession(buffer: buffer)
            let search = SearchSession(buffer: buffer, session: editSession)
            // Expose the untouched original file bytes so the HexImageFeature preview decodes the
            // TRUE picture (the `buffer` is FileKit's lossy decode/LF-normalize pipeline output).
            let ctx = appCtx.makeDocumentContext(buffer: buffer, editor: editSession, search: search,
                                                 originalData: openResult?.originalData)
            self.docContext = ctx

            // Restore an on-disk lock: a locked file reopened (fresh window or the untitled
            // window-reuse path) must come back read-only — the text view resets to
            // `isEditable = true` on every build, silently unlocking it otherwise.
            if let url = fileURL,
               (try? url.resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable == true {
                editSession.isReadOnly = true
                (sf as? RichTextSurface)?.codeEditorView.textView.isEditable = false
            }

            // Apply current theme immediately on window first build
            let currentTheme = appCtx.theme.current
            applyThemeBackground(currentTheme, to: w)
            if let accentThemeColor = currentTheme.accent {
                NSColor.setThemeAccentColor(NSColor(accentThemeColor))
            }
            // The caret always uses the theme's vibrant caret colour (explicit caret, else
            // accent, else the keyword hue) — never the dull system default.
            sf.setCaretColor(NSColor(currentTheme.caretColor))
            // Tint the folder-navigator icons to the theme.
            navigatorVC?.applyTheme(currentTheme)
            // The huge-file viewport tier adopts the full active theme (background + token
            // colours) so it matches the window and the small-file editor.
            (sf as? ViewportSurface)?.applyTheme(currentTheme)
            (sf as? LargeTextSurface)?.applyTheme(currentTheme)

            themeTask?.cancel()
            themeTask = Task { [weak self] in
                for await newTheme in appCtx.theme.changes {
                    await MainActor.run {
                        guard let self, let sf = self.surface, let w = self.window else { return }

                        // Update the window background to the theme's background — or, for the
                        // default light/dark themes (no explicit bg), the system editor
                        // background so it flips with the appearance instead of staying stale.
                        self.applyThemeBackground(newTheme, to: w)

                        // Update control accent to the theme's accent color
                        if let accentThemeColor = newTheme.accent {
                            NSColor.setThemeAccentColor(NSColor(accentThemeColor))
                        }
                        // Re-tint the caret to the new theme's vibrant caret colour.
                        sf.setCaretColor(NSColor(newTheme.caretColor))
                        // Re-tint the folder-navigator icons live.
                        self.navigatorVC?.applyTheme(newTheme)

                        sf.setSyntax(language: self.currentLanguage, theme: newTheme)
                        // Live-retint the viewport tier to the new theme (background + colours).
                        (sf as? ViewportSurface)?.applyTheme(newTheme)
                        (sf as? LargeTextSurface)?.applyTheme(newTheme)
                    }
                }
            }

            wireStatusChips(appCtx: appCtx)
            ctx.lifecycle.emit(.didOpen)

            lifecycleTask?.cancel()
            lifecycleTask = Task { [weak self] in
                for await event in ctx.lifecycle.events {
                    guard let self else { break }
                    switch event {
                    case .autosaveTick: await MainActor.run { [weak self] in self?.performAutosave() }
                    default: break
                    }
                }
            }

            // ── Text-Model Bridge (P00) ──────────────────────────────────────────────
            // The NSTextView is the single source of truth. Every edit mirrors into the
            // HostKit `buffer` seam and fires the `changes` stream, so read/observe features
            // (Drafts, PasteToDraft, ChangeMarkers, Minimap, Semantic, search index) receive
            // live data instead of the frozen open-time snapshot. No seed sync is needed:
            // the rich surface is built from this very buffer, so they already match at open.
            sf.onTextChange = { [weak self, weak w] in
                w?.isDocumentEdited = true
                self?.scheduleBufferMirror(ctx)
                self?.scheduleIdleAutosave()
                if let self, let strip = self.statusStrip {
                    self.pushCounts(from: sf, to: strip)
                }
            }
            // Selection changes (no text edit) still affect the "(N selected)" status count —
            // moving the caret/selection alone must refresh it too, not just typing. Document
            // totals are reused from cache: only the (small) selection is recounted.
            sf.onSelectionChange = { [weak self] _, _ in
                if let self, let strip = self.statusStrip {
                    self.pushCounts(from: sf, to: strip, recountDocument: false)
                }
            }

            // Precise per-edit byte ranges (rich tier): accumulate them so the mirror emits
            // exact TextChange events instead of a coarse whole-document change. This is what
            // lets PasteToDraft tell a real paste from ordinary typing, and lets ChangeMarkers
            // / Minimap react to the actual edited region.
            (sf as? RichTextSurface)?.onEdit = { [weak self] startByte, removedBytes, insertedBytes in
                self?.pendingChanges.append(
                    TextChange(range: startByte..<(startByte + removedBytes),
                               insertedLength: insertedBytes, provenance: .user)
                )
            }

            // ── Write-back (P00b) ────────────────────────────────────────────────────
            // Programmatic edits (Reformat, Find replace-all) mutate ctx.buffer via
            // EditSession and emit .programmatic changes. Reflect them into the NSTextView —
            // the source of truth — as one undoable edit so the user sees them and ⌘Z reverts
            // in one step. User-provenance changes are ignored (they came *from* the view).
            // Only the rich surface has a text view to write back into.
            writebackTask?.cancel()
            writebackTask = Task { [weak self] in
                for await batch in ctx.changes.stream {
                    let isProgrammatic = batch.contains {
                        if case .programmatic = $0.provenance { return true }
                        return false
                    }
                    guard isProgrammatic else { continue }
                    let len = await ctx.buffer.byteLength
                    let newText = (try? await ctx.buffer.readString(byteRange: 0..<len)) ?? ""
                    await MainActor.run { [weak self] in
                        (self?.surface as? RichTextSurface)?.applyProgrammaticText(newText)
                    }
                }
            }

            // Periodic autosave tick — drafts archive *while you type*, not only on close.
            // Gated on the dirty flag so a pristine document never wakes the archiver, and
            // the archiver's own content-hash guard makes an unchanged tick a cheap no-op.
            autosaveTask?.cancel()
            autosaveTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard let self else { break }
                    let dirty = await MainActor.run { self.window?.isDocumentEdited ?? false }
                    guard dirty else { continue }
                    await MainActor.run { self.docContext?.lifecycle.emit(.autosaveTick) }
                }
            }

            // HUD seam: give features a closure that calls the real RunnerHUD overlay.
            // Captured as [weak w] so the closure never extends the window's lifetime.
            ctx.surfaces.showHUD = { [weak w] symbol, message in
                guard let host = w?.contentView else { return }
                RunnerHUD.show(in: host, symbol: symbol, message: message)
            }

            // Timing seam: features (reformat, extraction, …) report completed op durations;
            // the status strip shows the most recent one briefly.
            ctx.surfaces.reportTiming = { [weak self] label, duration in
                self?.statusStrip?.showTiming(label: label, duration: duration)
            }

            // Overlay seam: background decoration features (grid, etc.) add plain subviews here.
            ctx.surfaces.overlayContainerView = { [weak w] in w?.contentView }

            // Editor trailing accessory seam: the minimap docks into this per-window slot.
            ctx.surfaces.editorTrailingContainer = { [weak minimapSlot] in minimapSlot }

            // Find-bar match highlighting seam (P11): paint matches on the rich editor.
            ctx.surfaces.setSearchHighlights = { [weak self] ranges, current in
                (self?.surface as? RichTextSurface)?.codeEditorView.setSearchHighlights(ranges, current: current)
            }
            ctx.surfaces.clearSearchHighlights = { [weak self] in
                (self?.surface as? RichTextSurface)?.codeEditorView.clearSearchHighlights()
            }
            ctx.surfaces.scrollToByteRange = { [weak self] range in
                self?.recordNavPosition()
                (self?.surface as? RichTextSurface)?.codeEditorView.selectAndScroll(toByteRange: range)
            }
            ctx.surfaces.editorSelectedText = { [weak self] in
                (self?.surface as? RichTextSurface)?.selectedText
            }
            ctx.surfaces.editorSelectedByteRange = { [weak self] in
                (self?.surface as? RichTextSurface)?.codeEditorView.selectedByteRange()
            }
            ctx.surfaces.editorSelectionOrCaretByteRange = { [weak self] in
                (self?.surface as? RichTextSurface)?.codeEditorView.selectionOrCaretByteRange()
            }
            // Multi-caret seam (P10): ⌘D / ⌘⇧L act directly on the rich editor's NSTextView.
            ctx.surfaces.addNextCaretMatch = { [weak self] in
                (self?.surface as? RichTextSurface)?.codeEditorView.addNextOccurrenceOfSelection()
            }
            ctx.surfaces.selectAllCaretMatches = { [weak self] in
                (self?.surface as? RichTextSurface)?.codeEditorView.selectAllOccurrencesOfSelection()
            }
            // Surround-selection seam (ported from the legacy app): wraps every active
            // selection in the given delimiter pair, directly on the rich editor's NSTextView.
            ctx.surfaces.surroundSelections = { [weak self] begin, end in
                (self?.surface as? RichTextSurface)?.codeEditorView.surroundSelections(begin: begin, end: end)
            }
            ctx.surfaces.setSearchStatus = { [weak self] text in
                self?.statusStrip?.setSearchInfo(text)
            }
            ctx.surfaces.setEditorTopInset = { [weak self] inset in
                guard let sv = (self?.surface as? RichTextSurface)?.codeEditorView.scrollView else { return }
                if inset > 0 {
                    sv.automaticallyAdjustsContentInsets = false
                    sv.contentInsets.top = inset
                    sv.scrollerInsets.top = inset
                } else {
                    sv.contentInsets.top = 0
                    sv.scrollerInsets.top = 0
                    sv.automaticallyAdjustsContentInsets = true
                }
            }

            // Editor-pane overlay seam: the P29 image preview mounts over the hex/text area here.
            ctx.surfaces.editorPaneOverlay = { [weak centerContainer] in centerContainer }

            // Contextual image-toggle seam: the image feature asks us to show/hide the toolbar
            // switcher. Reset it to hidden now so an in-place navigator switch to a non-image
            // document drops a stale switcher; the feature re-adds it if this doc is an image.
            ctx.surfaces.setImageToggle = { [weak self] available, showingImage in
                self?.setImageToggleAvailable(available, showingImage: showingImage)
            }
            setImageToggleAvailable(false, showingImage: false)

            // Contextual read-mode toggle seam (P33): same lifecycle as the image switcher —
            // reset on wire, the Markdown feature re-adds it when this document is Markdown.
            ctx.surfaces.setReadModeToggle = { [weak self] available, reading in
                self?.setReadModeToggleAvailable(available, reading: reading)
            }
            setReadModeToggleAvailable(false, reading: false)

            // Wire scroll seam so features (Minimap, etc.) can track and drive scrolling.
            // ctx is a struct; capture ctx.surfaces (WindowSurfaces class) weakly instead.
            //
            // scrollFraction = clipY / (docH − clipH)  → thumb position (0…1)
            // visibleFraction = clipH / docH           → thumb *height* (fraction of doc on screen)
            let surfaces = ctx.surfaces
            // Compute (scroll, visible) from a scroll view — shared by the push notification and
            // the pull seam so both report identical geometry.
            func metrics(of sv: NSScrollView) -> (scroll: CGFloat, visible: CGFloat) {
                let clipY = sv.contentView.bounds.origin.y
                let docH  = sv.documentView?.frame.height ?? 1
                let clipH = sv.contentSize.height
                let scroll = clipH >= docH ? 0 : clipY / max(1, docH - clipH)
                let visible = docH > 0 ? clipH / docH : 1
                return (max(0, min(1, scroll)), max(0, min(1, visible)))
            }
            if let vp = sf as? ViewportSurface {
                let sv = vp.scrollView
                sv.contentView.postsBoundsChangedNotifications = true
                NotificationCenter.default.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: sv.contentView,
                    queue: .main
                ) { [weak surfaces, weak sv] _ in
                    MainActor.assumeIsolated {
                        guard let surfaces, let sv else { return }
                        let m = metrics(of: sv)
                        surfaces.onScrollChange?(m.scroll, m.visible)
                    }
                }
                surfaces.editorViewportMetrics = { [weak sv] in
                    guard let sv else { return (0, 1) }
                    return metrics(of: sv)
                }
                surfaces.scrollToFraction = { [weak sv] fraction in
                    guard let sv else { return }
                    let docH = sv.documentView?.frame.height ?? 0
                    let clipH = sv.contentSize.height
                    let newY = max(0, fraction) * max(0, docH - clipH)
                    let currentX = sv.contentView.bounds.origin.x
                    sv.contentView.scroll(to: CGPoint(x: currentX, y: newY))
                    sv.reflectScrolledClipView(sv.contentView)
                }
                surfaces.currentFontSize = { 13 }
                surfaces.setScrollerVisible = { [weak sv] visible in sv?.hasVerticalScroller = visible }
            }
            if let rich = sf as? RichTextSurface {
                let tv = rich.textView
                if let sv = tv.enclosingScrollView {
                    sv.contentView.postsBoundsChangedNotifications = true
                    NotificationCenter.default.addObserver(
                        forName: NSView.boundsDidChangeNotification,
                        object: sv.contentView,
                        queue: .main
                    ) { [weak surfaces, weak sv] _ in
                        MainActor.assumeIsolated {
                            guard let surfaces, let sv else { return }
                            let m = metrics(of: sv)
                            surfaces.onScrollChange?(m.scroll, m.visible)
                        }
                    }
                    surfaces.editorViewportMetrics = { [weak sv] in
                        guard let sv else { return (0, 1) }
                        return metrics(of: sv)
                    }
                    surfaces.scrollToFraction = { [weak tv] fraction in
                        guard let tv, let sv = tv.enclosingScrollView else { return }
                        let docH = sv.documentView?.frame.height ?? 0
                        let clipH = sv.contentSize.height
                        let newY = max(0, fraction) * max(0, docH - clipH)
                        let currentX = sv.contentView.bounds.origin.x
                        sv.contentView.scroll(to: CGPoint(x: currentX, y: newY))
                        sv.reflectScrolledClipView(sv.contentView)
                    }
                    surfaces.currentFontSize = { [weak tv] in tv?.font?.pointSize ?? 13 }
                    surfaces.setScrollerVisible = { [weak sv] visible in sv?.hasVerticalScroller = visible }
                }
                surfaces.currentLineMetrics = { [weak rich] in
                    guard let editor = rich?.codeEditorView else { return (round(13 * 1.30), 10) }
                    return (editor.effectiveLineHeight, editor.effectiveTopInset)
                }
            }

            // Wire ported features to this document's per-window seams (lifecycle, buffer,
            // decorations, surfaces). `info` is re-read on demand so it always reflects the
            // current file URL / display name (e.g. after a Save As).
            FeatureBootstrap.wireDocument(ctx, info: { [weak self] in
                FeatureDocumentInfo(url: self?.fileURL, displayName: self?.displayName)
            })

            if ProcessInfo.processInfo.environment["EDITOR_DEMO_ADDON"] == "1" {
                DemoAddon.wireDocument(ctx: ctx, wc: self)
            }
        }

        // Per-window open time — the document's real load-to-ready duration, shown in the
        // status strip (replaces the app-level launch badge for this window).
        if let start = openStart {
            openStart = nil
            statusStrip?.showTiming(label: "Opened", duration: CFAbsoluteTimeGetCurrent() - start)
        }
    }

    /// Paint the window background (which the transparent editor shows through) from a theme.
    /// An explicit `theme.background` wins; otherwise — the default light/dark themes carry
    /// none — we use the dynamic system editor background so it tracks the active appearance
    /// (white in Light, near-black in Dark) instead of keeping a stale colour from whatever
    /// theme was active before.
    @MainActor
    /// Surfaces the status strip's timing display for callers outside this controller
    /// (e.g. `AppDelegate.downloadMoreFonts`, which has no other per-window UI to report to).
    func showStatusTiming(label: String, duration: TimeInterval) {
        statusStrip?.showTiming(label: label, duration: duration)
    }

    /// Apply an editor font to whichever surface this window is showing (rich NSTextView tier
    /// via `codeEditor`, or the huge-file viewport tier). Called from `applyEditorFontToAll`.
    func applyEditorFont(_ font: NSFont) {
        codeEditor?.applyEditorFont(font)
        (surface as? ViewportSurface)?.applyFont(font)
        (surface as? LargeTextSurface)?.applyFont(font)
    }

    private func applyThemeBackground(_ theme: Theme, to w: NSWindow) {
        if let bg = theme.background {
            w.backgroundColor = NSColor(bg)
        } else {
            w.backgroundColor = .textBackgroundColor
        }
        w.isOpaque = true
    }

    @MainActor
    private func wireStatusChips(appCtx: AppContext) {
        guard let strip = statusStrip else { return }
        let chips = appCtx.status.allChips()
        strip.updateHostChips(chips)
        Task { [weak strip] in
            for await _ in appCtx.status.changes {
                let updated = appCtx.status.allChips()
                await MainActor.run { strip?.updateHostChips(updated) }
            }
        }
    }

    @MainActor
    private func performAutosave() {
        guard let url = fileURL, let sf = surface else { return }
        Task.detached {
            let snap = await sf.saveSnapshot()
            switch snap {
            case .string(let text):
                let data = Data(text.utf8)
                try? data.write(to: AutosaveStore.url(for: url), options: .atomic)
            case .buffer:
                break // viewport autosave: skip (PRP-13 will handle streaming autosave)
            case .rawBytes:
                break // image tier: read-only, nothing to autosave
            }
        }
    }

    // MARK: - Text-Model Bridge (P00)

    /// Throttled mirror of the NSTextView into `ctx.buffer` (+ change-stream notify).
    /// Coalesces bursts: while one sync is pending, further edits fold into it, and the
    /// pending task reads the *latest* text at fire time — so even continuous typing keeps
    /// the buffer within ~100 ms of the editor without ever blocking a keystroke.
    @MainActor
    private func scheduleBufferMirror(_ ctx: DocumentContext) {
        guard !mirrorScheduled else { return }
        mirrorScheduled = true
        mirrorTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self else { return }
            self.mirrorScheduled = false
            guard let text = self.surface?.liveText else { return }
            await self.performMirror(ctx, text: text)
        }
    }

    /// Force the buffer to match the editor *now* (awaited). Called before close/save so the
    /// Drafts archiver — which fires on `.willClose` and reads `ctx.buffer` — never sees
    /// stale text, even if the user types and immediately closes the window.
    @MainActor
    private func flushMirror(_ ctx: DocumentContext) async {
        mirrorTask?.cancel()
        mirrorScheduled = false
        guard let text = surface?.liveText else { return }
        await performMirror(ctx, text: text)
    }

    /// Whole-document replace of the buffer plus a coarse change event. Correct and cheap on
    /// the rich tier (small/normal files only — huge files route to the viewport surface,
    /// whose `liveText` is nil, so this never rebuilds a large piece-table). The rich surface
    /// never edits through `EditSession` (typing uses the NSTextView's own undo), so mutating
    /// the shared buffer here cannot desync editor/search state. Precise per-edit ranges are
    /// the P00 fast-follow (via `NSTextStorageDelegate.didProcessEditing`).
    @MainActor
    private func performMirror(_ ctx: DocumentContext, text: String) async {
        let oldLen = await ctx.buffer.byteLength
        // Convert the whole document to UTF-8 off the main thread — on a large rich file this
        // allocation is non-trivial and must never block typing. The buffer applyBatch already
        // runs on the buffer actor (off main).
        let newBytes = await Task.detached(priority: .utility) { Array(text.utf8) }.value
        try? await ctx.buffer.applyBatch([Edit(range: 0..<oldLen, replacement: newBytes)])
        // The buffer is now current — emit the precise per-edit changes captured since the
        // last flush so observers that read ctx.buffer see consistent state. The stream
        // coalesces them into one batch; append order (= edit order) is preserved. Empty on
        // a no-op flush (e.g. a close with no unsynced edits).
        guard !pendingChanges.isEmpty else { return }
        let batch = pendingChanges
        pendingChanges.removeAll(keepingCapacity: true)
        for change in batch { ctx.changes.yield(change) }
    }

    @MainActor
    private func handleFileChange(_ change: FileChange) {
        switch change {
        case .modified, .deleted, .renamed:
            inlineBanner?.showExternalChange(
                onReload: { [weak self] in self?.reloadFromDisk() },
                onKeep: { [weak self] in self?.inlineBanner?.hide() }
            )
        case .attributesChanged:
            break
        }
    }

    @MainActor
    func reloadFromDisk() {
        guard let url = fileURL else { return }
        inlineBanner?.hide()
        Task { await loadContent(url: url) }
    }

    func windowWillClose(_ n: Notification) {
        docContext?.lifecycle.emit(.willClose)
        lifecycleTask?.cancel()
        themeTask?.cancel()
        autosaveTask?.cancel()
        mirrorTask?.cancel()
        writebackTask?.cancel()
        idleAutosaveTask?.cancel()
        if let token = inspectorToken { docContext?.surfaces.unmount(token) }
        watchTask?.cancel()
        onClose()
    }

    /// Save immediately when the window loses focus — don't wait for the periodic autosave
    /// tick if the user just switched away.
    func windowDidResignKey(_ n: Notification) {
        idleAutosaveTask?.cancel()
        performAutosave()
    }

    /// Save 5s after the last edit if the window stays untouched — same idea as
    /// `windowDidResignKey`, for the case where the user just stops typing without switching
    /// windows. Cancelled/rescheduled on every keystroke via `onTextChange`.
    private func scheduleIdleAutosave() {
        idleAutosaveTask?.cancel()
        idleAutosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            await MainActor.run { self?.performAutosave() }
        }
    }

    func windowShouldClose(_ s: NSWindow) -> Bool {
        // Draft-first: never prompt. Before teardown we flush the text-model mirror so the
        // Drafts feature — which archives on the willClose lifecycle event (emitted in
        // windowWillClose) by reading ctx.buffer — sees the *final* text, even if the user
        // typed and immediately hit close. File-backed dirty documents are then saved
        // silently; untitled scratches fall through to archive-on-close.
        guard let ctx = docContext else { return true }
        Task { @MainActor in
            await flushMirror(ctx)
            if isDirty, fileURL != nil {
                do {
                    try await saveDocument()
                } catch {
                    // Save failed (locked file, read-only volume, vanished path…) — closing
                    // now would silently discard the edits. Keep the window open and say why.
                    let alert = NSAlert()
                    alert.messageText = "Couldn't save \"\(fileURL?.lastPathComponent ?? "document")\""
                    alert.informativeText = "\(error.localizedDescription)\n\nThe window stays open so your changes aren't lost."
                    alert.addButton(withTitle: "OK")
                    if let w = window {
                        alert.beginSheetModal(for: w, completionHandler: nil)
                    } else {
                        alert.runModal()
                    }
                    return
                }
            }
            s.close()
        }
        return false
    }

    func presentSaveReview() async -> SaveReview {
        await withCheckedContinuation { cont in
            let alert = NSAlert()
            alert.messageText = "Save changes to \"\(fileURL?.lastPathComponent ?? "Untitled")\"?"
            alert.informativeText = "Your changes will be lost if you don't save them."
            alert.addButton(withTitle: "Save")
            alert.addButton(withTitle: "Don't Save")
            alert.addButton(withTitle: "Cancel")
            if let w = window {
                alert.beginSheetModal(for: w) { r in
                    switch r {
                    case .alertFirstButtonReturn: cont.resume(returning: .save)
                    case .alertSecondButtonReturn: cont.resume(returning: .discard)
                    default: cont.resume(returning: .cancel)
                    }
                }
            } else {
                switch alert.runModal() {
                case .alertFirstButtonReturn: cont.resume(returning: .save)
                case .alertSecondButtonReturn: cont.resume(returning: .discard)
                default: cont.resume(returning: .cancel)
                }
            }
        }
    }

    func saveDocument() async throws {
        guard let url = fileURL else {
            try await saveAs(); return
        }
        guard let sf = surface else {
            try await saveAs(); return
        }
        let saveStart = CFAbsoluteTimeGetCurrent()
        docContext?.lifecycle.emit(.willSave)
        let snap = await sf.saveSnapshot()
        switch snap {
        case .string(let text):
            let data = Data(text.utf8)
            try data.write(to: url, options: .atomic)
        case .buffer(let buf):
            // Stream piece table to AtomicWriter in chunks — never a giant String
            let chunkSize = 256 * 1024
            let total = await buf.byteLength
            let dir = url.deletingLastPathComponent()
            let tmp = dir.appendingPathComponent(".\(UUID().uuidString).tmp")
            guard let stream = OutputStream(url: tmp, append: false) else {
                throw FileKitError.saveFailed(url, posixErrno: 0)
            }
            stream.open()
            var off = 0
            var writeErr: Error? = nil
            while off < total {
                let end = min(off + chunkSize, total)
                let bytes: [UInt8]
                do { bytes = try await buf.read(byteRange: off..<end) }
                catch { writeErr = error; break }
                let written = bytes.withUnsafeBytes { ptr -> Int in
                    guard let base = ptr.baseAddress else { return 0 }
                    return stream.write(base.assumingMemoryBound(to: UInt8.self), maxLength: ptr.count)
                }
                if written < 0 { writeErr = FileKitError.saveFailed(url, posixErrno: 0); break }
                off = end
            }
            stream.close()
            if let err = writeErr {
                try? FileManager.default.removeItem(at: tmp)
                throw err
            }
            try FileManager.default.moveItem(at: tmp, to: url)
        case .rawBytes(let data):
            // Byte-exact passthrough — e.g. a picture, whose backing DocumentBuffer has
            // already been through the decode/LF-normalize pipeline and is not the real bytes.
            try data.write(to: url, options: .atomic)
        }
        window?.isDocumentEdited = false
        docContext?.lifecycle.emit(.didSave)
        statusStrip?.showTiming(label: "Saved", duration: CFAbsoluteTimeGetCurrent() - saveStart)
    }

    @objc func saveCurrentDocument() {
        Task {
            do { try await saveDocument() } catch {
                // ⌘S must never fail silently — a locked file or read-only volume would
                // otherwise look saved while the bytes never hit disk.
                docContext?.surfaces.showHUD?("exclamationmark.triangle", "Save failed: \(error.localizedDescription)")
            }
        }
    }

    @objc func revertCurrentDocument() {
        guard let url = fileURL else { return }
        Task { await loadContent(url: url) }
        window?.isDocumentEdited = false
    }

    /// Hard ceiling for how much of the buffer we sample when detecting an untitled draft's
    /// language for the Save As panel — same bound the run/archive paths use.
    private static let maxSaveAsSampleBytes = 1 << 18  // 256 KB

    private func saveAs() async throws {
        guard let w = window else { return }
        let panel = NSSavePanel()
        if let url = fileURL {
            // Real file being re-saved elsewhere — keep today's behaviour untouched.
            panel.nameFieldStringValue = url.lastPathComponent
        } else {
            // Untitled scratch: reuse the SAME language/extension detection that auto-archiving
            // already settled on, so the user isn't retyping a name+extension by hand (and can't
            // pick an extension that disagrees with the archived draft). Falls back gracefully to
            // a bare "Untitled" if detection yields nothing.
            let (bareName, detectedExt) = await suggestedSaveAsName()
            panel.nameFieldStringValue = bareName
            if let ext = detectedExt,
               let type = UTType(filenameExtension: ext) {
                // Lets the panel enforce/append the right extension automatically.
                panel.allowedContentTypes = [type]
            }
        }
        let response = await withCheckedContinuation { cont in
            panel.beginSheetModal(for: w) { cont.resume(returning: $0) }
        }
        guard response == .OK, let url = panel.url else { return }
        fileURL = url
        window?.title = url.lastPathComponent
        window?.representedURL = url
        try await saveDocument()
    }

    /// For an untitled scratch, sample the buffer, detect its language via the same
    /// `DraftLanguageGuesser` used by auto-archiving, and derive a bare (extension-less)
    /// name plus the canonical extension. Returns `("Untitled", nil)` whenever the buffer
    /// is empty/oversized or detection is inconclusive — never crashes, never blocks save.
    private func suggestedSaveAsName() async -> (name: String, ext: String?) {
        let fallback = ("Untitled", String?.none)
        guard let ctx = docContext else { return fallback }
        let length = await ctx.buffer.byteLength
        guard length > 0, length <= Self.maxSaveAsSampleBytes else { return fallback }
        guard let text = try? await ctx.buffer.readString(byteRange: 0..<length),
              text.contains(where: { !$0.isWhitespace }) else { return fallback }

        let language = DraftLanguageGuesser.guess(content: text)
        let ext = language.flatMap { DraftLanguageGuesser.fileExtension(for: $0) }

        // A bare name (no extension) — the panel appends the extension from allowedContentTypes.
        let slug = DraftNaming.slug(fromContent: text)
        let name = slug.isEmpty ? "Untitled" : slug
        return (name, ext)
    }

    @objc func toggleSoftWrap() {}

    // MARK: — Per-window jump history (⌃⌘←/⌃⌘→)

    private func recordNavPosition() {
        guard let sf = surface as? RichTextSurface else { return }
        navBackStack.append(sf.codeEditorView.selectionOrCaretByteRange().lowerBound)
        // Every Find Next / results click / Go to Line pushes here — cap the history so a
        // long search session can't grow the stack indefinitely.
        if navBackStack.count > 200 { navBackStack.removeFirst(navBackStack.count - 200) }
        navForwardStack.removeAll()
    }

    @objc func navigateBack() {
        guard let sf = surface as? RichTextSurface, let target = navBackStack.popLast() else { return }
        navForwardStack.append(sf.codeEditorView.selectionOrCaretByteRange().lowerBound)
        sf.codeEditorView.selectAndScroll(toByteRange: target..<target)
    }

    @objc func navigateForward() {
        guard let sf = surface as? RichTextSurface, let target = navForwardStack.popLast() else { return }
        navBackStack.append(sf.codeEditorView.selectionOrCaretByteRange().lowerBound)
        sf.codeEditorView.selectAndScroll(toByteRange: target..<target)
    }

    // MARK: — File lock/unlock

    /// Flips the file's Finder "locked" flag on disk and mirrors it into the text view's
    /// editability — a locked file can be viewed but not typed into, matching Finder's own
    /// meaning of "locked" (not a separate app-only concept).
    @objc func toggleFileLock() {
        guard var url = fileURL else { return }
        do {
            var values = try url.resourceValues(forKeys: [.isUserImmutableKey])
            let newLocked = !(values.isUserImmutable ?? false)
            values.isUserImmutable = newLocked
            try url.setResourceValues(values)
            (surface as? RichTextSurface)?.codeEditorView.textView.isEditable = !newLocked
            // Lock at the edit layer too: isEditable only gates AppKit's own input paths —
            // command-driven edits (comment toggle, line ops, snippets, replace-all) go
            // through EditSession.applyCompound and would otherwise bypass the lock.
            docContext?.editor.isReadOnly = newLocked
            docContext?.surfaces.showHUD?(newLocked ? "lock.fill" : "lock.open.fill",
                                          newLocked ? "Locked" : "Unlocked")
        } catch {
            docContext?.surfaces.showHUD?("exclamationmark.triangle", "Couldn't change lock state")
        }
    }

    @objc func toggleLeftPanel(_ sender: Any?) {
        guard let li = leftItem else { return }
        li.animator().isCollapsed.toggle()
    }

    /// The folder this window is rooted at when in *project mode* (a folder is open in the
    /// sidebar navigator), or `nil` for a plain draft/single-file window. Same test the
    /// `isReusableEmpty` reuse check uses to tell a real folder window apart.
    var projectRootURL: URL? { navigatorVC?.rootURL }

    /// Project-mode **New File**: if this window has a folder open, ask for a file name, create
    /// an empty file inside the project root, open it for editing, and refresh the tree.
    /// Returns `true` if it handled the request (project mode); `false` means "not a project
    /// window — the caller should fall back to a blank draft" (today's behaviour, unchanged).
    @MainActor
    func newFileInProject() -> Bool {
        guard let root = projectRootURL, window != nil else { return false }
        promptNewFileName(in: root, initial: "")
        return true
    }

    /// Present the filename sheet and, on confirm, validate + create the file. Re-presents
    /// itself (seeded with the typed name) after an error so the user can correct and retry;
    /// Cancel does nothing (no file created, no window opened).
    @MainActor
    private func promptNewFileName(in root: URL, initial: String) {
        guard let w = window else { return }
        let alert = NSAlert()
        alert.messageText = "New File in “\(root.lastPathComponent)”"
        alert.informativeText = "Enter a name for the new file."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "untitled.txt"
        field.stringValue = initial
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        // Focus the text field so the user can type immediately.
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: w) { [weak self] response in
            guard let self else { return }
            guard response == .alertFirstButtonReturn else { return }   // Cancel → nothing
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty {
                self.retryNewFile(in: root, name: initial, message: "Please enter a file name.")
                return
            }
            // A single filename only — never a path. "/" is the path separator; ":" is the
            // legacy HFS separator Finder still forbids in names.
            if name.contains("/") || name.contains(":") {
                self.retryNewFile(in: root, name: name,
                                  message: "A file name can’t contain “/” or “:”.")
                return
            }
            let target = root.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) {
                self.retryNewFile(in: root, name: name,
                                  message: "“\(name)” already exists in this folder. Choose a different name.")
                return
            }
            guard FileManager.default.createFile(atPath: target.path, contents: Data()) else {
                self.retryNewFile(in: root, name: name, message: "Couldn’t create “\(name)”.")
                return
            }
            // Show it in the tree at once (don't wait for the 0.4s watcher debounce), then open
            // it for editing through the same in-place pipeline a navigator click uses.
            self.navigatorVC?.reloadNow()
            self.openFromNavigator(target)
        }
    }

    /// Report why the create failed, then re-open the name sheet seeded with the typed name.
    @MainActor
    private func retryNewFile(in root: URL, name: String, message: String) {
        guard let w = window else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn’t Create File"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.beginSheetModal(for: w) { [weak self] _ in
            // Hop a runloop turn so the first sheet is fully dismissed before the next appears.
            DispatchQueue.main.async { self?.promptNewFileName(in: root, initial: name) }
        }
    }

    /// Handle a click on a navigator row (legacy behaviour): a file opens *in this window's*
    /// editor pane — the folder tree stays put — instead of spawning a new window. Runs the
    /// open-router so office/binary files still extract; only true folders defer to the
    /// coordinator (a folder row in the tree just expands and never reaches here).
    func openFromNavigator(_ url: URL) {
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
            showNavigator(root: url)
            return
        }
        if url == fileURL { return }   // already showing it
        guard let ctx = coordinator?.appContext else {
            loadInPlace(url: url, displayName: nil)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let rt = CFAbsoluteTimeGetCurrent()
            let outcome = await ctx.openRouter.route(url)
            if traceOpen { fputs("[OPEN] openRouter.route took \(Int((CFAbsoluteTimeGetCurrent() - rt) * 1000))ms\n", stderr) }
            switch outcome {
            case .openText(let u):
                self.loadInPlace(url: u, displayName: nil)
            case .openTransformed(let temp, let name, _):
                self.loadInPlace(url: temp, displayName: name)
            case .openFolder(let folder, let focus, let name):
                self.coordinator?.openFolder(folder, focus: focus, displayName: name)
            case .handled:
                break
            }
        }
    }

    /// Replace this window's document with `url` in place, keeping the navigator. If another
    /// window already shows the file, bring that one forward instead.
    private func loadInPlace(url: URL, displayName name: String?) {
        if let ex = coordinator?.controllers.first(where: { $0 !== self && $0.fileURL == url }) {
            NSApp.activate(ignoringOtherApps: true)
            ex.window?.makeKeyAndOrderFront(nil)
            return
        }
        fileURL = url
        displayName = name
        window?.representedURL = url
        window?.title = name ?? url.lastPathComponent
        window?.isDocumentEdited = false
        Task { await loadContent(url: url) }
    }

    /// Point the sidebar navigator at a folder and reveal it (animated). Safe to call before
    /// the split view exists — the request is stashed and applied once `buildUI` runs.
    func showNavigator(root: URL) {
        guard let navigator = navigatorVC, let li = leftItem else {
            pendingNavigatorRoot = root
            return
        }
        navigator.setRoot(root)
        if li.isCollapsed {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                li.animator().isCollapsed = false
            }
        }
    }

    private func showOpenError(_ e: Error) {
        let alert = NSAlert(error: e)
        if let w = window { alert.beginSheetModal(for: w, completionHandler: nil) }
        else { alert.runModal() }
    }

    func showSaveError(_ e: Error) {
        let alert = NSAlert(error: e)
        if let w = window { alert.beginSheetModal(for: w, completionHandler: nil) }
        else { alert.runModal() }
    }

    override func encodeRestorableState(with coder: NSCoder) {
        super.encodeRestorableState(with: coder)
        if let url = fileURL, let bm = try? url.bookmarkData() {
            coder.encode(bm, forKey: "urlBookmark")
        }
    }

    static func restoreWindow(withIdentifier id: NSUserInterfaceItemIdentifier,
                              state: NSCoder,
                              completionHandler done: @escaping (NSWindow?, Error?) -> Void) {
        guard let bm = state.decodeObject(forKey: "urlBookmark") as? Data else {
            done(nil, nil); return
        }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bm, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            done(nil, nil); return
        }
        Task { @MainActor in
            if let del = AppDelegate.shared {
                del.openCoordinator.open(url: url)
                done(nil, nil)
            } else {
                done(nil, nil)
            }
        }
    }

    // Kept for HostKit/RenderKit compilation; surfaces own their views, so no editor is exposed here.
    var codeEditor: CodeEditorView? { nil }
}

// MARK: — Native unified toolbar (Apple HIG)

extension EditorWindowController: NSToolbarDelegate {
    private static let tbPin = NSToolbarItem.Identifier("pin")
    private static let tbNew = NSToolbarItem.Identifier("new")
    private static let tbOpen = NSToolbarItem.Identifier("open")
    private static let tbSave = NSToolbarItem.Identifier("save")
    private static let tbRun = NSToolbarItem.Identifier("run")
    private static let tbAppearance = NSToolbarItem.Identifier("appearance")
    private static let tbPalette = NSToolbarItem.Identifier("palette")
    private static let tbLeft = NSToolbarItem.Identifier("toggleLeft")
    private static let tbPeek = NSToolbarItem.Identifier("peek")
    private static let tbRead = NSToolbarItem.Identifier("readMode")
    private static let tbMerge = NSToolbarItem.Identifier("mergeAllWindows")

    func setupToolbar(_ w: NSWindow) {
        let tb = NSToolbar(identifier: "EditorToolbarV6")  // bumped to drop the redundant Find item (find is ⌘F/⌘R only)
        tb.delegate = self
        tb.displayMode = .iconOnly
        tb.allowsUserCustomization = true
        tb.autosavesConfiguration = true
        w.toolbar = tb
        w.toolbarStyle = .unified
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.tbLeft, Self.tbNew, Self.tbOpen, Self.tbSave, Self.tbRun, .flexibleSpace, Self.tbMerge, Self.tbPin, Self.tbAppearance, Self.tbPalette]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.tbLeft, Self.tbNew, Self.tbOpen, Self.tbSave, Self.tbRun, Self.tbPeek, Self.tbRead, Self.tbMerge, Self.tbPin, Self.tbAppearance, Self.tbPalette, .flexibleSpace, .space]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let app = AppDelegate.shared
        switch id {
        case Self.tbPin:        return pinItem(id)
        case Self.tbLeft:       return tbItem(id, "Navigator", "sidebar.leading", self, #selector(toggleLeftPanel(_:)))
        case Self.tbNew:        return tbItem(id, "New", "doc.badge.plus", app, #selector(AppDelegate.newDocument(_:)))
        case Self.tbOpen:       return tbItem(id, "Open", "folder", app, #selector(AppDelegate.openDocument(_:)))
        case Self.tbSave:       return tbItem(id, "Save", "square.and.arrow.down", self, #selector(saveCurrentDocument))
        case Self.tbRun:        return tbItem(id, "Run", "play.fill", app, #selector(AppDelegate.runCurrentDocument(_:)))
        case Self.tbPeek:       return peekItem(id)
        case Self.tbRead:       return readItem(id)
        case Self.tbMerge:      return tbItem(id, "Merge All Windows", "square.on.square", self, #selector(mergeAllWindowsAction(_:)))
        case Self.tbAppearance: return tbItem(id, "Toggle Appearance", "circle.lefthalf.filled", app, #selector(AppDelegate.toggleDarkMode(_:)))
        case Self.tbPalette:    return tbItem(id, "Command Palette", "command", app, #selector(AppDelegate.togglePalette(_:)))
        default:                return nil
        }
    }

    /// Pin-on-Top toolbar button — click to float this window above other apps, click to unpin.
    /// Shows a filled pin while pinned.
    private func pinItem(_ id: NSToolbarItem.Identifier) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = "Pin on Top"
        item.paletteLabel = "Pin on Top"
        item.toolTip = "Keep this window above other apps"
        item.image = NSImage(systemSymbolName: "pin", accessibilityDescription: "Pin on Top")
        item.target = self
        item.action = #selector(togglePin(_:))
        item.isBordered = true
        pinToolbarItem = item
        return item
    }

    /// Toggles whether this window floats above other apps, and reflects it in the button.
    @objc func togglePin(_ sender: Any?) {
        guard let w = window else { return }
        let pinned = (w.level != .floating)
        w.level = pinned ? .floating : .normal
        pinToolbarItem?.image = NSImage(
            systemSymbolName: pinned ? "pin.fill" : "pin",
            accessibilityDescription: "Pin on Top")
    }

    /// The CodeDraft logo (the app icon) shown at the leading edge of the toolbar.
    private func tbItem(_ id: NSToolbarItem.Identifier, _ label: String, _ symbol: String,
                        _ target: AnyObject?, _ action: Selector) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = label
        item.paletteLabel = label
        item.toolTip = label
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        item.target = target
        item.action = action
        item.isBordered = true
        return item
    }


    /// One-click "Merge All Windows" — folds every open document window into a single
    /// tabbed window, mirroring the standard Window-menu item / native window tabbing.
    /// Routed to the key window so it behaves identically to invoking it from the menu.
    @objc func mergeAllWindowsAction(_ sender: Any?) {
        (NSApp.keyWindow ?? window)?.mergeAllWindows(sender)
    }

    /// Hides the merge button's usefulness when there's nothing to merge: disabled
    /// while zero or one window is open.
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        guard item.itemIdentifier == Self.tbMerge else { return true }
        return NSApp.windows.filter(\.isVisible).count > 1
    }

    // MARK: - Contextual image switcher (P29)

    /// The Hex ⇄ Picture switcher — a stateful toolbar button that only exists while an image
    /// document is open. Its glyph reflects the current mode; clicking runs `hexImage.toggle`.
    private func peekItem(_ id: NSToolbarItem.Identifier) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = "Show Picture"
        item.paletteLabel = "Show Picture / Hex"
        item.toolTip = "Show Picture"
        item.image = NSImage(systemSymbolName: "photo", accessibilityDescription: "Show Picture")
        item.target = self
        item.action = #selector(togglePeek(_:))
        item.isBordered = true
        peekToolbarItem = item
        return item
    }

    @objc func togglePeek(_ sender: Any?) {
        AppDelegate.shared?.appContext.commands.command(id: "hexImage.toggle")?.run()
    }

    /// Show/hide a contextual toolbar switcher (Peek, Read Mode, …): when `available`, insert
    /// `id` just before Pin/Appearance if missing and refresh its glyph via `updateGlyph`; when
    /// not, remove it. Shared by every contextual toggle so the insert/remove/fallback-index
    /// logic lives in one place.
    private func setContextualToggle(_ id: NSToolbarItem.Identifier, available: Bool,
                                     updateGlyph: () -> Void) {
        guard let tb = window?.toolbar else { return }
        let present = tb.items.contains { $0.itemIdentifier == id }
        if available {
            if !present {
                let idx = tb.items.firstIndex { $0.itemIdentifier == Self.tbPin }
                    ?? tb.items.firstIndex { $0.itemIdentifier == Self.tbAppearance }
                    ?? tb.items.count
                tb.insertItem(withItemIdentifier: id, at: idx)
            }
            updateGlyph()
        } else if present, let idx = tb.items.firstIndex(where: { $0.itemIdentifier == id }) {
            tb.removeItem(at: idx)
        }
    }

    /// Show/hide the contextual switcher and set its glyph. Called via the `setImageToggle` seam
    /// by the image feature: `available` gates presence, `showingImage` picks hex-vs-picture glyph.
    func setImageToggleAvailable(_ available: Bool, showingImage: Bool) {
        setContextualToggle(Self.tbPeek, available: available) {
            self.updatePeekGlyph(showingImage: showingImage)
        }
    }

    private func updatePeekGlyph(showingImage: Bool) {
        let symbol = showingImage ? "chevron.left.forwardslash.chevron.right" : "photo"
        let tip = showingImage ? "Show Hex" : "Show Picture"
        peekToolbarItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        peekToolbarItem?.toolTip = tip
        peekToolbarItem?.label = tip
    }

    // MARK: - Contextual read-mode switcher (P33)

    /// The Read Mode switcher — a stateful toolbar button that only exists while a Markdown
    /// document is open. Its glyph reflects the current mode; clicking runs `markdown.readMode.toggle`.
    private func readItem(_ id: NSToolbarItem.Identifier) -> NSToolbarItem {
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = "Read Mode"
        item.paletteLabel = "Read Mode"
        item.toolTip = "Read Mode (⇧⌘M)"
        item.image = NSImage(systemSymbolName: "book", accessibilityDescription: "Read Mode")
        item.target = self
        item.action = #selector(toggleReadMode(_:))
        item.isBordered = true
        readToolbarItem = item
        return item
    }

    @objc func toggleReadMode(_ sender: Any?) {
        AppDelegate.shared?.appContext.commands.command(id: "markdown.readMode.toggle")?.run()
    }

    /// Show/hide the contextual switcher and set its glyph. Called via the `setReadModeToggle`
    /// seam by the Markdown feature: `available` gates presence, `reading` picks the glyph.
    func setReadModeToggleAvailable(_ available: Bool, reading: Bool) {
        setContextualToggle(Self.tbRead, available: available) {
            self.updateReadGlyph(reading: reading)
        }
    }

    private func updateReadGlyph(reading: Bool) {
        let symbol = reading ? "chevron.left.forwardslash.chevron.right" : "book"
        let tip = reading ? "Show Source (⇧⌘M)" : "Read Mode (⇧⌘M)"
        readToolbarItem?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        readToolbarItem?.toolTip = tip
        readToolbarItem?.label = reading ? "Show Source" : "Read Mode"
    }
}

// MARK: - ScratchRunProviding (run an untitled scratch via its archived draft)

extension EditorWindowController: ScratchRunProviding {

    /// Hard ceiling for how much of the buffer we read on the run path.
    private static let maxScratchRunBytes = 1 << 18  // 256 KB

    func runnableURL() async -> URL? {
        // Already backed by a file / draft → run it directly.
        if let url = fileURL { return url }

        guard let ctx = docContext else { return nil }
        let length = await ctx.buffer.byteLength
        guard length > 0, length <= Self.maxScratchRunBytes else { return nil }
        guard let text = try? await ctx.buffer.readString(byteRange: 0..<length),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        // Auto-detect language, name from content, and archive to the draft store.
        let languageName = DraftLanguageGuesser.guess(content: text)
        let slug = DraftNaming.slug(fromContent: text)
        let store = DraftStore.shared
        let url = store.allocateURL(title: slug)
        guard (try? store.write(text, to: url)) != nil else { return nil }

        adoptBackingURL(url, displayName: slug, languageName: languageName)
        return url
    }

    /// Promotes an untitled scratch to a draft-backed document: adopts the draft as the
    /// backing file (so Save/title/recents work) and applies the detected language to the
    /// status strip and — where the engine supports it — syntax highlighting.
    @MainActor
    private func adoptBackingURL(_ url: URL, displayName name: String, languageName: String?) {
        fileURL = url
        displayName = name
        window?.representedURL = url
        window?.title = name
        window?.isDocumentEdited = false
        statusStrip?.updateLanguage(languageName ?? "Plain Text")

        // Best-effort syntax highlighting for languages the highlight engine knows.
        if let languageName, let lang = Language.all.first(where: { $0.name == languageName }) {
            currentLanguage = lang
            let currentTheme = coordinator?.appContext?.theme.current ?? .defaultDark
            surface?.setSyntax(language: lang, theme: currentTheme)
        }
    }
}
