//
//  DraftTag.swift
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

import SwiftUI


// MARK: -

/// A content-derived tag that `DraftClassifier` assigns to a draft.
///
/// Tags are computed by pure local rules (no model, no network) and cached beside the
/// token index in `DraftSearchIndex.Entry`.  They appear as filter chips in the Draft
/// Search panel and as per-result badges.
///
/// The taxonomy is intentionally **small and high-precision**: a tag must reliably describe
/// a well-defined content shape.  Adding cases here is trivial; removing them invalidates
/// user filters — so err on the side of fewer.
enum DraftTag: String, CaseIterable, Hashable, Sendable, Identifiable {

    // MARK: - Cases

    /// Draft contains one or more shell / CLI commands (curl, git, docker, …).
    case command

    /// Draft contains one or more HTTP/FTP/SSH URLs.
    case url

    /// Draft contains one or more e-mail addresses.
    case email

    /// Draft is a GraphQL query, mutation, or subscription fragment.
    case graphql

    /// Draft is or contains a JSON object or array.
    case json

    /// Draft contains a SQL statement (`SELECT … FROM`, `INSERT INTO`, …).
    case sql

    /// Draft contains a likely credential: API key, token, JWT, or high-entropy string.
    ///
    /// This is the most security-relevant tag.  False positives (tagging a normal word as a
    /// secret) erode trust; false negatives miss sensitive content.  The classifier calibrates
    /// toward recall for known key prefixes and toward precision for entropy-based detection.
    case secret

    /// Draft is plain natural-language prose with no recognizable structural tag.
    ///
    /// Acts as the fallback so that ordinary notes still carry one chip.
    case note


    // MARK: - Identifiable

    /// The stable identifier — the raw `String` value of the case.
    var id: String { rawValue }


    // MARK: - Display

    /// The user-facing `#`-prefixed label shown in filter chips and result badges.
    var label: String {
        switch self {
            case .command:  "#command"
            case .url:      "#url"
            case .email:    "#email"
            case .graphql:  "#graphql"
            case .json:     "#json"
            case .sql:      "#sql"
            case .secret:   "#secret"
            case .note:     "#note"
        }
    }

    /// An SF Symbol name appropriate for this tag's semantics.
    ///
    /// All names are verified against the SF Symbols 5 catalogue that ships on macOS 26.
    var symbolName: String {
        switch self {
            case .command:  "terminal"
            case .url:      "link"
            case .email:    "envelope"
            case .graphql:  "point.3.connected.trianglepath.dotted"
            case .json:     "curlybraces"
            case .sql:      "cylinder"
            case .secret:   "key.fill"
            case .note:     "text.alignleft"
        }
    }

    /// A muted per-tag accent tint for badge backgrounds and filter-chip highlights.
    ///
    /// Colors are deliberately desaturated so they read as informational rather than alarming —
    /// except `secret`, which earns a warning-ish orange/red to draw the eye.
    var tint: Color {
        switch self {
            case .command:
                // Terminal green — muted, evokes a classic dark terminal.
                Color(.sRGB, red: 0.25, green: 0.72, blue: 0.35, opacity: 1)

            case .url:
                // Cool slate blue — link-ish but calm.
                Color(.sRGB, red: 0.28, green: 0.52, blue: 0.82, opacity: 1)

            case .email:
                // Teal — friendly, differentiated from url blue.
                Color(.sRGB, red: 0.20, green: 0.68, blue: 0.68, opacity: 1)

            case .graphql:
                // GraphQL brand pink, desaturated.
                Color(.sRGB, red: 0.78, green: 0.30, blue: 0.60, opacity: 1)

            case .json:
                // Amber — warm, data-ish.
                Color(.sRGB, red: 0.85, green: 0.62, blue: 0.18, opacity: 1)

            case .sql:
                // Steel blue — database-ish.
                Color(.sRGB, red: 0.35, green: 0.55, blue: 0.75, opacity: 1)

            case .secret:
                // Warning orange-red — must stand out; credentials demand attention.
                Color(.sRGB, red: 0.90, green: 0.32, blue: 0.20, opacity: 1)

            case .note:
                // Neutral warm gray — unobtrusive fallback.
                Color(.sRGB, red: 0.58, green: 0.56, blue: 0.54, opacity: 1)
        }
    }
}
