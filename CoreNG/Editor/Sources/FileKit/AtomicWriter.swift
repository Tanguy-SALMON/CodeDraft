import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum AtomicWriter {
    public static func write(_ data: Data, to url: URL, sourcePermissions: mode_t = 0o644) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) && !fm.isWritableFile(atPath: url.path) {
            throw FileKitError.readOnly(url)
        }
        let dir = url.deletingLastPathComponent()
        let tmp = dir.appendingPathComponent(".\(UUID().uuidString).tmp")
        let fd = Darwin.open(tmp.path, O_WRONLY | O_CREAT | O_TRUNC, sourcePermissions)
        guard fd >= 0 else { throw FileKitError.saveFailed(url, posixErrno: errno) }
        var writeErr: FileKitError? = nil
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var off = 0
            let total = raw.count
            while off < total {
                let n = Darwin.write(fd, base.advanced(by: off), total - off)
                if n < 0 {
                    if errno == EINTR { continue }
                    writeErr = FileKitError.saveFailed(url, posixErrno: errno)
                    return
                }
                off += n
            }
        }
        if let err = writeErr {
            Darwin.close(fd)
            Darwin.unlink(tmp.path)
            throw err
        }
        if Darwin.fsync(fd) != 0 {
            let e = errno
            Darwin.close(fd)
            Darwin.unlink(tmp.path)
            throw FileKitError.saveFailed(url, posixErrno: e)
        }
        Darwin.close(fd)
        if Darwin.rename(tmp.path, url.path) != 0 {
            let e = errno
            Darwin.unlink(tmp.path)
            throw FileKitError.saveFailed(url, posixErrno: e)
        }
    }
}
