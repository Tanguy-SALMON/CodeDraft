import Foundation
#if canImport(Darwin)
import Darwin
#endif

public enum FileChange: Sendable {
    case modified, deleted, renamed, attributesChanged
}

public final class FileWatcher: @unchecked Sendable {
    private let url: URL
    private let queue: DispatchQueue
    private var src: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    private var suppressCount: Int = 0
    private var muteUntil: DispatchTime = .now()
    private let lock = NSLock()
    var continuation: AsyncStream<FileChange>.Continuation?

    public init(url: URL) {
        self.url = url
        self.queue = DispatchQueue(label: "filekit.watch.\(url.lastPathComponent)", qos: .utility)
    }

    deinit { stop() }

    func arm(cont: AsyncStream<FileChange>.Continuation) {
        lock.lock(); defer { lock.unlock() }
        self.continuation = cont
        armFD()
    }

    private func armFD() {
        if fd >= 0 { Darwin.close(fd) }
        fd = Darwin.open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .delete, .rename, .attrib],
            queue: queue
        )
        source.setEventHandler { [weak self] in self?.handleFDEvent(source) }
        source.setCancelHandler { [weak self] in
            guard let self else { return }
            if self.fd >= 0 { Darwin.close(self.fd); self.fd = -1 }
        }
        src = source
        source.resume()
    }

    private func handleFDEvent(_ source: DispatchSourceFileSystemObject) {
        let f = source.data
        lock.lock()
        let sup = suppressCount > 0 || DispatchTime.now() < muteUntil
        lock.unlock()
        if f.contains(.delete) || f.contains(.rename) {
            if !sup { continuation?.yield(.modified) }
            rearm()  // inode changed — always re-bind, even on a muted self-save
        } else if f.contains(.write) || f.contains(.extend) {
            if !sup { continuation?.yield(.modified) }
        } else if f.contains(.attrib) {
            if !sup { continuation?.yield(.attributesChanged) }
        }
    }

    private func rearm() {
        src?.cancel()
        src = nil
        // small delay then re-open on new inode
        queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            self?.lock.lock()
            self?.armFD()
            self?.lock.unlock()
        }
    }

    // Self-save suppression is time-based: FS events arrive asynchronously, after a
    // synchronous unsuppress() would have cleared a counter, so we mute for a grace
    // window past the save. Real external edits within ~0.5s of our own save are rare.
    func suppress() { lock.lock(); suppressCount += 1; muteUntil = .now() + 0.5; lock.unlock() }
    func unsuppress() { lock.lock(); suppressCount -= 1; muteUntil = .now() + 0.5; lock.unlock() }

    func stop() {
        src?.cancel(); src = nil
        continuation?.finish()
        continuation = nil
    }
}

public func makeFileWatcher(url: URL) -> (AsyncStream<FileChange>, FileWatcher) {
    let watcher = FileWatcher(url: url)
    var cont: AsyncStream<FileChange>.Continuation?
    let stream = AsyncStream<FileChange> { c in cont = c }
    watcher.arm(cont: cont!)
    cont!.onTermination = { _ in watcher.stop() }
    return (stream, watcher)
}
