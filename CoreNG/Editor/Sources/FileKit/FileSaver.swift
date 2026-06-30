import Foundation
import BufferKit

public enum FileSaver {
    public static func encodedBytesForSave(
        buffer: DocumentBuffer,
        metadata m: OpenMetadata,
        overrideEncoding: TextEncoding? = nil
    ) async throws -> Data {
        let len = await buffer.byteLength
        let bytes = (try? await buffer.read(byteRange: 0..<len)) ?? []
        let lf = Data(bytes)
        let enc = overrideEncoding ?? m.encoding
        let withEOL = LineEnding.restore(lf, to: m.lineEnding)
        var out: Data
        if enc.stringEncoding == .utf8 {
            out = withEOL
        } else {
            let s = String(decoding: withEOL, as: UTF8.self)
            guard let d = s.data(using: enc.stringEncoding, allowLossyConversion: false)
            else { throw FileKitError.lossyEncodingRefused(enc) }
            out = d
        }
        if m.hadBOM || enc == .utf8BOM {
            let bomData = Data(enc.bom)
            out = bomData + out
        }
        return out
    }
}
