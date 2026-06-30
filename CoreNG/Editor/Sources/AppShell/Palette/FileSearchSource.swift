import Foundation

struct FileHit: Sendable {
    let url: URL
    let display: String
}

protocol FileSearchSource: Sendable {
    func search(query: String) -> AsyncStream<FileHit>
}

struct RecentFilesSource: FileSearchSource {
    let recents: @Sendable () -> [URL]

    func search(query: String) -> AsyncStream<FileHit> {
        AsyncStream { cont in
            for url in recents() {
                let name = url.lastPathComponent
                if query.isEmpty
                    || FuzzyMatcher.match(query: query, in: name) != nil
                    || FuzzyMatcher.match(query: query, in: url.path) != nil {
                    cont.yield(FileHit(url: url, display: name))
                }
            }
            cont.finish()
        }
    }
}
