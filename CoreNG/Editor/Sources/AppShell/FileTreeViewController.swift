import AppKit
import FileKit
import HighlightKit

/// The sidebar folder navigator — a native `NSOutlineView`.
///
/// Why AppKit and not SwiftUI `OutlineGroup`: the SwiftUI list re-realised and re-walked the
/// whole tree on every re-render (theme change, selection, a watcher tick), which on a cloud
/// folder stalled the UI for seconds. `NSOutlineView` is lazy (it only asks for children of
/// expanded rows), opens a file on a single click, and the filesystem watcher reloads *only
/// when the listing actually changed* — so opening a file never loops back into a full rebuild.
@MainActor
final class FileTreeViewController: NSViewController {

    /// Called when the user activates a file row. Wired by AppShell to the open pipeline.
    var onOpenFile: ((URL) -> Void)?

    private var outlineView: NSOutlineView!
    private var scrollView: NSScrollView!
    private var titleLabel: NSTextField!
    private var headerIcon: NSImageView!

    private var rootNode: FileTreeNode?
    private var palette: NavigatorPalette = .system

    private var watchSource: DispatchSourceFileSystemObject?
    private var debounce: DispatchWorkItem?
    /// Last-seen top-level listing — used to ignore watcher ticks that don't change the folder
    /// (cloud providers churn metadata constantly; a rebuild on each would freeze the UI).
    private var lastListing: [String] = []
    /// Guard against re-entrant open when we drive selection programmatically.
    private var isRestoringSelection = false

    private static let cellID = NSUserInterfaceItemIdentifier("NavCell")

    // MARK: - View

    override func loadView() {
        let backing = NSVisualEffectView()
        backing.material = .sidebar
        backing.blendingMode = .behindWindow
        backing.state = .followsWindowActiveState

        // Header: folder icon + root name + options gear.
        headerIcon = NSImageView()
        headerIcon.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        headerIcon.symbolConfiguration = .init(pointSize: 11, weight: .regular)
        headerIcon.isHidden = true

        titleLabel = NSTextField(labelWithString: "Navigator")
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail

        let gear = NSButton()
        gear.bezelStyle = .inline
        gear.isBordered = false
        gear.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "Navigator options")
        gear.contentTintColor = .secondaryLabelColor
        gear.target = self
        gear.action = #selector(showOptions(_:))
        gear.setContentHuggingPriority(.required, for: .horizontal)

