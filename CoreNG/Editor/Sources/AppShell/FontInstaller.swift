import AppKit

/// Downloads a curated set of monospace fonts straight to `~/Library/Fonts` — the same
/// mechanism as the repo's `install-fonts.sh`, reimplemented natively so it can run from the
/// app itself (no Terminal, no admin rights). Fonts are never bundled into the app: they're
/// fetched on demand from each project's GitHub release and copied into the user's own font
/// library, exactly like dragging a .ttf onto Font Book.
enum FontInstaller {

    /// name kept only for the progress callback; url is the release zip.
    static let catalog: [(name: String, url: URL)] = [
        ("JetBrains Mono", URL(string: "https://github.com/JetBrains/JetBrainsMono/releases/download/v2.304/JetBrainsMono-2.304.zip")!),
        ("Fira Code", URL(string: "https://github.com/tonsky/FiraCode/releases/download/6.2/Fira_Code_v6.2.zip")!),
        ("Hack", URL(string: "https://github.com/source-foundry/Hack/releases/download/v3.003/Hack-v3.003-ttf.zip")!),
        ("Cascadia Code", URL(string: "https://github.com/microsoft/cascadia-code/releases/download/v2407.24/CascadiaCode-2407.24.zip")!),
        ("Monaspace", URL(string: "https://github.com/githubnext/monaspace/releases/download/v1.400/monaspace-static-v1.400.zip")!),
        ("Commit Mono", URL(string: "https://github.com/eigilnikolajsen/commit-mono/releases/download/v1.143/CommitMono-1.143.zip")!),
        ("Departure Mono", URL(string: "https://github.com/rektdeckard/departure-mono/releases/download/v1.500/DepartureMono-1.500.zip")!),
    ]

    enum InstallEvent {
        case starting(String)
        case failed(String, String)
        case done(installedCount: Int)
    }

    /// Downloads + unzips every catalog entry into `~/Library/Fonts`, then registers the new
    /// files with the font system so they show up in `NSFontManager` without an app relaunch.
    /// Runs entirely off the main actor; `onEvent` is called back on the main actor for UI use.
    static func installAll(onEvent: @escaping @MainActor (InstallEvent) -> Void) async {
        let dest = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Fonts")
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        var installed = 0
        for entry in catalog {
            await onEvent(.starting(entry.name))
            do {
                let (zipURL, _) = try await URLSession.shared.download(from: entry.url)
                let workDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: workDir) }

                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                unzip.arguments = ["-oq", zipURL.path, "-d", workDir.path]
                try unzip.run()
                unzip.waitUntilExit()
                try? FileManager.default.removeItem(at: zipURL)

                let fontFiles = enumerateFontFiles(in: workDir)
                for file in fontFiles {
                    let target = dest.appendingPathComponent(file.lastPathComponent)
                    try? FileManager.default.removeItem(at: target)
                    try FileManager.default.copyItem(at: file, to: target)
                    CTFontManagerRegisterFontsForURL(target as CFURL, .process, nil)
                    installed += 1
                }
            } catch {
                await onEvent(.failed(entry.name, error.localizedDescription))
            }
        }
        await onEvent(.done(installedCount: installed))
    }

    private static func enumerateFontFiles(in dir: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var result: [URL] = []
        for case let url as URL in e {
            let ext = url.pathExtension.lowercased()
            if ext == "ttf" || ext == "otf" { result.append(url) }
        }
        return result
    }
}
