//
//  Document.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by nakamuxu on 2004-12-08.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
//  © 2014-2026 1024jp
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppKit
import Combine
import Synchronization
import SwiftUI
import UniformTypeIdentifiers
import OSLog
import ControlUI
import Defaults
import DocumentFile
import FileEncoding
import LineEnding
import StringUtils
import SyntaxFormat
import URLUtils

extension NSTextView: EditorCounter.Source { }


private extension Logger {
    /// Document open / memory diagnostics. `.notice`/`.error` so they persist in `log show`.
    static let document = Logger(subsystem: "com.coteditor.CotEditor", category: "document")
}

/// Current resident memory footprint of this process in bytes (0 if unavailable).
private func appMemoryFootprint() -> UInt64 {

    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

/// Bytes formatted as a compact MB string for logs.
private func mb(_ bytes: some BinaryInteger) -> String {
    String(format: "%.1f MB", Double(bytes) / 1_048_576)
}

/// Content length (characters) above which a document is treated as "large" — matches
/// `SyntaxController.maximumHighlightLength`, where syntax highlighting is switched off.
private let largeDocumentThreshold = 4_000_000


@Observable final class Document: DataDocument, AdditionalDocumentPreparing, EncodingChanging {
    
    // MARK: Notification Messages
    
    struct DidUpdateChangeMessage: NotificationCenter.MainActorMessage {
        
        typealias Subject = Document
    }
    
    
    // MARK: Enums
    
    private enum SerializationKey {
        
        static let allowsLossySaving = "allowsLossySaving"
        static let isEditable = "isEditable"
        static let isTransient = "isTransient"
        static let suppressesInconsistentLineEndingAlert = "suppressesInconsistentLineEndingAlert"
        static let syntax = "syntax"
        static let originalContentString = "originalContentString"
        static let encoding = "encoding"
        static let showsMarkdownPreview = "showsMarkdownPreview"
    }
    
    
    // MARK: Public Properties
    
    @objc var isEditable = true  { didSet { self.invalidateRestorableState() } }
    var isTransient = false  // untitled & empty document that was created automatically

    /// Whether a Markdown document is shown in rendered reading mode instead of editable code mode.
    private(set) var showsMarkdownPreview = false  { didSet { self.invalidateRestorableState() } }


    // MARK: Notifications

    /// Posted (object: the document) after the on-disk content baseline changes — i.e. after a read
    /// or revert, or an *explicit* save (not autosave) — so editors can refresh their change markers.
    static let didUpdateChangeBaselineNotification = Notification.Name("DocumentDidUpdateChangeBaseline")


    // MARK: Readonly Properties

    let textStorage = NSTextStorage()
    let syntaxController: SyntaxController
    let lineEndingScanner: LineEndingScanner
    let counter: EditorCounter
    private(set) var fileEncoding: FileEncoding
    private(set) var lineEnding: LineEnding  { didSet { self.lineEndingScanner.baseLineEnding = lineEnding } }
    private(set) var syntaxName: String
    private(set) var mode: Mode
    
    
    // MARK: Private Properties
    
    private let isInitialized: Mutex<Bool> = .init(false)
    private let readingEncoding: Mutex<String.Encoding?> = .init(nil)  // encoding to read document file
    private let fileData: Mutex<Data?> = .init(nil)
    private var shouldSaveEncodingXattr = true
    private var isExecutable = false
    private var isExternalUpdateAlertShown = false
    private var suppressesInconsistentLineEndingAlert = false
    private var allowsLossySaving = false
    private var saveOptions: SaveOptions?
    private let selectedRanges: Mutex<[NSRange]> = .init([])
    
    // temporal data used only within saving process
    private var lastSavedData: Data?
    private let lastAdditionalFileAttributes: Mutex<[String: any Sendable]> = .init([:])
    
    private var urlDetector: URLDetector?
    
    private var syntaxUpdateObserver: NotificationCenter.ObservationToken?
    private var textStorageObserver: AnyCancellable?
    private var defaultObservers: Set<AnyCancellable> = []

    /// Periodic autosave of untitled drafts into the persistent archive (see Draft Search, ⌘⇧K).
    private var draftAutosaveTimer: Timer?
    /// The archive file this draft session writes to — reused across autosaves to avoid duplicates.
    private var draftArchiveURL: URL?
    /// Content hash at the last successful draft autosave, to skip no-op writes.
    private var lastDraftSavedHash: Int?
    /// The caret/scroll position last written to (or restored from) the position xattr this
    /// session — used to skip no-op rewrites (PRP 35). Internal so `Document+LastPosition` can use it.
    var lastWrittenPosition: LastPosition?


    // MARK: Lifecycle
    
    override init() {
        
        // [caution] This method may be called from a background thread due to concurrent-opening.
        
        let lineEnding = LineEnding.allCases[safe: UserDefaults.standard[.lineEndCharCode]] ?? .lf
        
        self.fileEncoding = EncodingManager.shared.defaultEncoding
        self.lineEnding = lineEnding
        self.syntaxName = SyntaxName.none
        self.mode = .kind(.general)
        
        self.syntaxController = SyntaxController(textStorage: self.textStorage, syntax: Syntax.none, name: SyntaxName.none)
        self.lineEndingScanner = LineEndingScanner(textStorage: self.textStorage, lineEnding: lineEnding)
        self.counter = EditorCounter()
        
        super.init()
        
        self.counter.source = { [weak self] in self?.textView }
        self.counter.lineRangeCalculator = self.lineEndingScanner
        
        self.defaultObservers = [
            UserDefaults.standard.publisher(for: .autoLinkDetection, initial: true)
                .removeDuplicates()
                .sink { [unowned self] enabled in
                    self.urlDetector?.cancel()
                    // Layer A: skip detection on docs already over the threshold (Layer B in URLDetector handles later growth).
                    let underLimit = self.textStorage.length <= largeDocumentThreshold
                    if enabled, !underLimit { Logger.document.notice("URL detection skipped: \(self.textStorage.length, privacy: .public) chars > limit \(largeDocumentThreshold, privacy: .public)") }
                    self.urlDetector = (enabled && underLimit) ? URLDetector(textStorage: self.textStorage) : nil
                },
            UserDefaults.standard.publisher(for: .modes, initial: true)
                .sink { [weak self] _ in self?.invalidateMode() },
        ]
        
        self.syntaxUpdateObserver = NotificationCenter.default.addObserver(of: SyntaxManager.shared, for: DidManagerUpdateSettingMessage.self) { [weak self] message in
            guard message.change.old == self?.syntaxName else { return }
            self?.setSyntax(name: message.change.new ?? SyntaxName.none)
        }
    }
    
    
    override func encodeRestorableState(with coder: NSCoder, backgroundQueue queue: OperationQueue) {
        
        super.encodeRestorableState(with: coder, backgroundQueue: queue)
        
        coder.encode(self.allowsLossySaving, forKey: SerializationKey.allowsLossySaving)
        coder.encode(self.isEditable, forKey: SerializationKey.isEditable)
        coder.encode(self.isTransient, forKey: SerializationKey.isTransient)
        coder.encode(self.suppressesInconsistentLineEndingAlert, forKey: SerializationKey.suppressesInconsistentLineEndingAlert)
        coder.encode(self.syntaxName, forKey: SerializationKey.syntax)
        coder.encode(self.showsMarkdownPreview, forKey: SerializationKey.showsMarkdownPreview)

        // store unencoded string but only when incompatible
        if !self.canBeConverted() {
            coder.encode(self.textStorage.string, forKey: SerializationKey.originalContentString)
            coder.encode(Int(self.fileEncoding.encoding.rawValue), forKey: SerializationKey.encoding)
        }
    }
    
    
    override func restoreState(with coder: NSCoder) {
        
        super.restoreState(with: coder)
        
        if coder.containsValue(forKey: SerializationKey.allowsLossySaving) {
            self.allowsLossySaving = coder.decodeBool(forKey: SerializationKey.allowsLossySaving)
        }
        if coder.containsValue(forKey: SerializationKey.isEditable) {
            self.isEditable = coder.decodeBool(forKey: SerializationKey.isEditable)
        }
        if coder.containsValue(forKey: SerializationKey.isTransient) {
            self.isTransient = coder.decodeBool(forKey: SerializationKey.isTransient)
        }
        if coder.containsValue(forKey: SerializationKey.suppressesInconsistentLineEndingAlert) {
            self.suppressesInconsistentLineEndingAlert = coder.decodeBool(forKey: SerializationKey.suppressesInconsistentLineEndingAlert)
        }
        if let syntaxName = coder.decodeObject(of: NSString.self, forKey: SerializationKey.syntax) as? String {
            self.setSyntax(name: syntaxName)
        }
        
        if let string = coder.decodeObject(of: NSString.self, forKey: SerializationKey.originalContentString) as? String {
            self.textStorage.replaceCharacters(in: self.textStorage.range, with: string)
        }
        if coder.containsValue(forKey: SerializationKey.encoding) {
            let rawValue = coder.decodeInteger(forKey: SerializationKey.encoding)
            self.fileEncoding = FileEncoding(encoding: String.Encoding(rawValue: UInt(rawValue)))
        }
        // Restored after `setSyntax(name:)` above so the saved mode wins over the per-syntax seed.
        if coder.containsValue(forKey: SerializationKey.showsMarkdownPreview) {
            self.showsMarkdownPreview = coder.decodeBool(forKey: SerializationKey.showsMarkdownPreview)
        }
    }
    
    
    // MARK: Document Methods
    
    override nonisolated static var autosavesInPlace: Bool {
        
        // avoid changing the value while the application is running
        struct InitialValue { static let autosavesInPlace = UserDefaults.standard[.enablesAutosaveInPlace] }
        
        return InitialValue.autosavesInPlace
    }
    
    
    override static func canConcurrentlyReadDocuments(ofType: String) -> Bool {
        
        true
    }
    
    
    override func canAsynchronouslyWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) -> Bool {
        
        true
    }
    
    
    @ObservationIgnored override nonisolated var fileURL: URL? {
        
        didSet {
            Task { @MainActor [fileURL = self.fileURL] in
                self.synchronizeFileType(documentName: fileURL?.lastPathComponent)
                NotificationCenter.default.post(NSDocument.DidChangeFileURLMessage(), subject: self)
            }
        }
    }
    
    
    override func makeWindowControllers() {
        
        // -> The window controller already exists either when:
        //   - The window of a transient document was reused.
        //   - The document is a member of a DirectoryDocument.
        if self.windowController == nil {
            let windowController = DocumentWindowController(document: self)
            self.addWindowController(windowController)
            
            // avoid showing "edited" indicator in the close button when the content is empty
            if !Self.autosavesInPlace {
                self.textStorageObserver = NotificationCenter.default
                    .publisher(for: NSTextStorage.didProcessEditingNotification, object: self.textStorage)
                    .map { $0.object as! NSTextStorage }
                    .map(\.string.isEmpty)
                    .removeDuplicates()
                    .assign(to: \.isWhitePaper, on: windowController)
            }
            
            NotificationCenter.default.post(DidMakeWindowMessage(), subject: self)
        }
        
        self.applyContentToWindow()

        self.startDraftAutosavingIfNeeded()
    }


    /// Starts the once-per-document timer that snapshots untitled drafts into the archive.
    private func startDraftAutosavingIfNeeded() {

        guard self.draftAutosaveTimer == nil else { return }

        // Snapshot untitled scratch (API requests, commands, notes…) every minute so it's
        // always recoverable via Draft Search (⌘⇧K), even months later. `.common` mode keeps
        // it firing during menu/scroll tracking.
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.autosaveDraftIfNeeded() }
        }
        timer.tolerance = 10
        RunLoop.main.add(timer, forMode: .common)
        self.draftAutosaveTimer = timer
    }


    /// Whether this document should be archived as a draft: untitled scratch, or a file that
    /// *is* an archived draft reopened from Draft Search (so edits update it, never duplicate it).
    private var isDraftDocument: Bool {

        guard let fileURL = self.fileURL else { return true }  // untitled scratch
        return DraftManager.shared.isDraftURL(fileURL)
    }


    /// Binds a reopened draft to its own archive file so further saves overwrite it in place
    /// instead of minting a duplicate. No-op for untitled scratch (gets a file on first save).
    private func bindDraftArchiveURLIfNeeded() {

        guard self.draftArchiveURL == nil, let fileURL = self.fileURL, DraftManager.shared.isDraftURL(fileURL) else { return }
        self.draftArchiveURL = fileURL
    }


    /// Snapshots the current content to the draft archive when this is a non-empty draft whose
    /// content changed since the last write. Reuses one archive file per session (no duplicates).
    private func autosaveDraftIfNeeded() {

        guard self.isDraftDocument else { return }
        self.bindDraftArchiveURLIfNeeded()

        let content = self.textStorage.string
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let hash = content.hashValue
        guard hash != self.lastDraftSavedHash else { return }

        let title = self.draftTitle(for: content)
        let fileExtension = self.draftFileExtension
        Task {
            if let url = await DraftManager.shared.updateDraft(at: self.draftArchiveURL, content: content, title: title, fileExtension: fileExtension) {
                self.draftArchiveURL = url
                // Mark as saved only once the write lands and the archive URL is bound, so a
                // concurrent `flushDraftNow()` / `draftRunURL()` can't no-op on an unbound URL.
                self.lastDraftSavedHash = hash
            }
        }
    }


    /// Immediately and **synchronously** writes the current draft content to the archive.
    ///
    /// Used when the system is about to sleep, hibernate, lose power, or shut down (lid close,
    /// low battery, power off) — the 60-second timer would be too slow, so this guarantees the
    /// draft is on disk before the machine suspends. Best-effort; safe to call often.
    func flushDraftNow() {

        guard self.isDraftDocument else { return }
        self.bindDraftArchiveURLIfNeeded()

        let content = self.textStorage.string
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

        let hash = content.hashValue
        guard hash != self.lastDraftSavedHash else { return }

        let title = self.draftTitle(for: content)
        let fileExtension = self.draftFileExtension
        if let url = DraftManager.shared.updateDraftSynchronously(at: self.draftArchiveURL, content: content, title: title, fileExtension: fileExtension) {
            self.draftArchiveURL = url
            self.lastDraftSavedHash = hash
        }
    }


    /// The title used to name the draft archive file.
    ///
    /// A saved document keeps its real display name; an **untitled scratch** is named from a
    /// Unix slug derived from its content (PRP 29) so the archive reads `fetch-the-user-profile`
    /// instead of an anonymous `untitled`. See ``DraftNaming/slug(fromContent:maxLength:)``.
    private func draftTitle(for content: String) -> String {

        guard self.fileURL == nil else { return self.displayName ?? "untitled" }
        return DraftNaming.slug(fromContent: content)
    }


    /// The extension to use when minting a *new* draft archive file: the primary extension of the
    /// document's detected/active language (PRP 29) — e.g. `py`, `sh`, `js` — so the archived file
    /// reflects its language. Falls back to `md` (treat unrecognized plain text as Markdown) when
    /// the language is unknown. (A draft session that already has a bound archive URL keeps it;
    /// the extension is fixed at first write.)
    private var draftFileExtension: String {

        guard self.syntaxName != SyntaxName.none,
              let ext = (try? SyntaxManager.shared.setting(name: self.syntaxName))?.fileMap.extensions?.first,
              !ext.isEmpty
        else { return "md" }

        return ext.lowercased()
    }


    /// The outcome of a successful Paste-to-Draft capture, used to confirm it to the user.
    struct SnippetCapture {

        /// The content-derived slug the draft was named with.
        var slug: String

        /// The auto-detected language's display name, or `nil` when none was recognized.
        var languageName: String?
    }


    /// Paste-to-Draft (PRP 29): turns a freshly pasted/dropped snippet in an untitled scratch
    /// into a real, named, syntax-highlighted draft on disk — with zero user action.
    ///
    /// Safe to call on every large insertion: it no-ops unless this is untitled scratch holding
    /// real, snippet-sized content, so stray calls cost only a couple of cheap guards. The syntax
    /// detection runs only while the language is still unset, and the flush reuses the per-session
    /// archive file, so repeated calls never spawn duplicates.
    ///
    /// - Returns: A ``SnippetCapture`` describing what was captured (for user feedback), or `nil`
    ///   when nothing qualified.
    @discardableResult
    func captureSnippetIfNeeded() -> SnippetCapture? {

        guard self.fileURL == nil else { return nil }  // never touch a saved file the user opened

        let content = self.textStorage.string
        guard content.count >= 40 || content.contains("\n"),
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }

        // One-shot: if this exact content was already flushed, there's nothing new to capture or
        // announce. This makes the capture idempotent against the line-ending-normalization
        // re-entry of `shouldChangeText` (which would otherwise fire — and toast — twice).
        guard content.hashValue != self.lastDraftSavedHash else { return nil }

        // 1. Auto-detect the language from the content, but only while the syntax is still the
        //    "auto" default (untouched new-document syntax, e.g. "Plain Text", or "None") — never
        //    override a language the user picked by hand. First the built-in shebang/XML detector,
        //    then a conservative content heuristic for plain (no-shebang) snippets.
        var detectedLanguage: String?
        let autoSyntaxNames: Set<String> = [SyntaxName.none, UserDefaults.standard[.syntax]]
        if autoSyntaxNames.contains(self.syntaxName) {
            if let detected = SyntaxManager.shared.settingName(documentName: "", content: content) {
                detectedLanguage = detected
            } else if let guessed = DraftLanguageGuesser.guess(content: content) {
                detectedLanguage = guessed
            }
            if let detectedLanguage {
                self.setSyntax(name: detectedLanguage)
            }
        }

        // 2. Flush to the archive now (named via the content slug) so it's instantly recoverable
        //    and the Runner can act on a real file without waiting for the 60-second autosave tick.
        self.flushDraftNow()

        // Report only a genuinely detected language — never the default syntax — so the
        // confirmation toast reads "Python draft saved", not "Plain Text draft saved".
        return SnippetCapture(slug: DraftNaming.slug(fromContent: content), languageName: detectedLanguage)
    }


    /// For an untitled scratch draft, flushes the current content to the archive and returns that
    /// file URL so the Runner can run a real on-disk file (PRP 29).
    ///
    /// - Returns: The archive file URL, or `nil` when there is nothing runnable (empty content,
    ///   or a normal saved document that already has its own `fileURL`).
    func draftRunURL() -> URL? {

        guard self.fileURL == nil else { return nil }
        // Only run real, current content — never a stale archive file left behind after the
        // buffer was cleared (`flushDraftNow` no-ops on empty content but leaves `draftArchiveURL` set).
        guard !self.textStorage.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.flushDraftNow()
        return self.draftArchiveURL
    }


    override func addWindowController(_ windowController: NSWindowController) {
        
        assert(windowController is DocumentWindowController)
        
        super.addWindowController(windowController)
        
        self.windowController = windowController as? DocumentWindowController
    }
    
    
    override func removeWindowController(_ windowController: NSWindowController) {
        
        super.removeWindowController(windowController)
        
        if windowController == self.windowController {
            self.windowController = nil
            self.textStorageObserver = nil
        }
    }
    
    
    override func showWindows() {
        
        super.showWindows()
        
        self.windowController?.showWindow(nil)
    }
    
    
    override var windowForSheet: NSWindow? {
        
        super.windowForSheet ?? self.windowController?.window
    }
    
    
    override func revert(toContentsOf url: URL, ofType typeName: String) throws {
        
        // once force-close all sheets
        // -> Presented errors will be displayed again after the revert automatically. (since OS X 10.10)
        self.windowForSheet?.sheets.forEach { $0.close() }
        
        let selection = self.editorSelection
        
        try super.revert(toContentsOf: url, ofType: typeName)
        
        self.restoreEditorSelection(selection)
    }
    
    
    override func duplicate() throws -> NSDocument {
        
        let document = try super.duplicate() as! Document
        
        document.setSyntax(name: self.syntaxName)
        document.lineEnding = self.lineEnding
        document.fileEncoding = self.fileEncoding
        document.isExecutable = self.isExecutable
        
        return document
    }
    
    
    override nonisolated func read(from url: URL, ofType typeName: String) throws {
        
        // [caution] This method may be called from a background thread due to concurrent-opening.
        
        let openClock = ContinuousClock.now
        let memoryBefore = appMemoryFootprint()
        let data = try Data(contentsOf: url)  // FILE_READ

        Logger.document.notice("read begin: \(url.lastPathComponent, privacy: .public) — file \(mb(data.count), privacy: .public), mem \(mb(memoryBefore), privacy: .public)")

        let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))  // FILE_READ
        let extendedAttributes = ExtendedFileAttributes(dictionary: attributes)
        let isInitialized = self.isInitialized.withLock(\.self)
        let openOptions = PendingOpenOptions.options(for: url)
        
        let strategy: String.DecodingStrategy = {
            if let encoding = self.readingEncoding.withLock(\.self) ?? openOptions?.encoding {
                return .specific(encoding)
            }
            
            var encodingCandidates = EncodingManager.shared.fileEncodingCandidates
            if isInitialized {  // prioritize the current encoding
                let currentEncoding = DispatchQueue.syncOnMain { self.fileEncoding.encoding }
                encodingCandidates.insert(currentEncoding, at: 0)
            }
            
            return .automatic(.init(candidates: encodingCandidates,
                                    xattrEncoding: extendedAttributes.encoding,
                                    considersDeclaration: UserDefaults.standard[.referToEncodingTag]))
        }()
        
        let (string, fileEncoding) = try String.string(data: data, decodingStrategy: strategy)

        // Memory / large-file diagnostics in the unified log (Console: subsystem com.coteditor.CotEditor, category "document").
        if string.utf16.count > largeDocumentThreshold {
            Logger.document.error("LARGE FILE: \(url.lastPathComponent, privacy: .public) — \(string.utf16.count, privacy: .public) chars (> \(largeDocumentThreshold, privacy: .public)); syntax highlighting off, mem now \(mb(appMemoryFootprint()), privacy: .public)")
        }

        // .readingEncoding is only valid once
        self.readingEncoding.withLock { $0 = nil }
        
        // store file data in order to check the file content identity in `presentedItemDidChange()`
        self.fileData.withLock { $0 = data }
        
        // use file attributes only if `fileURL` exists
        // -> The passed-in `url` in this method can point to a file that isn't the real document file,
        //    for example on resuming an unsaved document.
        let fileAttributes = (self.fileURL != nil) ? FileAttributes(dictionary: attributes) : nil
        
        // set read values
        DispatchQueue.syncOnMain {
            if let fileAttributes {
                self.fileAttributes = fileAttributes
                self.isExecutable = fileAttributes.permissions.user.contains(.execute)
            }
            if let openOptions {
                self.isEditable = !openOptions.isReadOnly
            }
            
            // do not save `com.apple.TextEncoding` extended attribute if it doesn't exists
            self.shouldSaveEncodingXattr = (extendedAttributes.encoding != nil)
            
            if extendedAttributes.allowsInconsistentLineEndings {
                self.suppressesInconsistentLineEndingAlert = true
            }
            
            self.allowsLossySaving = false
            
            // `NSTextStorage` can still be locked while an IME composition is active during revert/reload.
            if let textView, textView.hasMarkedText() {
                textView.inputContext?.discardMarkedText()
            }
            self.textStorage.replaceCharacters(in: self.textStorage.range, with: string)

            let memoryAfter = appMemoryFootprint()
            Logger.document.notice("read done: \(url.lastPathComponent, privacy: .public) — mem \(mb(memoryAfter), privacy: .public) (Δ \(mb(Int64(memoryAfter) - Int64(memoryBefore)), privacy: .public))")
            Metrics.log.notice("file-open: \(url.lastPathComponent, privacy: .public) — \(Metrics.elapsedMS(since: openClock), privacy: .public) ms, \(mb(data.count), privacy: .public)")

            self.fileEncoding = fileEncoding
            self.lineEnding = self.lineEndingScanner.lineEndings.majorValue() ?? self.lineEnding  // keep default if no line endings are found
            
            // determine syntax (only on the first file open)
            if !isInitialized {
                if let syntaxName = SyntaxManager.shared.settingName(documentName: url.lastPathComponent, content: string) {
                    self.setSyntax(name: syntaxName)
                }
                self.isInitialized.withLock { $0 = true }
            }
            
            self.viewController?.invalidateStyleInTextStorage()

            // the buffer now matches the just-loaded file — re-baseline the change markers
            NotificationCenter.default.post(name: Self.didUpdateChangeBaselineNotification, object: self)
        }
    }


    override func data(ofType typeName: String) throws -> Data {
        
        // [caution] Despite lack of the `nonisolated` label, this method can be called from a background thread in async-saving.
        
        let fileEncoding = self.fileEncoding
        
        // get data from string to save
        // -> .data(using:allowLossyConversion:) never returns nil as long as allowLossyConversion is true.
        var data = self.textStorage.string
            .convertYenSign(for: fileEncoding.encoding)
            .data(using: fileEncoding.encoding, allowLossyConversion: true)!
        
        // reset `allowsLossySaving` flag if the compatibility issue is solved
        if self.allowsLossySaving, self.canBeConverted() {
            self.allowsLossySaving = false
        }
        
        self.unblockUserInteraction()
        
        // add UTF-8 BOM if needed
        if fileEncoding.withUTF8BOM {
            data.insert(contentsOf: Unicode.BOM.utf8.sequence, at: 0)
        }
        
        // keep to swap with `fileData` later, but only when succeed
        self.lastSavedData = data
        
        return data
    }
    
    
    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, completionHandler: @escaping ((any Error)?) -> Void) {
        
        // check if the content can be saved with the current text encoding
        guard saveOperation.isAutosaveElsewhere || self.allowsLossySaving || self.canBeConverted() else {
            let error = DocumentSavingError(.lossyEncoding(self.fileEncoding), attempter: self)
            return completionHandler(error)
        }
        
        // break undo grouping
        for textView in self.textViews {
            textView.breakUndoCoalescing()
        }
        
        // trim trailing whitespace if needed
        if self.isEditable, !saveOperation.isAutosave, let textView = self.textView as? EditorTextView, textView.isAutomaticWhitespaceTrimmingEnabled {
            textView.trimTrailingWhitespace()
        }
        
        // apply save panel options
        if let saveOptions {
            self.isExecutable = saveOptions.isExecutable
            self.saveOptions = nil
        }
        
        // modify place to create the elsewhere backup file to `~/Library/Autosaved Information/`
        var url = url
        if saveOperation == .autosaveElsewhereOperation, self.fileURL != nil, self.autosavedContentsFileURL == nil {
            url = Self.autosaveElsewhereURL(for: url)
        }
        
        // obtain the additional file attributes to save while the saving process remains on the main thread (2025-04, macOS 15)
        let additionalFileAttributes = self.additionalFileAttributes(for: saveOperation)
        self.lastAdditionalFileAttributes.withLock { $0 = additionalFileAttributes }
        
        // workaround the issue that invoking the async version super blocks the save process
        // (2022, macOS 12-26 + Xcode 13-26, FB11203469).
        // To reproduce the issue:
        //     1. Make a document unsaved ("Edited" status in the window subtitle).
        //     2. Open the save panel once and cancel it.
        //     3. Quit the application.
        //     4. Then, the application hangs up.
        super.save(to: url, ofType: typeName, for: saveOperation) { [unowned self, url] error in
            defer {
                completionHandler(error)
            }
            if error != nil { return }
            
            // store file data in order to check the file content identity in `presentedItemDidChange()`
            if saveOperation.updatesDocumentFile {
                assert(self.lastSavedData != nil)
                self.fileData.withLock { $0 = self.lastSavedData }
            }
            self.lastSavedData = nil
            
            // apply syntax that is inferred from the filename or the shebang
            if saveOperation == .saveAsOperation,
               let syntaxName = SyntaxManager.shared.settingName(documentName: url.lastPathComponent, content: self.textStorage.string)
            {
                // -> Due to the async-saving, self.textStorage can be changed from the actual saved content.
                //    But we don't care about that.
                self.setSyntax(name: syntaxName, documentName: url.lastPathComponent)
            }

            // re-baseline change markers on an *explicit* save only — autosave-in-place fires
            // constantly and would otherwise wipe the user's visible edit markers every few seconds.
            if !saveOperation.isAutosave {
                NotificationCenter.default.post(name: Self.didUpdateChangeBaselineNotification, object: self)
            }

            // persist the caret/scroll position alongside the saved file so it survives reopen.
            // -> Only when the on-disk file was actually updated, so the stored modDate matches
            //    the file's new modification date (the restore guard compares the two).
            if saveOperation.updatesDocumentFile {
                self.persistLastPositionIfNeeded()
            }
        }
    }
    
    
    override nonisolated func writeSafely(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType) throws {
        
        try super.writeSafely(to: url, ofType: typeName, for: saveOperation)
        
        if saveOperation != .autosaveElsewhereOperation {
            guard saveOperation.updatesDocumentFile else { return }
            
            // get the latest file attributes
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))  // FILE_ACCESS
                let fileEncoding = FileAttributes(dictionary: attributes)
                self.continueAsynchronousWorkOnMainActor {
                    self.fileAttributes = fileEncoding
                }
            } catch {
                Logger.app.error("Failed reading attributes of the saved file: \(error)")
            }
        }
    }
    
    
    override nonisolated func fileAttributesToWrite(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, originalContentsURL absoluteOriginalContentsURL: URL?) throws -> [String: Any] {
        
        try super.fileAttributesToWrite(to: url, ofType: typeName, for: saveOperation, originalContentsURL: absoluteOriginalContentsURL)
            .merging(self.lastAdditionalFileAttributes.withLock(\.self)) { _, new in new }
    }
    
    
    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        
        savePanel.allowsOtherFileTypes = true
        
        // workaround the issue that NSDocument cannot resolve the file extension
        // from a dynamic UTType, falling back to .txt (2026-03, macOS 26)
        if let type = self.fileType.flatMap(UTType.init) {
            savePanel.allowedContentTypes.append(type)
            
            // prioritize the user's preferred extension
            if self.fileURL == nil, let fileExtension = self.syntaxController.syntax.fileMap.extensions?.first {
                savePanel.nameFieldStringValue = savePanel.nameFieldStringValue.deletingPathExtension + ".\(fileExtension)"
            }
        }
        
        // set accessory view
        let saveOptions = SaveOptions(isExecutable: self.isExecutable)
        self.saveOptions = saveOptions
        let accessory = SavePanelAccessory(options: saveOptions).padding()
        let accessoryView = NSHostingView(rootView: accessory)
        accessoryView.sizingOptions = .intrinsicContentSize
        savePanel.accessoryView = accessoryView

        return true
    }


    /// Don't force the document type's canonical extension, so the user can freely change the
    /// extension in the title-bar rename (e.g. `filter.txt` → `filter.json`, not
    /// `filter.json.txt`) and the Save panel. The chosen extension drives the syntax via
    /// `synchronizeFileType` / `SyntaxManager.settingName`. As a plain-text editor, CodeDraft
    /// treats every file as text regardless of extension, so there is no canonical one to enforce.
    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {

        nil
    }
    
    
    override func canClose(withDelegate delegate: Any, shouldClose shouldCloseSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {

        // persist the caret/scroll position before closing, so a navigate-then-close (no edit)
        // still restores on reopen (PRP 35). The text view is still alive at this point; the
        // helper no-ops for untitled scratch / drafts and writes the xattr directly to disk.
        self.persistLastPositionIfNeeded()

        // suppress save dialog if the content is empty and not saved explicitly
        suppression: if self.isDraft || self.fileURL == nil, self.textStorage.string.isEmpty {
            // delete autosaved file if exists
            // -> An engineer at Apple told there is no need to wrap the file access here with NSFileCoordinator (2023-06).
            if let fileURL = self.fileURL {
                do {
                    try FileManager.default.removeItem(at: fileURL)  // FILE_ACCESS
                } catch {
                    Logger.app.error("Failed empty file deletion: \(error)")
                    break suppression
                }
            }
            
            // tell the document can be closed; then, no need to invoke super anymore
            DelegateContext(delegate: delegate, selector: shouldCloseSelector, contextInfo: contextInfo).perform(from: self, flag: true)
            return
        }
        
        if self.hasUnautosavedChanges, !self.allowsLossySaving, !self.canBeConverted() {
            let alert = NSAlert()
            alert.messageText = String(
                localized: "DocumentClosingAlert.message",
                defaultValue: "Do you want to save the changes made to the document “\(self.displayName!)”?",
                comment: "Refer the same sentence in AppKit.framework by Apple."
            ) + "\n" + LossyEncodingError(encoding: self.fileEncoding).localizedDescription
            alert.informativeText = String(
                localized: "DocumentClosingAlert.lossyEncoding.informativeText",
                defaultValue: "Your changes will be lost if you don’t save them. Incompatible characters are either substituted or removed in saving.",
                comment: "For the first sentence, refer the same sentence in AppKit.framework by Apple. For the latter one, refer the DocumentSavingAlert.lossyEncoding.recoverySuggestion.")
            alert.addButton(withTitle: String(
                localized: "DocumentSavingError.lossyEncoding.recoveryOption.save",
                defaultValue: "Save Available Text"))
            alert.addButton(withTitle: String(
                localized: "DocumentClosingAlert.button.dontSave",
                defaultValue: "Don’t Save",
                comment: "Refer the same sentence in AppKit.framework by Apple."))
            alert.addButton(withTitle: String(localized: .cancel))
            alert.buttons[1].hasDestructiveAction = true
            
            Task {
                let returnCode = if let window = self.windowForSheet {
                    await alert.beginSheetModal(for: window)
                } else {
                    alert.runModal()
                }
                
                switch returnCode {
                    case .alertFirstButtonReturn:  // Save
                        self.allowsLossySaving = true
                        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
                    case .alertSecondButtonReturn:  // Don't Save
                        // tell the document can be closed without saving
                        DelegateContext(delegate: delegate, selector: shouldCloseSelector, contextInfo: contextInfo)
                            .perform(from: self, flag: true)
                    case .alertThirdButtonReturn:  // Cancel
                        DelegateContext(delegate: delegate, selector: shouldCloseSelector, contextInfo: contextInfo)
                            .perform(from: self, flag: false)
                    default:
                        fatalError()
                }
            }
            return
        }
        
        // Silently archive and close edited documents without presenting the system save modal.
        // The content is captured synchronously here (main thread) before any async work begins.
        if self.isDocumentEdited {
            let content = self.textStorage.string
            let title = self.draftTitle(for: content)
            let fileExtension = self.draftFileExtension

            // Only drafts are archived — a real on-disk file is already saved (autosaves in place)
            // and must not be copied into the drafts store. Reopened drafts reuse their own file.
            self.bindDraftArchiveURLIfNeeded()
            let archiveURL = self.draftArchiveURL
            let shouldArchive = self.isDraftDocument

            Task {
                // Trigger CotEditor's existing autosave path so macOS Resume can restore the window.
                try? await self.autosave(withImplicitCancellability: false)

                // Reuse this session's file (set by the minute-by-minute autosave or the reopen
                // binding) so closing never duplicates the entry.
                if shouldArchive {
                    await DraftManager.shared.updateDraft(at: archiveURL, content: content, title: title, fileExtension: fileExtension)
                }

                // Tell NSDocument to proceed with closing — no modal shown.
                DelegateContext(delegate: delegate, selector: shouldCloseSelector, contextInfo: contextInfo)
                    .perform(from: self, flag: true)
            }
            return
        }

        super.canClose(withDelegate: delegate, shouldClose: shouldCloseSelector, contextInfo: contextInfo)
    }
    
    
    override func close() {
        
        super.close()

        self.draftAutosaveTimer?.invalidate()
        self.draftAutosaveTimer = nil
        self.syntaxUpdateObserver = nil
        self.textStorageObserver?.cancel()
        self.defaultObservers.removeAll()
        self.counter.cancel()
        self.syntaxController.cancel()
        self.urlDetector?.cancel()
        self.lineEndingScanner.cancel()
    }
    

    override func updateChangeCount(_ change: NSDocument.ChangeType) {

        self.isTransient = false

        super.updateChangeCount(change)

        self.postDidUpdateChangeMessage()
    }


    override func updateChangeCount(withToken changeCountToken: Any, for saveOperation: NSDocument.SaveOperationType) {

        // This method updates the values in the .isDocumentEdited and .hasUnautosavedChanges properties.
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)

        self.postDidUpdateChangeMessage()
    }


    /// Posts the change-update message on the main actor.
    ///
    /// AppKit can invoke `updateChangeCount(_:)` on a background thread during concurrent document
    /// opening (`initForURL:withContentsOfURL:`). Posting a `MainActorMessage` off the main actor
    /// trips a fatal isolation assertion, so the post is marshaled to the main actor when this is
    /// reached from a background thread.
    private nonisolated func postDidUpdateChangeMessage() {

        if Thread.isMainThread {
            MainActor.assumeIsolated {
                NotificationCenter.default.post(DidUpdateChangeMessage(), subject: self)
            }
        } else {
            Task { @MainActor in
                NotificationCenter.default.post(DidUpdateChangeMessage(), subject: self)
            }
        }
    }
    
    
    override func updateUserActivityState(_ userActivity: NSUserActivity) {
        
        super.updateUserActivityState(userActivity)
        
        let selectedRanges = self.selectedRanges.withLock(\.self)
        
        if !selectedRanges.isEmpty {
            userActivity.addUserInfoEntries(from: [
                UserActivityInfo.selectedRanges.key: selectedRanges.map(NSStringFromRange),
            ])
        }
    }
    
    
    override func restoreUserActivityState(_ userActivity: NSUserActivity) {
        
        super.restoreUserActivityState(userActivity)
        
        if let textView = self.textView,
           let ranges = (userActivity.userInfo?[UserActivityInfo.selectedRanges.key] as? [String])?
            .map(NSRangeFromString),
           let upperBound = ranges.map(\.upperBound).max(),
           upperBound <= textView.string.length
        {
            textView.selectedRanges = ranges as [NSValue]
            textView.scrollRangeToVisible(textView.selectedRange)
            self.updateSelectedRanges(ranges)
        }
    }
    
    
    override func attemptRecovery(fromError error: any Error, optionIndex recoveryOptionIndex: Int, delegate: Any?, didRecoverSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        
        guard (error as NSError).domain == DocumentSavingError.errorDomain else {
            return super.attemptRecovery(fromError: error, optionIndex: recoveryOptionIndex, delegate: delegate, didRecoverSelector: didRecoverSelector, contextInfo: contextInfo)
        }
        
        switch recoveryOptionIndex {
            case 0:  // == Save
                Task { @MainActor in
                    self.allowsLossySaving = true
                }
            case 1:  // == Cancel
                break
            default:
                preconditionFailure()
        }
        
        let didRecover = (recoveryOptionIndex == 0)
        
        DelegateContext(delegate: delegate, selector: didRecoverSelector, contextInfo: contextInfo)
            .perform(flag: didRecover)
    }
    
    
    // MARK: Protocols
    
    override nonisolated func presentedItemDidChange() {
        
        // [caution] DO NOT invoke `super.presentedItemDidChange()` that reverts document automatically if autosavesInPlace is enabled.
//        super.presentedItemDidChange()
        
        let strategy = UserDefaults.standard[.documentConflictOption]
        
        guard strategy != .ignore else { return }
        
        // check if the file content were changed from the stored file data
        let didChange: Bool
        let modificationDate: Date?
        do {
            (didChange, modificationDate) = try self.checkFileContentsDidChange()
        } catch {
            Logger.app.error("Error on checking document file change: \(error.localizedDescription)")
            return
        }
        
        guard didChange else {
            // update the document's fileModificationDate for a workaround (2014-03)
            // -> Otherwise, an alert shows up when the user saves the file.
            if let modificationDate, self.fileModificationDate?.compare(modificationDate) == .orderedAscending {
                self.fileModificationDate = modificationDate
            }
            return
        }
        
        // notify about external file update
        self.continueAsynchronousWorkOnMainActor {
            switch strategy {
                case .ignore:
                    fatalError()
                case .notify:
                    self.showUpdatedByExternalProcessAlert()
                case .revert:
                    self.revert()
            }
        }
    }
    
    
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        
        switch item.action {
            case #selector(changeEncoding(_:)):
                if let item = item as? NSMenuItem {
                    item.state = (item.representedObject as? FileEncoding == self.fileEncoding) ? .on : .off
                }
                
            case #selector(changeLineEnding(_:)):
                if let item = item as? NSMenuItem {
                    item.state = (item.tag == self.lineEnding.index) ? .on : .off
                }
                return self.isEditable
                
            case #selector(changeSyntax(_:)):
                if let item = item as? NSMenuItem, let name = item.representedObject as? String {
                    let isSelected = name == self.syntaxName
                    item.state = isSelected ? .on : .off
                    item.isHidden = (!isSelected &&
                                     item.tag != SyntaxMenuTag.recentItem.rawValue &&
                                     UserDefaults.standard[.hiddenSyntaxes].contains(name))
                }
                
            case #selector(toggleEditable):
                if let item = item as? NSMenuItem {
                    item.title = self.isEditable
                        ? String(localized: "Prevent Editing", table: "MainMenu")
                        : String(localized: "Allow Editing", table: "MainMenu")
                    item.image = self.isEditable
                        ? NSImage(systemSymbolName: "pencil.slash", accessibilityDescription: nil)
                        : NSImage(systemSymbolName: "pencil", accessibilityDescription: nil)
                    
                } else if let item = item as? StatableToolbarItem {
                    item.toolTip = self.isEditable
                        ? String(localized: "Toolbar.editable.tooltip.off",
                                 defaultValue: "Prevent the document from being edited", table: "Document")
                        : String(localized: "Toolbar.editable.tooltip.on",
                                 defaultValue: "Allow editing the document", table: "Document")
                    item.state = self.isEditable ? .off : .on
                }

            case #selector(toggleMarkdownPreview):
                let isMarkdown = (self.syntaxName == SyntaxName.markdown)
                if let item = item as? StatableToolbarItem {
                    item.toolTip = self.showsMarkdownPreview
                        ? String(localized: "Toolbar.markdownToggle.tooltip.on",
                                 defaultValue: "Switch back to the editable code view", table: "Document")
                        : String(localized: "Toolbar.markdownToggle.tooltip.off",
                                 defaultValue: "Render the Markdown as a reading view", table: "Document")
                    item.state = self.showsMarkdownPreview ? .on : .off
                }
                return isMarkdown

            default: break
        }

        return super.validateUserInterfaceItem(item)
    }
    
    
    /// Opens an existing document file (alternative method for `init(contentsOf:ofType:)`).
    ///
    /// - Parameter url: The URL of the opening file.
    nonisolated func didMakeDocumentForExistingFile(url: URL) {
        
        // [caution] This method may be called from a background thread due to concurrent-opening.
        // -> This method won't be invoked on Resume. (2015-01)
        
    }
    
    
    // MARK: Public Methods
    
    /// The view controller represents document.
    var viewController: DocumentViewController? {
        
        (self.windowController?.contentViewController as? WindowContentViewController)?.documentViewController
    }
    
    
    /// The text view currently focused.
    var textView: NSTextView? {
        
        self.viewController?.focusedTextView
    }
    
    
    /// All editor text views in the window.
    var textViews: [NSTextView] {
        
        self.viewController?.textViews ?? []
    }
    
    
    /// Updates the current selection ranges without touching AppKit views off the main thread.
    ///
    /// - Parameter ranges: The selected ranges.
    func updateSelectedRanges(_ ranges: [NSRange]) {
        
        self.selectedRanges.withLock { $0 = ranges }
        
        self.userActivity?.needsSave = true
    }
    
    
    /// Checks if the content can be converted in the given encoding without loss of information.
    ///
    /// - Parameter fileEncoding: The text encoding to test, or `nil` to test with the current file encoding.
    /// - Returns: `true` if the content can be encoded in encoding without loss of information; otherwise, `false`.
    func canBeConverted(to fileEncoding: FileEncoding? = nil) -> Bool {
        
        self.textStorage.string.canBeConverted(to: (fileEncoding ?? self.fileEncoding).encoding)
    }
    
    
    /// Reinterprets the document file with the desired encoding.
    ///
    /// - Parameter encoding: The text encoding to read.
    func reinterpret(encoding: String.Encoding) throws(ReinterpretationError) {
        
        // do nothing if given encoding is the same as current one
        if encoding == self.fileEncoding.encoding { return }
        
        guard let fileURL = self.fileURL else { throw .noFile }
        
        // reinterpret
        self.readingEncoding.withLock { $0 = encoding }
        do {
            try self.revert(toContentsOf: fileURL, ofType: self.fileType!)
        } catch {
            self.readingEncoding.withLock { $0 = nil }
            throw .reinterpretationFailed(encoding)
        }
    }
    
    
    /// Changes the text encoding and registers the process to the undo manager.
    ///
    /// - Parameters:
    ///   - fileEncoding: The text encoding to change with.
    func changeEncoding(to fileEncoding: FileEncoding) {
        
        assert(Thread.isMainThread)
        
        guard fileEncoding != self.fileEncoding else { return }
        
        guard self.isEditable else {
            return self.presentErrorAsSheet(DocumentError.notEditable)
        }
        
        // register undo
        if let undoManager = self.undoManager {
            undoManager.registerUndo(withTarget: self) { [currentFileEncoding = self.fileEncoding, shouldSaveEncodingXattr = self.shouldSaveEncodingXattr] target in
                target.fileEncoding = currentFileEncoding
                target.shouldSaveEncodingXattr = shouldSaveEncodingXattr
                target.allowsLossySaving = false
                
                // register redo
                target.undoManager?.registerUndo(withTarget: target) { target in
                    target.changeEncoding(to: fileEncoding)
                }
            }
            undoManager.setActionName(String(localized: "Encoding to “\(fileEncoding.localizedName)”",
                                             table: "MainMenu", comment: "undo action name"))
        }
        
        // update encoding
        self.fileEncoding = fileEncoding
        self.shouldSaveEncodingXattr = true
        self.allowsLossySaving = false
    }
    
    
    /// Change line endings and register the process to the undo manager.
    ///
    /// - Parameter lineEnding: The line ending type to change with.
    func changeLineEnding(to lineEnding: LineEnding) {
        
        assert(Thread.isMainThread)
        assert(self.isEditable)
        
        guard
            self.isEditable,
            lineEnding != self.lineEnding || !self.lineEndingScanner.inconsistentLineEndings.isEmpty
        else { return }
        
        // register undo
        if let undoManager = self.undoManager {
            let selectedRanges = self.textViews.map(\.selectedRange)
            undoManager.registerUndo(withTarget: self) { [currentLineEnding = self.lineEnding, string = self.textStorage.string] target in
                target.textStorage.replaceCharacters(in: target.textStorage.range, with: string)
                target.lineEnding = currentLineEnding
                
                // -> Undo can be performed after the number of split editors was changed.
                if selectedRanges.count == target.textViews.count {
                    for (textView, range) in zip(target.textViews, selectedRanges) {
                        textView.selectedRange = range
                    }
                }
                
                // register redo
                target.undoManager?.registerUndo(withTarget: target) { target in
                    target.changeLineEnding(to: lineEnding)
                }
            }
            undoManager.setActionName(String(localized: "Line Endings to \(lineEnding.label)",
                                             table: "MainMenu", comment: "undo action name"))
        }
        
        // update line ending
        self.lineEnding = lineEnding
        
        // update line endings in text storage
        let selection = self.editorSelection
        let string = self.textStorage.string.replacingLineEndings(with: lineEnding)
        self.textStorage.replaceCharacters(in: self.textStorage.range, with: string)
        self.restoreEditorSelection(selection)
    }
    
    
    /// Changes the syntax to one with the given name.
    ///
    /// - Parameters:
    ///   - name: The name of the syntax to change with.
    ///   - documentName: The document filename used to resolve the file type, or `nil` to use `fileURL`.
    func setSyntax(name: String, documentName: String? = nil) {
        
        let syntax: Syntax
        do {
            syntax = try SyntaxManager.shared.setting(name: name)
        } catch {
            return self.presentErrorAsSheet(error)
        }
        
        guard name != self.syntaxName || syntax != self.syntaxController.syntax else {
            self.synchronizeFileType(syntax: syntax, documentName: documentName)
            return
        }
        
        SyntaxManager.shared.noteRecentSetting(name: name)
        
        // update
        self.syntaxController.update(syntax: syntax, name: name)
        self.syntaxName = name
        self.synchronizeFileType(syntax: syntax, documentName: documentName)

        // Seed reading mode when switching *into* Markdown with no prior preview state and the
        // user prefers it; clear it when switching away so a later re-detection doesn't inherit it.
        if name == SyntaxName.markdown {
            if !self.showsMarkdownPreview, UserDefaults.standard[.markdownOpensInReadingMode] {
                self.showsMarkdownPreview = true
            }
        } else if self.showsMarkdownPreview {
            self.showsMarkdownPreview = false
        }

        self.invalidateMode()
        self.invalidateRestorableState()
    }
    
    
    /// Updates syntax according to the given filename and shebang.
    ///
    /// - Parameters:
    ///   - filename: The new filename.
    func invalidateSyntax(filename: String) {
        
        guard let syntaxName = SyntaxManager.shared.settingName(documentName: filename, content: self.textStorage.string) else {
            self.synchronizeFileType(documentName: filename)
            return
        }
        
        self.setSyntax(name: syntaxName, documentName: filename)
    }
    
    
    // MARK: Action Messages
    
    /// Changes the document text encoding with sender's tag.
    @IBAction func changeEncoding(_ sender: NSMenuItem) {
        
        guard let fileEncoding = sender.representedObject as? FileEncoding else { return assertionFailure() }
        
        self.askChangingEncoding(to: fileEncoding)
    }
    
    
    /// Changes the line ending with sender's tag.
    @IBAction func changeLineEnding(_ sender: NSMenuItem) {
        
        guard let lineEnding = LineEnding.allCases[safe: sender.tag] else { return assertionFailure() }
        
        self.changeLineEnding(to: lineEnding)
    }
    
    
    /// Changes the syntax.
    @IBAction func changeSyntax(_ sender: NSMenuItem) {
        
        guard let name = sender.representedObject as? String else { return assertionFailure() }
        
        self.setSyntax(name: name)
    }
    
    
    /// Toggles the state of the read-only mode.
    @IBAction func toggleEditable(_ sender: Any?) {

        self.isEditable.toggle()
    }


    /// Toggles between Markdown reading mode and editable code mode.
    @IBAction func toggleMarkdownPreview(_ sender: Any?) {

        self.showsMarkdownPreview.toggle()
    }


    // MARK: Private Methods
    
    /// Updates `fileType` to follow the actual filename for saved documents, or the syntax for unsaved ones.
    ///
    /// - Parameters:
    ///   - syntax: The syntax to derive the file type from, or `nil` to use the current syntax.
    ///   - documentName: The document filename, or `nil` to use the current file URL.
    private func synchronizeFileType(syntax: Syntax? = nil, documentName: String? = nil) {
        
        let documentName = documentName ?? self.fileURL?.lastPathComponent
        let fileExtension: String? = if let documentName {
            documentName.pathExtension
        } else {
            (syntax ?? self.syntaxController.syntax).fileMap.extensions?.first
        }
        let type = fileExtension.flatMap { UTType(filenameExtension: $0) } ?? .plainText
        
        guard self.fileType != type.identifier else { return }
        
        self.fileType = type.identifier
    }
    
    
    /// Creates a unique file URL for `autosavedContentsFileURL` to use in Autosave Elsewhere.
    ///
    /// Let the content backup in `~/Library/Autosaved Information/` directory,
    /// since the default backup URL for the Save Elsewhere is the same directory as the fileURL,
    /// which doesn't work in a Sandbox environment.
    ///
    /// - Parameter url: The original saving URL.
    /// - Returns: A file URL.
    private nonisolated static func autosaveElsewhereURL(for url: URL) -> URL {
        
        let baseFileName = url.deletingPathExtension().lastPathComponent
            .replacing(/^\./, with: "", maxReplacements: 1)  // avoid file to be hidden
        
        // append a unique string to avoid overwriting another backup file with the same filename.
        let maxIdentifierLength = Int(NAME_MAX) - (baseFileName + " ()." + url.pathExtension).length
        let fileName = baseFileName + " (" + UUID().uuidString.prefix(maxIdentifierLength) + ")"
        
        return try! URL(for: .autosavedInformationDirectory, in: .userDomainMask, create: true)
            .appending(component: fileName)
            .appendingPathExtension(url.pathExtension)
    }
    
    
    /// Collects the additional file attributes on the main thread to use in `fileAttributesToWrite(to:ofType:for:originalContentsURL)`.
    ///
    /// - Parameter saveOperation: The save operation.
    /// - Returns: The file attributes.
    private func additionalFileAttributes(for saveOperation: NSDocument.SaveOperationType) -> [String: any Sendable] {
        
        var attributes: [String: any Sendable] = [:]
        
        // give the execute permission if user requested
        if self.isExecutable, !saveOperation.isAutosave {
            var permissions = self.fileAttributes?.permissions ?? FilePermissions(mask: 0o644)  // ???: Is the default permission really always 644?
            permissions.user.insert(.execute)
            attributes[FileAttributeKey.posixPermissions] = permissions.mask
        }
        
        // save document state to the extended file attributes
        // -> Save ExtendedFileAttributeName.verticalText at `super.writeSafely(to:ofType:for:)`
        //     since the xattr already set to the file cannot remove at this point. (2024-06)
        var xattrs: [String: Data] = [:]
        if self.shouldSaveEncodingXattr {
            xattrs[ExtendedFileAttributeName.encoding] = self.fileEncoding.encoding.xattrEncodingData
        }
        if self.suppressesInconsistentLineEndingAlert {
            xattrs[ExtendedFileAttributeName.allowLineEndingInconsistency] = Data([1])
        }
        if !xattrs.isEmpty {
            attributes[FileAttributeKey.extendedAttributes] = xattrs
        }
        
        return attributes
    }
    
    
    /// Transfers the file information to UI.
    private func applyContentToWindow() {
        
        guard self.viewController != nil else { return }

        // restore the last caret/selection + scroll offset for this file (PRP 35).
        // -> The durable per-file xattr is authoritative for a freshly-opened doc, so it runs
        //    here and wins over the NSUserActivity selection restore.
        self.restoreLastPositionIfNeeded()

        // show alert if line endings are inconsistent
        if !self.lineEndingScanner.inconsistentLineEndings.isEmpty, !self.isBrowsingVersions {
            self.showInconsistentLineEndingAlert()
        }
    }
    
    
    /// Checks whether the on-disk file content has changed since last read.
    ///
    /// - Note: This method must be invoked from within the document's serialized file access.
    ///
    /// - Returns: A boolean whether the file did change and the content modification date if available.
    private nonisolated func checkFileContentsDidChange() throws -> (Bool, Date?) {
        
        guard var fileURL = self.fileURL else { throw CocoaError(.fileReadNoSuchFile) }
        
        let fileModificationDate = self.fileModificationDate
        let fileData = self.fileData.withLock(\.self)
        
        fileURL.removeCachedResourceValue(forKey: .contentModificationDateKey)
        
        // check if the file content was changed from the stored file data
        var didChange = false
        var modificationDate: Date?
        var coordinationError: NSError?
        var readingError: (any Error)?
        NSFileCoordinator(filePresenter: self).coordinate(readingItemAt: fileURL, options: .withoutChanges, error: &coordinationError) { newURL in  // FILE_ACCESS
            do {
                // ignore if file's modificationDate is the same as document's modificationDate
                modificationDate = try newURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                guard modificationDate != fileModificationDate else { return }
                
                // check if file content was changed from the stored file data
                let data = try Data(contentsOf: newURL)
                didChange = (data != fileData)
            } catch {
                readingError = error
            }
        }
        if let error = coordinationError ?? readingError {
            throw error
        }
        
        return (didChange, modificationDate)
    }
    
    
    /// Interactively changes the document's text encoding.
    ///
    /// - Parameters:
    ///   - fileEncoding: The text encoding to change.
    ///   - completionHandler: The closure called after the interaction finishes.
    func askChangingEncoding(to fileEncoding: FileEncoding, completionHandler: @escaping () -> Void = { }) {
        
        assert(Thread.isMainThread)
        
        guard fileEncoding != self.fileEncoding else {
            completionHandler()
            return
        }
        
        // change encoding immediately if there is nothing to worry about
        if self.fileURL == nil || self.textStorage.string.isEmpty {
            self.changeEncoding(to: fileEncoding)
            completionHandler()
            return
        }
        
        // change encoding interactively
        self.performActivity(withSynchronousWaiting: false) { [unowned self] activityCompletionHandler in
            let finishActivity = {
                completionHandler()
                activityCompletionHandler()
            }
            
            // ask whether just change the encoding or reinterpret document file
            let alert = NSAlert()
            alert.messageText = String(localized: "EncodingChangeAlert.message",
                                       defaultValue: "Text encoding change")
            alert.informativeText = String(localized: "EncodingChangeAlert.informativeText",
                                           defaultValue: "Do you want to convert or reinterpret this document using “\(fileEncoding.localizedName)”?")
            alert.addButton(withTitle: String(localized: "EncodingChangeAlert.button.convert",
                                              defaultValue: "Convert"))
            alert.addButton(withTitle: String(localized: "EncodingChangeAlert.button.reinterpret",
                                              defaultValue: "Reinterpret"))
            alert.addButton(withTitle: String(localized: .cancel))
            alert.helpAnchor = "howto_change_encoding"
            alert.showsHelp = true
            
            guard let documentWindow = self.windowForSheet else {
                // No sheet window yet (e.g. during state restoration) — skip the alert
                // gracefully rather than trapping; it is re-evaluated once a window appears.
                finishActivity()
                return
            }
            
            Task {
                let returnCode = await alert.beginSheetModal(for: documentWindow)
                switch returnCode {
                    case .alertFirstButtonReturn:  // = Convert
                        if !self.canBeConverted(to: fileEncoding) {
                            let error = LossyEncodingError(encoding: fileEncoding)
                            self.presentErrorAsSheet(error) { [unowned self] didRecover in
                                if didRecover {
                                    self.changeEncoding(to: fileEncoding)
                                }
                                finishActivity()
                            }
                            return
                        }
                        self.changeEncoding(to: fileEncoding)
                        finishActivity()
                        
                    case .alertSecondButtonReturn:  // = Reinterpret
                        // ask whether discard unsaved changes
                        if self.isDocumentEdited {
                            let alert = NSAlert()
                            alert.messageText = String(localized: "UnsavedReinterpretationAlert.message",
                                                       defaultValue: "The document has unsaved changes.")
                            alert.informativeText = String(localized: "UnsavedReinterpretationAlert.informativeText",
                                                           defaultValue: "Are you sure you want to discard your changes and reopen the document using “\(fileEncoding.localizedName)”?", comment: "%@ is an encoding name")
                            alert.addButton(withTitle: String(localized: .cancel))
                            alert.addButton(withTitle: String(localized: "UnsavedReinterpretationAlert.button.discard",
                                                              defaultValue: "Discard Changes"))
                            alert.buttons.last?.hasDestructiveAction = true
                            
                            let returnCode = await alert.beginSheetModal(for: documentWindow)
                            
                            guard returnCode == .alertSecondButtonReturn else {  // = Discard Changes
                                finishActivity()
                                return
                            }
                        }
                        
                        // reinterpret
                        do {
                            try self.reinterpret(encoding: fileEncoding.encoding)
                            finishActivity()
                        } catch {
                            NSSound.beep()
                            self.presentErrorAsSheet(error) { _ in finishActivity() }
                        }
                        
                    case .alertThirdButtonReturn:  // = Cancel
                        finishActivity()
                        
                    default: preconditionFailure()
                }
            }
        }
    }
    
    
    /// Displays an alert about inconsistent line endings.
    private func showInconsistentLineEndingAlert() {
        
        guard
            !UserDefaults.standard[.suppressesInconsistentLineEndingAlert],
            !self.suppressesInconsistentLineEndingAlert
        else { return }
        
        self.performActivity(withSynchronousWaiting: false) { [unowned self] activityCompletionHandler in
            guard let documentWindow = self.windowForSheet else {
                // No sheet window yet (e.g. during state restoration) — skip the alert
                // gracefully rather than trapping; it is re-evaluated once a window appears.
                activityCompletionHandler()
                return
            }
            
            let isEditable = self.isEditable
            
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "InconsistentLineEndingAlert.message",
                                       defaultValue: "The document has inconsistent line endings.")
            alert.informativeText = isEditable
                ? String(localized: "InconsistentLineEndingAlert.informativeText.choose",
                         defaultValue: """
                         This file mixes line-ending styles, which can confuse editors, build tools, and version control. Choose one style to use throughout:

                         • LF — Unix, macOS, and Linux
                         • CRLF — Windows
                         • CR — Classic Mac OS (legacy)

                         The most common style in this document is \(self.lineEnding.label).
                         """)
                : String(localized: "InconsistentLineEndingAlert.informativeText.notEditable",
                         defaultValue: "The most common line ending in this document is \(self.lineEnding.label).")

            // Let the user pick the target style (defaulting to the most common one here),
            // rather than always forcing the most-common LF.
            let lineEndingPopUp: NSPopUpButton?
            if isEditable {
                let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 25))
                for lineEnding in [LineEnding.lf, .crlf, .cr] {
                    popUp.addItem(withTitle: Self.osLabel(for: lineEnding))
                    popUp.lastItem?.tag = lineEnding.index
                }
                popUp.selectItem(withTag: (self.lineEnding.isBasic ? self.lineEnding : .lf).index)
                alert.accessoryView = popUp
                lineEndingPopUp = popUp

                alert.addButton(withTitle: String(localized: "InconsistentLineEndingAlert.button.convert",
                                                  defaultValue: "Convert"))
            } else {
                lineEndingPopUp = nil
            }
            alert.addButton(withTitle: String(localized: "InconsistentLineEndingAlert.button.ignore",
                                              defaultValue: "Ignore"))

            // Tint the primary action button with the theme accent color
            let themeName = UserDefaults.standard[.theme]
            if let themeAccent = (try? ThemeManager.shared.setting(name: themeName))?.effectiveAccentColor {
                alert.buttons.first?.bezelColor = themeAccent
            }
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "InconsistentLineEndingAlert.suppressionButton",
                                                    defaultValue: "Don’t ask again for this document",
                                                    comment: "toggle button label")
            alert.helpAnchor = "inconsistent_line_endings"
            alert.showsHelp = true
            
            Task {
                let returnCode = await alert.beginSheetModal(for: documentWindow)
                if alert.suppressionButton?.state == .on {
                    self.suppressesInconsistentLineEndingAlert = true
                    self.invalidateRestorableState()
                    
                    // save xattr
                    if let fileURL = self.fileURL {
                        var error: NSError?
                        NSFileCoordinator(filePresenter: self).coordinate(writingItemAt: fileURL, options: .contentIndependentMetadataOnly, error: &error) { newURL in  // FILE_ACCESS
                            try? newURL.setExtendedAttribute(data: Data([1]), for: ExtendedFileAttributeName.allowLineEndingInconsistency)
                        }
                    }
                }
                
                switch (returnCode, isEditable) {
                    case (.alertFirstButtonReturn, true):  // == Convert
                        let target = (lineEndingPopUp?.selectedItem?.tag)
                            .flatMap { LineEnding.allCases[safe: $0] } ?? self.lineEnding
                        self.changeLineEnding(to: target)
                    case (.alertSecondButtonReturn, true),
                         (.alertFirstButtonReturn, false):  // == Ignore
                        break
                    default:
                        fatalError()
                }
                
                activityCompletionHandler()
            }
        }
    }


    /// A human-friendly label naming the operating systems that use a line-ending style.
    private static func osLabel(for lineEnding: LineEnding) -> String {

        switch lineEnding {
            case .lf:
                String(localized: "LineEnding.osLabel.lf", defaultValue: "Unix / macOS / Linux (LF)")
            case .crlf:
                String(localized: "LineEnding.osLabel.crlf", defaultValue: "Windows (CRLF)")
            case .cr:
                String(localized: "LineEnding.osLabel.cr", defaultValue: "Classic Mac OS (CR)")
            default:
                lineEnding.label
        }
    }


    /// Displays an alert about file modification by an external process.
    private func showUpdatedByExternalProcessAlert() {
        
        // do nothing if alert is already shown
        guard !self.isExternalUpdateAlertShown else { return }
        
        self.performActivity(withSynchronousWaiting: false) { [unowned self] activityCompletionHandler in
            guard let documentWindow = self.windowForSheet else {
                // No sheet window yet (e.g. during state restoration) — skip the alert
                // gracefully rather than trapping; it is re-evaluated once a window appears.
                activityCompletionHandler()
                return
            }
            
            self.isExternalUpdateAlertShown = true
            
            let alert = NSAlert()
            alert.messageText = self.isDocumentEdited
                ? String(localized: "UpdatedByExternalProcessAlert.message.edited",
                         defaultValue: "The file has been changed by another application. There are also unsaved changes in CodeDraft.")
                : String(localized: "UpdatedByExternalProcessAlert.message",
                         defaultValue: "The file has been changed by another application.")
            alert.informativeText = String(localized: "UpdatedByExternalProcessAlert.informativeText",
                                           defaultValue: "Do you want to keep CodeDraft’s version or update it to the modified version?")
            alert.addButton(withTitle: String(localized: "UpdatedByExternalProcessAlert.button.keep",
                                              defaultValue: "Keep CodeDraft’s Version"))
            alert.addButton(withTitle: String(localized: "UpdatedByExternalProcessAlert.button.update",
                                              defaultValue: "Update"))
            
            // mark the alert as critical in order to interrupt other sheets already attached
            if documentWindow.attachedSheet != nil {
                alert.alertStyle = .critical
            }
            
            Task {
                let returnCode = await alert.beginSheetModal(for: documentWindow)
                if returnCode == .alertSecondButtonReturn {  // == Revert
                    self.revert()
                }
                
                self.isExternalUpdateAlertShown = false
                activityCompletionHandler()
            }
        }
    }
    
    
    /// Updates the receiver's mode based on the current syntax.
    private func invalidateMode() {
        
        self.mode = ModeManager.shared.mode(for: self.syntaxName)
    }
    
    
}


