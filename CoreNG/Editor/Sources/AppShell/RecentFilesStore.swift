import AppKit

final class RecentFilesStore {
    private let maxRecent = 20
    private let recentsKey = "com.textcore.recents"
    private let favsKey = "com.textcore.favorites"

    func record(_ url: URL) {
        var list = recentURLs()
        list.removeAll { $0 == url }
        list.insert(url, at: 0)
        if list.count > maxRecent { list = Array(list.prefix(maxRecent)) }
        store(list, key: recentsKey)
    }

    func recentURLs() -> [URL] { load(key: recentsKey) }

    func clearRecents() {
        store([], key: recentsKey)
        NSDocumentController.shared.clearRecentDocuments(nil)
    }

    func favoriteURLs() -> [URL] { load(key: favsKey) }

    func addFavorite(_ url: URL) {
        var list = favoriteURLs()
        guard !list.contains(url) else { return }
        list.append(url)
        store(list, key: favsKey)
    }

    func removeFavorite(_ url: URL) {
        var list = favoriteURLs()
        list.removeAll { $0 == url }
        store(list, key: favsKey)
    }

    private func load(key: String) -> [URL] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let paths = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return paths.compactMap { URL(fileURLWithPath: $0) }
    }

    private func store(_ urls: [URL], key: String) {
        let paths = urls.map(\.path)
        if let data = try? JSONEncoder().encode(paths) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func isOnDisk(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}
