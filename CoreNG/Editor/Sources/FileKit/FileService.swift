import Foundation
import BufferKit

private struct FileAttrs {
    var size: Int
    var modDate: Date?
    var writable: Bool
    var isRegular: Bool
}

private func fileAttributes(_ url: URL) throws -> FileAttrs {
    let fm = FileManager.default
    guard let attrs = try? fm.attributesOfItem(atPath: url.path) else {
        throw FileKitError.unreadable(url, posixErrno: errno)
    }
    guard (attrs[.type] as? FileAttributeType) == .typeRegular else {
        throw FileKitError.notAFile(url)
    }
    let size = (attrs[.size] as? Int) ?? 0
    let modDate = attrs[.modificationDate] as? Date
    let writable = fm.isWritableFile(atPath: url.path)
    return FileAttrs(size: size, modDate: modDate, writable: writable, isRegular: true)
}

private let sampleSize = 256 * 1024
private let streamThreshold = 8 * 1024 * 1024

public actor FileService {
    public init() {}

    public func open(_ url: URL) async throws -> OpenResult {
        let attrs = try fileAttributes(url)
        if attrs.size == 0 {
            return emptyResult(url, attrs: attrs)
        }

        // mmap via Foundation (mappedIfSafe = mmap on supported platforms)
        guard let rawData = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            throw FileKitError.unreadable(url, posixErrno: errno)
        }

        let byteCount = rawData.count
        let sampleEnd = min(byteCount, sampleSize)

        let det = rawData.withUnsafeBytes { ptr -> DetectedEncoding in
            let sample = UnsafeRawBufferPointer(rebasing: ptr[0..<sampleEnd])
            return EncodingDetector.bom(in: sample) ?? EncodingDetector.heuristic(sample: sample)
        }

        let eol = rawData.withUnsafeBytes { ptr -> LineEnding in
            let sample = UnsafeRawBufferPointer(rebasing: ptr[0..<sampleEnd])
            return LineEnding.detect(in: sample)
        }

        let isReadOnly = !attrs.writable

        // Fast path: large UTF-8/LF file — zero-copy, return immediately, index in background
        if byteCount > streamThreshold && det.encoding == .utf8 && det.bomLength == 0 && eol == .lf && !det.isBinary {
            let body = det.bomLength > 0 ? rawData.dropFirst(det.bomLength) : rawData
            let buffer = try DocumentBuffer(url: url)
            buffer.startIndexing()
            let meta = OpenMetadata(
                url: url, encoding: det.encoding, hadBOM: det.bomLength > 0,
                lineEnding: eol, isBinary: det.isBinary, byteCount: byteCount,
                isReadOnly: isReadOnly, confidence: det.confidence, modificationDate: attrs.modDate
            )
            let (progStream, cont) = AsyncStream<OpenProgress>.makeStream()
            Task.detached { [buffer] in
                for await p in await buffer.progress() {
                    if p.done { cont.yield(.completed); cont.finish(); break }
                    else { cont.yield(.lineIndexed(upTo: p.indexedBytes)) }
                }
            }
            _ = body
            return OpenResult(buffer: buffer, metadata: meta, progress: progStream, originalData: rawData)
        }

        // Decode full file
        let body: Data = det.bomLength > 0 ? rawData.dropFirst(det.bomLength) : rawData
        let (decoded, finalEncoding, isBinary) = decode(body, det: det)
        let lfData = LineEnding.normalizeToLF(Data(decoded.utf8))

        let buffer: DocumentBuffer
        if lfData.isEmpty {
            buffer = DocumentBuffer.empty()
        } else {
            buffer = try DocumentBuffer(url: writeTemp(lfData))
            buffer.startIndexing()
        }

        let meta = OpenMetadata(
            url: url, encoding: finalEncoding, hadBOM: det.bomLength > 0,
            lineEnding: eol, isBinary: isBinary, byteCount: byteCount,
            isReadOnly: isReadOnly, confidence: det.confidence, modificationDate: attrs.modDate
        )
        let (progStream, cont) = AsyncStream<OpenProgress>.makeStream()
        cont.yield(.completed)
        cont.finish()
        return OpenResult(buffer: buffer, metadata: meta, progress: progStream, originalData: rawData)
    }

    public func reopen(_ r: OpenResult, as enc: TextEncoding) async throws -> OpenResult {
        let rawData = r.originalData
        let bomLen = enc.bom.isEmpty ? 0 : (rawData.withUnsafeBytes { ptr -> Int in
            let p = UnsafeRawBufferPointer(ptr)
            return EncodingDetector.bom(in: p).map { $0.encoding == enc ? $0.bomLength : 0 } ?? 0
        })
        let body: Data = bomLen > 0 ? rawData.dropFirst(bomLen) : rawData
        guard let text = String(data: body, encoding: enc.stringEncoding) else {
            throw FileKitError.unreadable(r.metadata.url, posixErrno: 0)
        }
        let lfData = LineEnding.normalizeToLF(Data(text.utf8))
        let buffer: DocumentBuffer
        if lfData.isEmpty {
            buffer = DocumentBuffer.empty()
        } else {
            buffer = try DocumentBuffer(url: writeTemp(lfData))
            buffer.startIndexing()
        }
        var meta = r.metadata
        meta.encoding = enc
        let (progStream, cont) = AsyncStream<OpenProgress>.makeStream()
        cont.yield(.completed)
        cont.finish()
        return OpenResult(buffer: buffer, metadata: meta, progress: progStream, originalData: rawData)
    }

    public func save(result: OpenResult, to url: URL, overrideEncoding: TextEncoding? = nil) async throws {
        let data = try await FileSaver.encodedBytesForSave(
            buffer: result.buffer,
            metadata: result.metadata,
            overrideEncoding: overrideEncoding
        )
        // suppress watcher events around our own save here (caller holds the watcher)
        try AtomicWriter.write(data, to: url)
    }

    public func watch(_ url: URL) -> (AsyncStream<FileChange>, FileWatcher) {
        makeFileWatcher(url: url)
    }

    // MARK: - private helpers

    private func emptyResult(_ url: URL, attrs: FileAttrs) -> OpenResult {
        let buffer = DocumentBuffer.empty()
        let meta = OpenMetadata(
            url: url, encoding: .utf8, hadBOM: false,
            lineEnding: .lf, isBinary: false, byteCount: 0,
            isReadOnly: !attrs.writable, confidence: 1.0, modificationDate: attrs.modDate
        )
        let (progStream, cont) = AsyncStream<OpenProgress>.makeStream()
        cont.yield(.completed)
        cont.finish()
        return OpenResult(buffer: buffer, metadata: meta, progress: progStream, originalData: Data())
    }
}

private func decode(_ body: Data, det: DetectedEncoding) -> (String, TextEncoding, Bool) {
    if let s = String(data: body, encoding: det.encoding.stringEncoding) {
        return (s, det.encoding, det.isBinary)
    }
    // never-fails fallback: Latin-1 bijection
    let s = String(bytes: Array(body), encoding: .isoLatin1) ?? body.map { Character(UnicodeScalar($0)) }.map(String.init).joined()
    return (s, .isoLatin1, true)
}

// Write data to a temp file and return the URL — used to feed DocumentBuffer(url:)
private func writeTemp(_ data: Data) throws -> URL {
    let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("fk-\(UUID().uuidString).tmp")
    do {
        try data.write(to: tmp)
        return tmp
    } catch {
        throw FileKitError.saveFailed(tmp, posixErrno: 0)
    }
}