// MARK: Editor Selection

private extension Document {
    
    typealias EditorSelection = [[NSValue]]
    
    
    /// The current selection in the text views, or `nil` if no text view exists.
    var editorSelection: EditorSelection {
        
        self.textViews.map(\.selectedRanges)
    }
    
    
    /// Applies the previous selection to the text views by taking diff into account.
    ///
    /// - Parameter state: The selection snapshot to apply.
    func restoreEditorSelection(_ state: EditorSelection) {
        
        guard
            !state.isEmpty,
            state.count == self.textViews.count,
            self.textStorage.length > 0
        else { return }
        
        let length = self.textStorage.length
        
        for (textView, selectedRanges) in zip(self.textViews, state) where !selectedRanges.isEmpty {
            textView.selectedRanges = selectedRanges
                .map(\.rangeValue)
                .map { NSRange(min($0.lowerBound, length)..<min($0.upperBound, length)) }
                .uniqued as [NSValue]
        }
    }
}


// MARK: - Errors

private enum DocumentError: LocalizedError {
    
    case notEditable
    
    
    var errorDescription: String? {
        
        switch self {
            case .notEditable:
                String(localized: "DocumentError.notEditable.description",
                       defaultValue: "The document is not editable.")
        }
    }
    
    
    var recoverySuggestion: String? {
        
        switch self {
            case .notEditable:
                String(localized: "DocumentError.notEditable.recoverySuggestion",
                       defaultValue: "To make changes to the document, allow editing first.")
        }
    }
    
    
    var helpAnchor: String? {
        
        switch self {
            case .notEditable:
                "howto_readonly"
        }
    }
}


