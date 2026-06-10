//
//  TextFind+Escape.swift
//
//  CotEditor
//  https://coteditor.com
//
//  ---------------------------------------------------------------------------
//
//  © 2026 1024jp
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

public import Foundation

public extension String {

    /// Returns the string with a whitelist of escape sequences replaced by their literal
    /// character values, intended for use in **plain (non-regex) search and replacement** strings.
    ///
    /// Recognised escapes:
    /// - `\n`  → U+000A LINE FEED
    /// - `\t`  → U+0009 CHARACTER TABULATION
    /// - `\r`  → U+000D CARRIAGE RETURN
    /// - `\\`  → U+005C REVERSE SOLIDUS
    /// - `\u{XXXX}` (one or more hex digits) → the corresponding Unicode scalar
    ///
    /// Any other escape (e.g. `\q`, `\1`) passes through **verbatim** — no error is thrown.
    /// An isolated trailing backslash also passes through unchanged.
    ///
    /// This helper must **not** be applied to regex patterns or regex replacement templates;
    /// those paths already handle their own escaping.
    var unescapingSearchEscapes: String {

        var result = ""
        result.reserveCapacity(self.unicodeScalars.count)

        var index = self.startIndex

        while index < self.endIndex {
            let ch = self[index]

            // Not a backslash — emit as-is.
            guard ch == "\\" else {
                result.append(ch)
                self.formIndex(after: &index)
                continue
            }

            // Lone trailing backslash — pass through literally.
            let nextIndex = self.index(after: index)
            guard nextIndex < self.endIndex else {
                result.append(ch)
                break
            }

            let next = self[nextIndex]

            switch next {
                case "n":
                    result.append("\n")
                    index = self.index(after: nextIndex)

                case "t":
                    result.append("\t")
                    index = self.index(after: nextIndex)

                case "r":
                    result.append("\r")
                    index = self.index(after: nextIndex)

                case "\\":
                    result.append("\\")
                    index = self.index(after: nextIndex)

                case "u":
                    // Expect \u{XXXX} — one or more hex digits inside braces.
                    let afterU = self.index(after: nextIndex)
                    if afterU < self.endIndex, self[afterU] == "{",
                       let (scalar, end) = self.parseUnicodeScalar(openBrace: afterU) {
                        result.unicodeScalars.append(scalar)
                        index = end
                    } else {
                        // Not a valid \u{...} — pass both characters through unchanged.
                        result.append(ch)
                        result.append(next)
                        index = self.index(after: nextIndex)
                    }

                default:
                    // Unrecognised escape — pass both characters through unchanged.
                    result.append(ch)
                    result.append(next)
                    index = self.index(after: nextIndex)
            }
        }

        return result
    }


    // MARK: Private helpers

    /// Parses a `{XXXX}` Unicode scalar literal starting at `openBrace`.
    ///
    /// - Parameter openBrace: The index of the `{` character.
    /// - Returns: The parsed scalar and the index immediately after `}`, or `nil` if malformed.
    private func parseUnicodeScalar(openBrace: Index) -> (Unicode.Scalar, Index)? {

        var hexStart = self.index(after: openBrace)  // first char after '{'
        var hexDigits = ""

        while hexStart < self.endIndex, self[hexStart] != "}" {
            hexDigits.append(self[hexStart])
            self.formIndex(after: &hexStart)
        }

        // hexStart must now point at '}', and we need at least one hex digit.
        guard hexStart < self.endIndex, self[hexStart] == "}",
              !hexDigits.isEmpty,
              let codePoint = UInt32(hexDigits, radix: 16),
              let scalar = Unicode.Scalar(codePoint)
        else { return nil }

        return (scalar, self.index(after: hexStart))
    }
}
