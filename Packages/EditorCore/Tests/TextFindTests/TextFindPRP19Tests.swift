//
//  TextFindPRP19Tests.swift
//  Tests
//
//  CotEditor — personal fork
//  Tests for PRP 19 Phase 1: case-preserving replace + search escape unescape.
//

import Foundation
import Testing
import ValueRange
@testable import TextFind


// MARK: - CaseShape detection

struct CaseShapeTests {

    // MARK: Basic Latin

    @Test func allLowerBasicLatin() {
        #expect("color".caseShape == .allLower)
    }

    @Test func capitalizedBasicLatin() {
        #expect("Color".caseShape == .capitalized)
    }

    @Test func allUpperBasicLatin() {
        #expect("COLOR".caseShape == .allUpper)
    }

    @Test func mixedCaseBasicLatin() {
        #expect("cOlOr".caseShape == .mixed)
    }

    /// A single cased character that is upper → `.capitalized` (not `.allUpper`), per spec.
    @Test func singleCasedCharUpperIsCapitalized() {
        #expect("A".caseShape == .capitalized)
    }

    @Test func singleCasedCharLowerIsAllLower() {
        #expect("a".caseShape == .allLower)
    }

    /// Digits only → no cased characters → `.mixed`.
    @Test func digitsOnlyIsMixed() {
        #expect("123".caseShape == .mixed)
    }

    /// Empty string → no cased characters → `.mixed`.
    @Test func emptyStringIsMixed() {
        #expect("".caseShape == .mixed)
    }

    // MARK: Unicode / accented characters

    /// "État" — first char uppercase É, rest lowercase t, a, t → `.capitalized`.
    @Test func accentedCapitalized() {
        #expect("État".caseShape == .capitalized)
    }

    /// "café" — all lowercase (c, a, f, é) → `.allLower`.
    @Test func accentedAllLower() {
        #expect("café".caseShape == .allLower)
    }

    /// "CAFÉ" — all uppercase → `.allUpper`.
    @Test func accentedAllUpper() {
        #expect("CAFÉ".caseShape == .allUpper)
    }

    /// Greek all-lower.
    @Test func greekAllLower() {
        #expect("αβγ".caseShape == .allLower)
    }

    /// Greek all-upper, more than one cased char → `.allUpper`.
    @Test func greekAllUpper() {
        #expect("ΑΒΓ".caseShape == .allUpper)
    }

    /// Symbols + digits, no cased characters → `.mixed`.
    @Test func symbolsIsMixed() {
        #expect("!@#$1".caseShape == .mixed)
    }

    /// Camel-case → `.mixed`.
    @Test func camelCaseIsMixed() {
        #expect("camelCase".caseShape == .mixed)
    }

    /// "über" — ü is lowercase, b, e, r also lowercase → `.allLower`.
    @Test func uberAllLower() {
        #expect("über".caseShape == .allLower)
    }

    /// "Über" — Ü uppercase, b e r lowercase → `.capitalized`.
    @Test func uberCapitalized() {
        #expect("Über".caseShape == .capitalized)
    }
}


// MARK: - applyingCaseShape round-trips

struct ApplyingCaseShapeTests {

    @Test func applyAllUpperToLowerWord() {
        #expect("world".applyingCaseShape(.allUpper) == "WORLD")
    }

    @Test func applyAllLowerToUpperWord() {
        #expect("WORLD".applyingCaseShape(.allLower) == "world")
    }

    @Test func applyCapitalizedToLowerWord() {
        #expect("world".applyingCaseShape(.capitalized) == "World")
    }

    @Test func applyCapitalizedToUpperWord() {
        #expect("WORLD".applyingCaseShape(.capitalized) == "World")
    }

    /// `.mixed` leaves the string unchanged.
    @Test func applyMixedReturnsSelf() {
        #expect("camelCase".applyingCaseShape(.mixed) == "camelCase")
    }

    /// Capitalized: only first cased char uppercased; remaining lowercased.
    @Test func applyCapitalizedFirstCharOnly() {
        #expect("hELLO".applyingCaseShape(.capitalized) == "Hello")
    }

    /// Digits are not cased — they pass through unchanged under any shape.
    @Test func applyAllUpperDigitsPassThrough() {
        #expect("abc123".applyingCaseShape(.allUpper) == "ABC123")
    }

    @Test func applyAllLowerDigitsPassThrough() {
        #expect("ABC123".applyingCaseShape(.allLower) == "abc123")
    }

    /// Capitalized with leading digit: first cased char is after the digit.
    @Test func applyCapitalizedLeadingDigit() {
        #expect("3words".applyingCaseShape(.capitalized) == "3Words")
    }

