import Foundation
import HostKit

#if canImport(AppKit)
import AppKit

// MARK: - ExtractionFeature

/// Wave 1 feature: open-intercepts office/PDF files + binary files.
/// Registers one OpenInterceptor; no per-document wiring needed.
@MainActor
public final class ExtractionFeature: AppFeature {
    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.openRouter.add(ExtractionInterceptor())

        app.commands.register([
            Command(
                id: "repack.archive",
                title: "Repack Archive",
                subtitle: "Zip the extracted folder back into the original archive",
                symbolName: "archivebox.fill",
                run: { ExtractionFeature.repackFrontDocument() }
            )
        ])
    }

    // MARK: - Repack command

    @MainActor
    static func repackFrontDocument() {
        guard let url = NSApp.keyWindow?.representedURL else {
            showAlert(title: "Repack unavailable",
                      message: "No document is open, or the document has no file on disk.")
            return
        }
        guard NGArchiveExtractor.canRepack(url) else {
            showAlert(title: "Not an extracted file",
                      message: "Repack is only available for files inside a *.extracted/ folder.\n\nOpen a ZIP or archive first — the extracted focus file will have Repack available.")
            return
        }
        guard let extractedFolder = NGArchiveExtractor.extractedFolder(for: url) else {
            showAlert(title: "Repack failed", message: "Could not locate the .extracted/ folder.")
            return
        }
        let originalURL = NGArchiveExtractor.originalArchiveURL(for: extractedFolder)
        let archiveName = originalURL.lastPathComponent

        Task { @MainActor in
            let extractor = NGArchiveExtractor()
            let error = await extractor.repack(extractedFolder: extractedFolder, to: originalURL)
            if let error {
                showAlert(
                    title: "Repack failed",
                    message: "Could not repack \(archiveName):\n\n\(error)")
            } else {
                showRepackSuccess(archiveName: archiveName, originalURL: originalURL)
            }
        }
    }

    @MainActor
    private static func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        if let w = NSApp.keyWindow {
            alert.beginSheetModal(for: w) { _ in }
        } else {
            alert.runModal()
        }
    }

    @MainActor
    private static func showRepackSuccess(archiveName: String, originalURL: URL) {
        // Post notification so EditorWindowController can show a banner (same pattern as .ngArchiveExtracted)
        NotificationCenter.default.post(
            name: .ngRepackComplete,
            object: nil,
            userInfo: ["archiveName": archiveName, "archiveURL": originalURL])

        // Also show a brief non-blocking sheet so the user sees confirmation immediately
        // even if no window is observing the notification.
        let alert = NSAlert()
        alert.messageText = "Repacked successfully"
        alert.informativeText = "\(archiveName) has been updated."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "OK")
        if let w = NSApp.keyWindow {
            alert.beginSheetModal(for: w) { response in
                if response == .alertFirstButtonReturn {
                    NSWorkspace.shared.activateFileViewerSelecting([originalURL])
                }
            }
        } else {
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([originalURL])
            }
        }
    }
}

#endif

// MARK: - ExtractionInterceptor

private struct ExtractionInterceptor: OpenInterceptor {

    private static let officeExtensions: Set<String> = [
        "pdf",
        "docx", "docm", "dotx", "dotm", "odt", "ott",
        "xlsx", "xlsm", "xltx", "xltm", "ods", "ots",
        "pptx", "pptm", "potx", "potm", "odp", "otp",
        "doc", "xls", "ppt",
        "pages", "numbers", "key",
    ]

    func intercept(_ url: URL) async -> OpenOutcome? {
        let ext = url.pathExtension.lowercased()

        // 1. Known office formats → OfficeExtractor (takes priority over archive classification
        //    so .docx/.xlsx/.pptx go through the office path, not NGArchiveExtractor).
        if Self.officeExtensions.contains(ext) {
            await MainActor.run { ExtractionHUD.shared.show(filename: url.lastPathComponent) }
            let text = await OfficeExtractor.extract(url: url)
            await MainActor.run { ExtractionHUD.shared.hide() }
            guard let text else { return nil }
            return writeTemp(content: text,
                             name: baseName(url) + "-extracted",
                             ext: outputExt(for: ext),
                             displayName: url.lastPathComponent)
        }

        // 2. Archive kinds → NGArchiveExtractor → open the best focus file.
        let kind = NGBinaryClassifier.classify(url)
        if kind.isArchive {
            await MainActor.run { ExtractionHUD.shared.show(filename: url.lastPathComponent) }
            let result = await NGArchiveExtractor().extract(url, kind: kind)
            await MainActor.run { ExtractionHUD.shared.hide() }
            switch result {
            case .success(let folder, let focusFile):
                // Show the extracted archive as a browsable folder tree in the sidebar,
                // with the best entry file focused in the editor.
                return .openFolder(folder, focus: focusFile, displayName: url.lastPathComponent)
            case .failure(let note):
                return .openTransformed(temp: note,
                                        displayName: url.lastPathComponent + " (extraction failed)",
                                        syntax: nil)
            }
        }

        // 3a. Images → open *natively* as a raw-byte hex view (the ScanEngine `.hex` viewport
        //     over the full file). Returning nil lets the normal open pipeline route the image to
        //     the hex viewport, so its real bytes live in `ctx.buffer` — editable and decodable.
        //     The P29 Hex⇄Picture feature decodes those bytes into a live preview and re-renders
        //     on edit. (Previously images were dumped as the first 4096 bytes to a temp .txt,
        //     which truncated the file and made a real/reactive preview impossible.)
        if kind == .image { return nil }

        // 3b. Other known binary media (audio/video/executable/database) → readable info + hex
        //     dump. Route by the classified kind so these never fall through to a text decode
        //     (a .ico would otherwise "decode" as UTF-16 garbage and open as mojibake).
        switch kind {
        case .audio, .video, .executable, .database:
            let text = BinaryProbe.readableFallback(url: url)
            return writeTemp(content: text,
                             name: baseName(url) + "-binary",
                             ext: "txt",
                             displayName: url.lastPathComponent)
        default:
            break
        }

        // 4. Any other binary file → hex dump fallback.
        if BinaryProbe.isBinary(url) {
            let text = BinaryProbe.readableFallback(url: url)
            return writeTemp(content: text,
                             name: baseName(url) + "-binary",
                             ext: "txt",
                             displayName: url.lastPathComponent)
        }

        return nil
    }

    // MARK: Helpers

    /// Syntax extension for the transformed result.
    private func outputExt(for sourceExt: String) -> String {
        switch sourceExt {
        case "xlsx", "xlsm", "xltx", "xltm", "ods", "ots": return "csv"
        default: return "txt"
        }
    }

    private func baseName(_ url: URL) -> String {
        url.deletingPathExtension().lastPathComponent
    }

    private func writeTemp(content: String, name: String, ext: String,
                           displayName: String) -> OpenOutcome? {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("ng-open-\(name)-\(UUID().uuidString).\(ext)")
        do {
            try content.write(to: tmp, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        return .openTransformed(temp: tmp, displayName: displayName, syntax: nil)
    }
}