enum ReinterpretationError: LocalizedError {
    
    case noFile
    case reinterpretationFailed(String.Encoding)
    
    
    var errorDescription: String? {
        
        switch self {
            case .noFile:
                String(localized: "ReinterpretationError.noFile.description",
                       defaultValue: "The document doesn’t have a file to reinterpret.")
                
            case .reinterpretationFailed(let encoding):
                String(localized: "ReinterpretationError.reinterpretationFailed.description",
                       defaultValue: "The document could not be reinterpreted using text encoding “\(String.localizedName(of: encoding)).”")
        }
    }
    
    
    var recoverySuggestion: String? {
        
        switch self {
            case .noFile:
                nil
                
            case .reinterpretationFailed:
                String(localized: "ReinterpretationError.reinterpretationFailed.recoverySuggestion",
                       defaultValue: "The document may have been saved using a different text encoding, or it may not be a text file.")
        }
    }
}


struct LossyEncodingError: LocalizedError, RecoverableError {
    
    var encoding: FileEncoding
    
    
    var errorDescription: String? {
        
        String(localized: "LossyEncodingError.description",
               defaultValue: "The document contains characters incompatible with “\(self.encoding.localizedName).”")
    }
    
    
    var recoverySuggestion: String? {
        
        String(localized: "LossyEncodingError.recoverySuggestion",
               defaultValue: "Incompatible characters are either substituted or removed in saving. Do you want to change the text encoding and review the incompatible characters?")
    }
    
    
    var recoveryOptions: [String] {
        
        [String(localized: "LossyEncodingError.recoveryOption.change", defaultValue: "Change Encoding", comment: "button label"),
         String(localized: .cancel)]
    }
    
    
    func attemptRecovery(optionIndex recoveryOptionIndex: Int) -> Bool {
        
        (recoveryOptionIndex == 0)
    }
}