    /// Unicode: apply allUpper to accented word.
    @Test func applyAllUpperAccented() {
        #expect("café".applyingCaseShape(.allUpper) == "CAFÉ")
    }

    @Test func applyCapitalizedAccented() {
        #expect("état".applyingCaseShape(.capitalized) == "État")
    }

    /// Empty string is a no-op for all shapes.
    @Test func applyToEmptyString() {
        #expect("".applyingCaseShape(.allLower) == "")
        #expect("".applyingCaseShape(.allUpper) == "")
        #expect("".applyingCaseShape(.capitalized) == "")
        #expect("".applyingCaseShape(.mixed) == "")
    }

    /// Round-trip: detect shape then reapply should be idempotent for clear shapes.
    @Test func roundTripAllLower() {
        let s = "colour"
        #expect(s.applyingCaseShape(s.caseShape) == s)
    }

    @Test func roundTripAllUpper() {
        let s = "COLOUR"
        #expect(s.applyingCaseShape(s.caseShape) == s)
    }

    @Test func roundTripCapitalized() {
        let s = "Colour"
        #expect(s.applyingCaseShape(s.caseShape) == s)
    }
}


// MARK: - unescapingSearchEscapes

struct UnescapingSearchEscapesTests {

    @Test func unescapeTab() {
        #expect("a\\tb".unescapingSearchEscapes == "a\tb")
    }

    @Test func unescapeNewline() {
        #expect("x\\ny".unescapingSearchEscapes == "x\ny")
    }

    @Test func unescapeCarriageReturn() {
        #expect("x\\ry".unescapingSearchEscapes == "x\ry")
    }

    @Test func unescapeBackslash() {
        #expect("\\\\".unescapingSearchEscapes == "\\")
    }

    @Test func unescapeUnicodeScalar4Digits() {
        // U+1F600 GRINNING FACE emoji
        #expect("\\u{1F600}".unescapingSearchEscapes == "😀")
    }

    @Test func unescapeUnicodeScalarShort() {
        // U+0041 LATIN CAPITAL LETTER A
        #expect("\\u{41}".unescapingSearchEscapes == "A")
    }

    @Test func unescapeUnicodeScalarWithSurroundingText() {
        #expect("hi\\u{1F600}bye".unescapingSearchEscapes == "hi😀bye")
    }

    /// Unrecognised escape sequence → pass both characters through verbatim.
    @Test func unknownEscapePassesThrough() {
        #expect("no\\qescape".unescapingSearchEscapes == "no\\qescape")
    }

    /// Unrecognised numeric escape → verbatim.
    @Test func numericEscapePassesThrough() {
        #expect("\\1".unescapingSearchEscapes == "\\1")
    }

    /// Trailing lone backslash → verbatim (not dropped).
    @Test func trailingBackslashPassesThrough() {
        #expect("abc\\".unescapingSearchEscapes == "abc\\")
    }

    /// A string with no escapes → unchanged.
    @Test func noEscapeUnchanged() {
        #expect("hello world".unescapingSearchEscapes == "hello world")
    }

    /// Empty string → empty string.
    @Test func emptyStringUnchanged() {
        #expect("".unescapingSearchEscapes == "")
    }

    /// Multiple escapes in sequence.
    @Test func multipleEscapes() {
        #expect("\\n\\t\\r".unescapingSearchEscapes == "\n\t\r")
    }

    /// Two consecutive backslashes → one literal backslash; text after continues normally.
    @Test func doubleBackslashThenText() {
        #expect("\\\\n".unescapingSearchEscapes == "\\n")
    }

    /// Malformed \u without braces → both characters pass through verbatim.
    @Test func malformedUnicodeEscapeNoBrace() {
        #expect("\\u0041".unescapingSearchEscapes == "\\u0041")
    }

    /// Malformed \u{} with empty braces → verbatim.
    @Test func malformedUnicodeEscapeEmptyBraces() {
        #expect("\\u{}".unescapingSearchEscapes == "\\u{}")
    }

    /// Malformed \u with non-hex content → verbatim.
    @Test func malformedUnicodeEscapeNonHex() {
        // "\\u{ZZZZ}" — Z is not a hex digit, parseUnicodeScalar returns nil.
        // The \u pair passes through verbatim; {ZZZZ} is emitted literally.
        // Expected: the raw string unchanged.
        #expect("\\u{ZZZZ}".unescapingSearchEscapes == "\\u{ZZZZ}")
    }

