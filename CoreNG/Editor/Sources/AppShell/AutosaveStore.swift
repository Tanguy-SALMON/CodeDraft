import Foundation

enum AutosaveStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("TextCore/Autosave", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func url(for docURL: URL) -> URL {
        let name = docURL.lastPathComponent + "_" + docURL.path.hashValue.description + ".autosave"
        return directory.appendingPathComponent(name)
    }

    static func write(_ data: Data, for docURL: URL) {
        let dest = url(for: docURL)
        try? data.write(to: dest, options: .atomic)
    }

    static func remove(for docURL: URL) {
        try? FileManager.default.removeItem(at: url(for: docURL))
    }
}