private struct DocumentSavingError: LocalizedError, CustomNSError {
    
    enum Code {
        
        case lossyEncoding(FileEncoding)
    }
    
    
    static let errorDomain: String = "CotEditor.DocumentSavingError"
    
    var code: Code
    var attempter: Document
    
    
    init(_ code: Code, attempter: Document) {
        
        self.code = code
        self.attempter = attempter
    }
    
    
    var errorDescription: String? {
        
        switch self.code {
            case .lossyEncoding(let fileEncoding):
                LossyEncodingError(encoding: fileEncoding).errorDescription
        }
    }
    
    
    var failureReason: String? {
        
        // shown when an autosave failed
        self.errorDescription
    }
    
    
    var recoverySuggestion: String? {
        
        String(localized: "DocumentSavingError.lossyEncoding.recoverySuggestion",
               defaultValue: "Incompatible characters are either substituted or removed in saving. Do you want to save anyway?",
               comment: "“save anyway” is the standard phrase in macOS. Refer the Apple's translation.")
    }
    
    
    var recoveryOptions: [String] {
        
        switch self.code {
            case .lossyEncoding:
                [String(localized: "DocumentSavingError.lossyEncoding.recoveryOption.save",
                        defaultValue: "Save Available Text", comment: "button label"),
                 String(localized: .cancel)]
        }
    }
    
    
    var errorUserInfo: [String: Any] {
        
        [
            NSRecoveryAttempterErrorKey: self.attempter,
            NSLocalizedDescriptionKey: self.errorDescription!,
            NSLocalizedFailureErrorKey: self.failureReason!,
            NSLocalizedRecoverySuggestionErrorKey: self.recoverySuggestion!,
            NSLocalizedRecoveryOptionsErrorKey: self.recoveryOptions,
        ]
    }
}
