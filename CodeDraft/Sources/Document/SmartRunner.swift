//
//  SmartRunner.swift
//
//  CodeDraft
//  A fork of CotEditor — https://coteditor.com
//
//  Created by Tanguy Salmon in 2026.
//
//  ---------------------------------------------------------------------------
//
//  © 2026 Tanguy Salmon
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  https://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import Foundation

/// The action the play button should take for a given file.
///
/// `SmartRunner` resolves a file to exactly one of these; the window controller
/// performs the side effect. Keeping the decision pure makes it unit-testable.
enum FileAction: Equatable {

    /// Execute `command` (with `$FILE` substituted) in a terminal.
    case run(command: String)

    /// Hand the URL to LaunchServices to open in its system-default app.
    case openExternally(URL)

    /// Reveal the URL in Finder, because no *other* app can sensibly open it
    /// (e.g. CodeDraft is itself the default handler). `reason` is shown to the user.
    case revealInFinder(URL, reason: String)
}


// MARK: - Script Catalog

/// Maps file types to the command that runs them, and sniffs shebangs.
///
/// Interpreters are referenced by bare name (`python3`, `node`, …) and resolved
/// through the user's login-shell PATH at launch time — never hardcoded to a
/// package-manager prefix — so Homebrew, pyenv, nvm, asdf, etc. all work.
enum ScriptCatalog {

    /// Extension (lowercased, no dot) → command template using `$FILE`.
    static let commands: [String: String] = [
        "py": "python3 $FILE",
        "sh": "bash $FILE",
        "bash": "bash $FILE",
        "zsh": "zsh $FILE",
        "command": "zsh $FILE",
        "js": "node $FILE",
        "mjs": "node $FILE",
        "cjs": "node $FILE",
        "ts": "npx -y tsx $FILE",
        "rb": "ruby $FILE",
        "pl": "perl $FILE",
        "php": "php $FILE",
        "lua": "lua $FILE",
        "swift": "swift $FILE",
        "r": "Rscript $FILE",
        "go": "go run $FILE",
    ]


    /// The run command for a file extension, or `nil` if the extension isn't a known script type.
    ///
    /// - Parameter ext: The file extension, with or without a leading dot; case-insensitive.
    static func command(forExtension ext: String) -> String? {

        let key = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
        return self.commands[key.lowercased()]
    }


    /// Syntax display name (as used by SyntaxManager, e.g. "Python", "Shell Script")
    /// → run command template using `$FILE`. Lets a detected-but-extension-less draft run.
    static let commandsBySyntaxName: [String: String] = [
        "Python": "python3 $FILE",
        "Shell Script": "bash $FILE",
        "JavaScript": "node $FILE",
        "TypeScript": "npx -y tsx $FILE",
        "Ruby": "ruby $FILE",
        "Perl": "perl $FILE",
        "PHP": "php $FILE",
        "Lua": "lua $FILE",
        "Swift": "swift $FILE",
        "R": "Rscript $FILE",
        "Go": "go run $FILE",
    ]


    /// The run command for a detected syntax name, or `nil` if that language isn't runnable.
    ///
    /// - Parameter name: The syntax display name (e.g. `"Python"`), as reported by `SyntaxManager`.
    static func command(forSyntaxName name: String?) -> String? {

        guard let name else { return nil }
        return self.commandsBySyntaxName[name]
    }


    /// Whether the given first line is a shebang (`#!…`).
    ///
    /// Leading whitespace is tolerated; an empty or non-`#!` line returns `false`.
    static func hasShebang(_ firstLine: String?) -> Bool {

        guard let line = firstLine else { return false }
        return line.trimmingCharacters(in: .whitespaces).hasPrefix("#!")
    }
}


// MARK: - Resolver

/// Decides, purely, what the play button should do for a file.
enum SmartRunner {

    /// Resolves the action for an on-disk file.
    ///
    /// Decision order:
    /// 1. A `#!` shebang → run the file directly (`chmod +x` then execute).
    /// 2. A known script extension → run with its mapped interpreter.
    /// 3. A detected syntax name (e.g. for an extension-less `.draft`) → run with its mapped interpreter.
    /// 4. Otherwise open in the system-default app — unless that app is CodeDraft
    ///    itself, in which case reveal in Finder (so the action is never a silent no-op).
    ///
    /// - Parameters:
    ///   - url: The resolved file URL on disk (already saved).
    ///   - firstLine: The file's first line, for shebang sniffing (may be `nil`).
    ///   - defaultAppIsSelf: `true` when LaunchServices' default app for this file is CodeDraft.
    ///   - syntaxName: The syntax display name detected by `SyntaxManager` (may be `nil`).
    ///     Used as a fallback when the file extension is not a known script type.
    /// - Returns: The single action to perform.
    static func resolveAction(url: URL, firstLine: String?, defaultAppIsSelf: Bool, syntaxName: String? = nil) -> FileAction {

        if ScriptCatalog.hasShebang(firstLine) {
            return .run(command: "chmod +x $FILE && $FILE")
        }

        if let command = ScriptCatalog.command(forExtension: url.pathExtension) {
            return .run(command: command)
        }

        // Detected-language fallback: a draft/extension-less file whose syntax we recognise.
        if let command = ScriptCatalog.command(forSyntaxName: syntaxName) {
            return .run(command: command)
        }

        if defaultAppIsSelf {
            let reason = String(localized: "Runner.reveal.defaultIsSelf",
                                defaultValue: "CodeDraft is the default app for this file type.",
                                table: "Document",
                                comment: "shown when a file's default app is CodeDraft itself, so it's revealed in Finder instead")
            return .revealInFinder(url, reason: reason)
        }

        return .openExternally(url)
    }


    /// Recovers the original archive URL for a document opened from a binary/office file.
    ///
    /// Binary files are extracted into a sibling `<name>.extracted/` folder; the original
    /// lives next to it as `<name>`. Given any URL inside (or naming) that folder, this
    /// walks up to the `.extracted` directory and strips the suffix.
    ///
    /// - Parameter url: A URL that is, or is contained within, a `*.extracted` folder.
    /// - Returns: The original file URL if it exists on disk, otherwise `nil`.
    static func originalURL(forExtractedURL url: URL) -> URL? {

        // Walk up to the `.extracted` directory component.
        var folder = url
        while folder.pathExtension != "extracted" {
            let parent = folder.deletingLastPathComponent()
            // `deletingLastPathComponent()` appends ".." at the root instead of staying put
            // (e.g. "/" -> "/../"), so `parent != folder` never trips there — it would loop
            // forever allocating URLs. Stop as soon as the path stops getting shorter.
            guard parent.pathComponents.count < folder.pathComponents.count else { return nil }
            folder = parent
        }

        let original = folder.deletingPathExtension()
        return FileManager.default.fileExists(atPath: original.path) ? original : nil
    }
}