    /// Unicode BMP character.
    @Test func unicodeScalarBMP() {
        // U+00E9 é LATIN SMALL LETTER E WITH ACUTE
        #expect("\\u{E9}".unescapingSearchEscapes == "é")
    }
}


// MARK: - preservesCase via TextFind.replace and replaceAll

struct PreservesCaseReplaceTests {

    // Convenience: build a TextFind in textual mode searching the full string.
    private func makeTextFind(
        for text: String,
        find: String,
        selectedRange: NSRange? = nil
    ) throws -> TextFind {
        let range = selectedRange ?? NSRange(location: 0, length: (text as NSString).length)
        return try TextFind(for: text, findString: find,
                            mode: .textual(options: .caseInsensitive, fullWord: false),
                            selectedRanges: [range])
    }

    // MARK: replace(with:preservesCase:) — single match

    @Test func replacePreservesCaseLower() throws {
        let tf = try makeTextFind(for: "color", find: "color",
                                  selectedRange: NSRange(location: 0, length: 5))
        let item = try #require(tf.replace(with: "colour", preservesCase: true))
        #expect(item.value == "colour")
    }

    @Test func replacePreservesCaseCapitalized() throws {
        let tf = try makeTextFind(for: "Color", find: "color",
                                  selectedRange: NSRange(location: 0, length: 5))
        let item = try #require(tf.replace(with: "colour", preservesCase: true))
        #expect(item.value == "Colour")
    }

    @Test func replacePreservesCaseUpper() throws {
        let tf = try makeTextFind(for: "COLOR", find: "color",
                                  selectedRange: NSRange(location: 0, length: 5))
        let item = try #require(tf.replace(with: "colour", preservesCase: true))
        #expect(item.value == "COLOUR")
    }

    @Test func replacePreservesCaseOff() throws {
        let tf = try makeTextFind(for: "COLOR", find: "color",
                                  selectedRange: NSRange(location: 0, length: 5))
        let item = try #require(tf.replace(with: "colour", preservesCase: false))
        #expect(item.value == "colour")
    }

    // MARK: replaceAll(with:preservesCase:) — all occurrences

    @Test func replaceAllPreservesCase() throws {
        let text = "color Color COLOR"
        // Full-string scope: selectedRange covers all; we need inSelection: false (default).
        let tf = try TextFind(for: text, findString: "color",
                              mode: .textual(options: .caseInsensitive, fullWord: false))
        let (items, _) = tf.replaceAll(with: "colour", preservesCase: true) { _, _, _ in }

        // There should be one replacement item covering the whole string.
        #expect(items.count == 1)
        #expect(items[0].value == "colour Colour COLOUR")
    }

    @Test func replaceAllPreservesCaseOff() throws {
        let text = "color Color COLOR"
        let tf = try TextFind(for: text, findString: "color",
                              mode: .textual(options: .caseInsensitive, fullWord: false))
        let (items, _) = tf.replaceAll(with: "colour", preservesCase: false) { _, _, _ in }

        #expect(items.count == 1)
        #expect(items[0].value == "colour colour colour")
    }

    /// Single-character match "a" → uppercase find "A" → shape is `.capitalized`
    /// → replacement "foo" becomes "Foo".
    @Test func replaceAllSingleCharPreservesCase() throws {
        let text = "A"
        let tf = try TextFind(for: text, findString: "a",
                              mode: .textual(options: .caseInsensitive, fullWord: false))
        let (items, _) = tf.replaceAll(with: "foo", preservesCase: true) { _, _, _ in }

        #expect(items.count == 1)
        #expect(items[0].value == "Foo")
    }

    /// Mixed-case match → shape `.mixed` → replacement unchanged.
    @Test func replaceAllMixedCasePreservesCase() throws {
        let text = "camelCase"
        let tf = try TextFind(for: text, findString: "camelcase",
                              mode: .textual(options: .caseInsensitive, fullWord: false))
        let (items, _) = tf.replaceAll(with: "dromedaryCase", preservesCase: true) { _, _, _ in }

        #expect(items.count == 1)
        #expect(items[0].value == "dromedaryCase")
    }

    /// Unicode: "ÉTAT" all-upper → replacement morphed to all-upper.
    @Test func replaceAllUnicodePreservesCase() throws {
        let text = "état"
        let tf = try TextFind(for: text, findString: "état",
                              mode: .textual(options: .caseInsensitive, fullWord: false))
        let (items, _) = tf.replaceAll(with: "state", preservesCase: true) { _, _, _ in }

        #expect(items.count == 1)
        // "état" is all-lower → replacement stays all-lower.
        #expect(items[0].value == "state")
    }
}
