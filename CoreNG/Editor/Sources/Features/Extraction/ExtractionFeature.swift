import Foundation
import HostKit

// MARK: - ExtractionFeature

/// Wave 1 feature: open-intercepts office/PDF files + binary files.
/// Registers one OpenInterceptor; no per-document wiring needed.
@MainActor
public final class ExtractionFeature: AppFeature {
    public init() {}

    public func registerApp(_ app: AppContext, services: FeatureServices) {
        app.openRouter.add(ExtractionInterceptor())
    }
}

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

        if Self.officeExtensions.contains(ext) {
            guard let text = await OfficeExtractor.extract(url: url) else { return nil }
            return writeTemp(content: text,
                             name: baseName(url) + "-extracted",
                             ext: outputExt(for: ext),
                             displayName: url.lastPathComponent)
        }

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