        let header = NSStackView(views: [headerIcon, titleLabel, NSView(), gear])
        header.orientation = .horizontal
        header.spacing = 6
        header.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 6, right: 10)
        header.setHuggingPriority(.required, for: .vertical)

        // Outline view.
        let ov = NSOutlineView()
        ov.style = .sourceList                  // set first: its setter touches row height/
                                                 // spacing defaults, which the explicit tuning
                                                 // below must win over, not the other way round
        ov.headerView = nil
        ov.backgroundColor = .clear
        ov.rowSizeStyle = .custom
        ov.rowHeight = 20                       // compact rows
        ov.intercellSpacing = NSSize(width: 0, height: 0)
        ov.indentationPerLevel = 12
        ov.usesAutomaticRowHeights = false
        ov.allowsEmptySelection = true
        ov.allowsMultipleSelection = false
        ov.autoresizesOutlineColumn = false
        ov.floatsGroupRows = false
        ov.dataSource = self
        ov.delegate = self
        ov.target = self
        ov.doubleAction = #selector(rowDoubleClicked)

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("main"))
        col.resizingMask = .autoresizingMask
        ov.addTableColumn(col)
        ov.outlineTableColumn = col
        self.outlineView = ov

        let sv = NSScrollView()
        sv.documentView = ov
        sv.drawsBackground = false
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        self.scrollView = sv

        let divider = NSBox()
        divider.boxType = .separator

        let stack = NSStackView(views: [header, divider, sv])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        sv.setContentHuggingPriority(.defaultLow, for: .vertical)

        backing.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: backing.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: backing.trailingAnchor),
            stack.topAnchor.constraint(equalTo: backing.topAnchor),
            stack.bottomAnchor.constraint(equalTo: backing.bottomAnchor),
        ])
        self.view = backing
    }

    // MARK: - Public API

    func setRoot(_ url: URL?) {
        rootNode = url.flatMap { FileTreeNode.root($0, includesHidden: FileTreeSettings.showHidden) }
        titleLabel.stringValue = url?.lastPathComponent ?? "Navigator"
        titleLabel.toolTip = url?.path
        headerIcon.isHidden = (url == nil)
        headerIcon.contentTintColor = palette.folder
        lastListing = readListing()
        outlineView?.reloadData()
        startWatching(url)
    }

    var rootURL: URL? { rootNode?.url }

    /// Force an immediate rebuild of the tree from disk — used right after creating a file in
    /// the project so the new row appears at once instead of waiting for the 0.4s watcher
    /// debounce. Preserves the current expansion state (same path as a watcher reload).
    func reloadNow() { reload(force: true) }

    /// Retint the tree's icon colours from the active editor theme (called on open + on switch).
    /// Cheap: no rebuild — just refresh the colours of the rows already on screen.
    func applyTheme(_ theme: Theme) {
        palette = NavigatorPalette(theme: theme)
        headerIcon?.contentTintColor = palette.folder
        retintVisibleRows()
    }

    // MARK: - Actions

    @objc private func rowDoubleClicked() {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileTreeNode else { return }
        if node.isDirectory {
            if outlineView.isItemExpanded(node) { outlineView.collapseItem(node) }
            else { outlineView.expandItem(node) }
        } else {
            onOpenFile?(node.url)
        }
    }

    @objc private func showOptions(_ sender: NSButton) {
        let menu = NSMenu()

        let hidden = NSMenuItem(title: "Show Hidden Files", action: #selector(toggleHidden), keyEquivalent: "")
        hidden.target = self
        hidden.state = FileTreeSettings.showHidden ? .on : .off
        menu.addItem(hidden)

        let iconMenu = NSMenu()
        for style in FileTreeIconStyle.allCases {
            let it = NSMenuItem(title: style.label, action: #selector(setIconStyle(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = style.rawValue
            it.state = (FileTreeSettings.iconStyle == style) ? .on : .off
            iconMenu.addItem(it)
        }
        let iconItem = NSMenuItem(title: "Icons", action: nil, keyEquivalent: "")
        iconItem.submenu = iconMenu
        menu.addItem(iconItem)

        menu.addItem(.separator())
        let refresh = NSMenuItem(title: "Refresh", action: #selector(refreshTree), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)
        if rootNode != nil {
            let reveal = NSMenuItem(title: "Reveal in Finder", action: #selector(revealRoot), keyEquivalent: "")
            reveal.target = self
            menu.addItem(reveal)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func toggleHidden() {
        FileTreeSettings.showHidden.toggle()
        setRoot(rootNode?.url)   // recreate with the new hidden setting
    }

    @objc private func setIconStyle(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let style = FileTreeIconStyle(rawValue: raw) {
            FileTreeSettings.iconStyle = style
            outlineView.reloadData()
        }
    }

    @objc private func refreshTree() { reload(force: true) }

    @objc private func revealRoot() {
        if let url = rootNode?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    // MARK: - Theme retint

    private func retintVisibleRows() {
        guard let ov = outlineView else { return }
        for row in 0..<ov.numberOfRows {
            guard let node = ov.item(atRow: row) as? FileTreeNode,
                  let cell = ov.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView
            else { continue }
            cell.imageView?.contentTintColor = FileIcon.color(for: node, palette: palette)
        }
    }

    // MARK: - Live filesystem watching (DispatchSource, non-recursive on the root)

    private func startWatching(_ url: URL?) {
        stopWatching()
        guard let url, (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { return }
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        source.setEventHandler { [weak self] in self?.scheduleReload() }
        source.setCancelHandler { close(fd) }
        source.resume()
        watchSource = source
    }

    private func stopWatching() {
        watchSource?.cancel(); watchSource = nil
        debounce?.cancel(); debounce = nil
    }

    /// Coalesce bursts, then reload **only if the top-level listing actually changed**. Cloud
    /// providers fire write/attr events constantly for unchanged folders — reloading on those
    /// is exactly the "click a file → 5s freeze, can't click again" loop. The listing is read
    /// off the main thread; the reload (main thread) runs only when something really changed.
    private func scheduleReload() {
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload(force: false) }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func reload(force: Bool) {
        let url = rootNode?.url                       // captured on the main actor
        let showHidden = FileTreeSettings.showHidden
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let listing = FileTreeViewController.listing(of: url, showHidden: showHidden)
            DispatchQueue.main.async {
                guard let self else { return }
                if !force && listing == self.lastListing { return }   // nothing changed → no rebuild
                self.lastListing = listing
                let expanded = self.expandedURLs()
                self.rootNode?.reload()
                self.outlineView.reloadData()
                self.reexpand(expanded)
            }
        }
    }

    /// Shallow top-level listing of `url` (names only) — pure, so it's safe off the main thread.
    private func readListing() -> [String] {
        FileTreeViewController.listing(of: rootNode?.url, showHidden: FileTreeSettings.showHidden)
    }

    nonisolated private static func listing(of url: URL?, showHidden: Bool) -> [String] {
        guard let url else { return [] }
        let opts: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil, options: opts)) ?? []
        return items.map { $0.lastPathComponent }.sorted()
    }

    private func expandedURLs() -> Set<URL> {
        var set = Set<URL>()
        for row in 0..<outlineView.numberOfRows {
            if let node = outlineView.item(atRow: row) as? FileTreeNode, outlineView.isItemExpanded(node) {
                set.insert(node.url)
            }
        }
        return set
    }

    private func reexpand(_ urls: Set<URL>) {
        guard !urls.isEmpty else { return }
        var changed = true
        while changed {
            changed = false
            for row in 0..<outlineView.numberOfRows {
                guard let node = outlineView.item(atRow: row) as? FileTreeNode,
                      node.isDirectory, urls.contains(node.url), !outlineView.isItemExpanded(node)
                else { continue }
                outlineView.expandItem(node)
                changed = true
                break   // row map shifted; restart the scan
            }
        }
    }

    deinit { watchSource?.cancel() }
}

// MARK: - Data source

extension FileTreeViewController: NSOutlineViewDataSource {

    private func children(of item: Any?) -> [FileTreeNode] {
        if item == nil { return rootNode?.children ?? [] }
        return (item as? FileTreeNode)?.children ?? []
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        (item as? FileTreeNode)?.isDirectory ?? false
    }
}

// MARK: - Delegate

extension FileTreeViewController: NSOutlineViewDelegate {

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? FileTreeNode else { return nil }

        let cell = outlineView.makeView(withIdentifier: Self.cellID, owner: self) as? NSTableCellView
            ?? makeCell()

        cell.textField?.stringValue = node.name
        cell.textField?.textColor = node.isHidden ? .secondaryLabelColor : .labelColor
        cell.textField?.alphaValue = node.isHidden ? 0.6 : 1

        switch FileTreeSettings.iconStyle {
        case .native:
            cell.imageView?.image = FileIcon.nativeIcon(for: node.url)
            cell.imageView?.contentTintColor = nil
        case .symbol:
            cell.imageView?.image = NSImage(systemSymbolName: FileIcon.symbolName(for: node),
                                            accessibilityDescription: nil)
            cell.imageView?.contentTintColor = FileIcon.color(for: node, palette: palette)
        }
        return cell
    }

    private func makeCell() -> NSTableCellView {
        let cell = NSTableCellView()
        cell.identifier = Self.cellID

        let image = NSImageView()
        image.translatesAutoresizingMaskIntoConstraints = false
        image.symbolConfiguration = .init(pointSize: 12, weight: .regular)
        cell.imageView = image
        cell.addSubview(image)

        let text = NSTextField(labelWithString: "")
        text.translatesAutoresizingMaskIntoConstraints = false
        text.font = .systemFont(ofSize: 12)
        text.lineBreakMode = .byTruncatingMiddle
        text.cell?.usesSingleLineMode = true
        cell.textField = text
        cell.addSubview(text)

        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 15),
            image.heightAnchor.constraint(equalToConstant: 15),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    /// Single-click (or arrow-key) selection opens a file in place; folders are left to the
    /// disclosure triangle / double-click so navigating with the keyboard doesn't fight you.
    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isRestoringSelection else { return }
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? FileTreeNode, !node.isDirectory
        else { return }
        onOpenFile?(node.url)
    }
}
