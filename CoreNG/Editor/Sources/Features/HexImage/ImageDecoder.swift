import Foundation

#if canImport(AppKit)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// MARK: - P29 ImageDecoder
//
// Pure, platform-graphics-only decode of raw bytes into a CGImage, tolerant of corruption.
// The whole point: an edit that breaks the format must still produce *something* on screen —
// glitched pixels, not a blank error. Decision ladder:
//   1. ImageIO decodes cleanly            → .ok
//   2. ImageIO returns a partial raster   → .partial   (truncated JPEG/PNG shows a garbled tail)
//   3. ImageIO can't produce any image    → .corrupt   (raw bytes painted as pixels = "static")
//
// Format coverage is whatever ImageIO knows: PNG, JPEG, GIF, TIFF, BMP, HEIC/HEIF, WebP, ICO,
// ICNS, camera RAW, … (see `supportedUTIs`). The raw-byte fallback is format-independent, so
// even an unknowable blob renders as a deterministic pixel field.

public struct ImageMeta: Sendable, Equatable {
    public var width: Int
    public var height: Int
    public var bitDepth: Int
    public var colorModel: String   // "RGB", "Gray", "RGBA", …
    public var utType: String       // e.g. "public.png"
    public var byteCount: Int

    /// A slim one-line summary for the info pill: `PNG · 1024×1024 · 8-bit RGB · 41 KB`.
    public func summary() -> String {
        let fmt = utType.split(separator: ".").last.map { $0.uppercased() } ?? "IMAGE"
        let size = ByteCountFormatter.string(fromByteCount: Int64(byteCount), countStyle: .file)
        return "\(fmt) · \(width)×\(height) · \(bitDepth)-bit \(colorModel) · \(size)"
    }
}

public enum DecodeResult {
    case ok(CGImage, ImageMeta)
    case partial(CGImage, ImageMeta)      // decoded, but the source was incomplete/invalid
    case corrupt(CGImage, note: String)   // structured decode failed → raw-byte pixel field
    case empty                            // no bytes at all
}

public enum ImageDecoder {

    /// UTIs ImageIO can decode on this OS — used only for the eligibility probe's fast path.
    public static let supportedUTIs: Set<String> = {
        (CGImageSourceCopyTypeIdentifiers() as? [String]).map(Set.init) ?? []
    }()

    /// True if these bytes (and/or the file's UTI) look like a decodable image. Cheap: only
    /// creates a source and reads its type + header status — no full raster decode.
    public static func isImage(_ bytes: [UInt8], url: URL?) -> Bool {
        if let url, let t = UTType(filenameExtension: url.pathExtension.lowercased()),
           t.conforms(to: .image) {
            return true
        }
        guard !bytes.isEmpty else { return false }
        let data = Data(bytes) as CFData
        guard let src = CGImageSourceCreateWithData(data, nil) else { return false }
        if let uti = CGImageSourceGetType(src) as String?, supportedUTIs.contains(uti) { return true }
        let status = CGImageSourceGetStatusAtIndex(src, 0)
        return status == .statusComplete || status == .statusIncomplete
    }

    /// Decode bytes into a CGImage, never failing outright — corruption becomes visible pixels.
    public static func decode(_ bytes: [UInt8]) -> DecodeResult {
        guard !bytes.isEmpty else { return .empty }
        let data = Data(bytes)

        if let src = CGImageSourceCreateWithData(data as CFData,
                                                 [kCGImageSourceShouldCache: false] as CFDictionary),
           CGImageSourceGetCount(src) > 0,
           let image = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            let meta = metadata(src: src, image: image, byteCount: bytes.count)
            switch CGImageSourceGetStatusAtIndex(src, 0) {
            case .statusComplete:
                return .ok(image, meta)
            default:
                // Reading header / incomplete / invalid but a raster came back → show the glitch.
                return .partial(image, meta)
            }
        }

        // No structured image at all → paint the raw bytes as pixels ("datamosh / TV static").
        return .corrupt(rawField(bytes), note: "Decode failed — showing raw bytes")
    }

    // MARK: - Raw-byte pixel field (the "weird pixels")

    /// Interpret the bytes directly as RGBA pixels laid out in a near-square grid. Deterministic,
    /// format-agnostic, and always non-nil — this is what makes a broken image *look* broken
    /// instead of disappearing.
    static func rawField(_ bytes: [UInt8]) -> CGImage {
        let bpp = 4
        let pixels = max(1, bytes.count / bpp)
        let side = max(1, Int(Double(pixels).squareRoot()))
        let width = side, height = side
        let rowBytes = width * bpp
        let needed = rowBytes * height

        var buf = [UInt8](repeating: 0, count: needed)
        let n = min(needed, bytes.count)
        buf.withUnsafeMutableBytes { dst in
            bytes.withUnsafeBytes { src in
                dst.copyBytes(from: UnsafeRawBufferPointer(rebasing: src[0..<n]))
            }
        }
        // Force full opacity so partial/zero alpha bytes don't render as invisible pixels.
        var i = 3
        while i < needed { buf[i] = 0xFF; i += bpp }

        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let provider = CGDataProvider(data: Data(buf) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: rowBytes, space: cs, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
            ?? onePixel()
    }

    private static func onePixel() -> CGImage {
        let px: [UInt8] = [0xFF, 0x00, 0xFF, 0xFF]   // magenta = "here be dragons"
        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        let provider = CGDataProvider(data: Data(px) as CFData)!
        return CGImage(width: 1, height: 1, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: 4, space: cs, bitmapInfo: info, provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    private static func metadata(src: CGImageSource, image: CGImage, byteCount: Int) -> ImageMeta {
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] ?? [:]
        let uti = (CGImageSourceGetType(src) as String?) ?? "public.data"
        let model: String = {
            switch image.alphaInfo {
            case .none, .noneSkipLast, .noneSkipFirst:
                return image.colorSpace?.model == .monochrome ? "Gray" : "RGB"
            default:
                return "RGBA"
            }
        }()
        let depth = (props[kCGImagePropertyDepth] as? Int) ?? image.bitsPerComponent
        return ImageMeta(width: image.width, height: image.height, bitDepth: depth,
                         colorModel: model, utType: uti, byteCount: byteCount)
    }
}

#endif
