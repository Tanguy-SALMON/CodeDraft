import Foundation
import FileKit

public enum Profiler {
    public static func profile(open r: OpenResult) -> DocumentProfile {
        let headBytes = Array(r.originalData.prefix(65536))
        let shape = DocumentProfile.lineShape(headSample: headBytes)
        let ext = r.metadata.url.pathExtension.lowercased()
        let kind = DocumentProfile.sniff(extension: ext, headSample: headBytes, isBinary: r.metadata.isBinary)
        return DocumentProfile(
            byteCount: r.metadata.byteCount,
            ext: ext,
            kind: kind,
            avgLineLength: shape.avg,
            maxLineLength: shape.max,
            hasNewlineInHead: shape.hasNewline,
            isWritable: !r.metadata.isReadOnly,
            isBinary: r.metadata.isBinary,
            encoding: r.metadata.encoding,
            lineEnding: r.metadata.lineEnding,
            isSlowVolume: false,
            isGrowing: false,
            isGenerated: isGenerated(r.metadata.url)
        )
    }

    static func isGenerated(_ url: URL) -> Bool {
        let name = url.lastPathComponent.lowercased()
        let path = url.path.lowercased()
        if name.hasSuffix(".lock") { return true }
        if name.hasSuffix(".min.js") || name.hasSuffix(".min.css") { return true }
        if name.contains(".generated.") { return true }
        if name == "package-lock.json" || name == "yarn.lock" || name == "podfile.lock" { return true }
        if path.contains("/node_modules/") || path.contains("/.build/") { return true }
        if name.hasSuffix(".pb.swift") || name.hasSuffix(".pb.go") { return true }
        return false
    }
}
