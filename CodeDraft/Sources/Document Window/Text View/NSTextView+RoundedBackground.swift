//
//  NSTextView+RoundedBackground.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by 1024jp on 2018-05-08.
//
//  ---------------------------------------------------------------------------
//
//  © 2018-2026 1024jp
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

import AppKit


private extension NSRange {

    /// Returns the portions of `self` that do not overlap any range in `others`.
    func subtracting(_ others: [NSRange]) -> [NSRange] {

        var result = [self]
        for other in others {
            result = result.flatMap { $0.subtracting(other) }
        }
        return result
    }

    private func subtracting(_ other: NSRange) -> [NSRange] {

        let selfEnd = self.location + self.length
        let otherEnd = other.location + other.length

        guard other.location < selfEnd, otherEnd > self.location else { return [self] }

        var result: [NSRange] = []
        if self.location < other.location {
            result.append(NSRange(location: self.location, length: other.location - self.location))
        }
        if otherEnd < selfEnd {
            result.append(NSRange(location: otherEnd, length: selfEnd - otherEnd))
        }
        return result
    }
}


extension NSAttributedString.Key {

    static let roundedBackgroundColor = NSAttributedString.Key("roundedBackgroundColor")
    /// Rounded background used to mark text-finder search matches (kept separate from
    /// `.roundedBackgroundColor` so search and instance highlighting don't clobber each other).
    static let roundedSearchBackgroundColor = NSAttributedString.Key("roundedSearchBackgroundColor")
}


extension NSTextView {

    // MARK: Public Methods

    /// Draws rounded background rects for `.roundedBackgroundColor` temporary attributes in the layout manager.
    ///
    /// - Note: This API requires TextKit 1.
    ///
    /// - Parameters:
    ///   - dirtyRange: The character range to draw.
    ///   - dirtyRect: The bounds to draw.
    final func drawRoundedBackground(range dirtyRange: NSRange, in dirtyRect: NSRect) {

        guard let layoutManager = self.layoutManager else { return }

        // Selected ranges are excluded from search-match drawing so the selection color
        // always wins — otherwise the match highlight overwrites the selection background.
        let selectedRanges = self.selectedRanges.map(\.rangeValue)

        var coloredPaths: [NSColor: [NSBezierPath]] = [:]
        for key in [NSAttributedString.Key.roundedBackgroundColor, .roundedSearchBackgroundColor] {
            layoutManager.enumerateTemporaryAttribute(key, type: NSColor.self, in: dirtyRange) { color, range, _ in
                let drawRanges: [NSRange] = key == .roundedSearchBackgroundColor
                    ? range.subtracting(selectedRanges)
                    : [range]

                for drawRange in drawRanges {
                    let paths = self.roundedRectPaths(for: drawRange)
                        .filter { $0.bounds.intersects(dirtyRect) }
                    guard !paths.isEmpty else { continue }
                    coloredPaths[color, default: []] += paths
                }
            }
        }

        guard !coloredPaths.isEmpty else { return }

        NSGraphicsContext.saveGraphicsState()

        for (color, paths) in coloredPaths {
            color.setFill()
            for path in paths {
                path.fill()
            }
        }

        NSGraphicsContext.restoreGraphicsState()
    }
    
    
    // MARK: Private Methods
    
    /// Returns fragment bezier paths of which a rounded rect for given range consists.
    ///
    /// - Parameter range: The range to draw the rounded background for.
    /// - Returns: The Bezier paths that compose the rounded background.
    /// - Note: This API requires TextKit 1.
    private func roundedRectPaths(for range: NSRange) -> [NSBezierPath] {
        
        let rects = self.boundingRects(for: range).map(self.centerScanRect)
        
        return rects.map { rect in
            let corners: RectCorner = switch rect {
                case _ where rects.count == 1: .allCorners
                case rects.first:              [.topLeft, .bottomLeft]
                case rects.last:               [.topRight, .bottomRight]
                default:                       []
            }
            let radius = rect.height / 4
            
            return NSBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadius: radius)
        }
    }
}
