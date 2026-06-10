//
//  TextFind+CasePreserving.swift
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

/// The detected case shape of a matched string, used to morph a replacement to match.
enum CaseShape {

    /// Every cased character is lowercase (e.g. "color", "αβγ").
    case allLower

    /// Every cased character is uppercase and the string contains more than one
    /// cased character — prevents single-letter ambiguity (e.g. "COLOR", "ΑΒΓ").
    case allUpper

    /// First cased character is uppercase; all subsequent cased characters are lowercase
    /// (e.g. "Color", "Über").
    case capitalized

    /// Anything else: mixed/camel case, no cased characters, numbers, symbols.
    case mixed
}


extension String {

    /// Detects the case shape of the receiver.
    ///
    /// The detection uses locale-independent Swift `String` case transformation so it is
    /// correct for arbitrary Unicode text.
    var caseShape: CaseShape {

        // Collect only cased scalars (those that change under lowercasing or uppercasing).
        // We work on `Character` so that multi-scalar grapheme clusters are treated as one unit.
        let cased = self.filter { $0.isCased }

        guard !cased.isEmpty else { return .mixed }

        let allLow = cased.allSatisfy { String($0) == String($0).lowercased() }
        let allUp  = cased.allSatisfy { String($0) == String($0).uppercased() }

        switch (allLow, allUp) {
            case (true, false):
                return .allLower

            case (false, true):
                // Single-character: "A" is both the capitalised and all-upper shape.
                // Return .capitalized for single cased characters so that, e.g., replacing
                // "a" with "foo" when found as "A" gives "Foo" (not "FOO").
                return cased.count == 1 ? .capitalized : .allUpper

            case (false, false):
                // Mixed: check if it's the capitalised shape.
                // First cased character uppercase; all remaining cased characters lowercase.
                let first = cased.first!
                let rest  = cased.dropFirst()
                let firstUp  = String(first) == String(first).uppercased()
                let restLow  = rest.allSatisfy { String($0) == String($0).lowercased() }
                return (firstUp && restLow) ? .capitalized : .mixed

            case (true, true):
                // All characters are both lower AND upper — no cased letters (e.g. digits only).
                return .mixed
        }
    }


    /// Returns the string transformed to match the given `CaseShape`.
    ///
    /// Uses locale-independent Swift `String` case APIs throughout.
    /// Non-alphabetic content (digits, symbols) is unaffected.
    ///
    /// - Parameter shape: The target case shape.
    /// - Returns: A copy of the receiver with casing adjusted, or the receiver unchanged
    ///   when `shape` is `.mixed`.
    func applyingCaseShape(_ shape: CaseShape) -> String {

        switch shape {
            case .allLower:
                return self.lowercased()

            case .allUpper:
                return self.uppercased()

            case .capitalized:
                // Upper-case the very first cased character; lower-case everything else.
                // We iterate by `Character` (grapheme cluster) to avoid splitting scalars.
                var result = ""
                result.reserveCapacity(self.unicodeScalars.count)
                var foundFirstCased = false

                for ch in self {
                    if !foundFirstCased, ch.isCased {
                        foundFirstCased = true
                        result.append(contentsOf: String(ch).uppercased())
                    } else {
                        result.append(contentsOf: String(ch).lowercased())
                    }
                }
                return result

            case .mixed:
                return self
        }
    }
}
