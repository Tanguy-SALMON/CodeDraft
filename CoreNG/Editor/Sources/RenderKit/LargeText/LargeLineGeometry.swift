//
//  LargeLineGeometry.swift
//  RenderKit — huge-file read-only viewer (clean-room)
//
//  Pure line/scroll geometry for the LargeTextView. No AppKit — only CGFloat.
//
//  Two regimes:
//  - Normal: content height fits under `maxFrameHeight`; line i sits at an
//    absolute y and the mapping clipOrigin <-> line is exact.
//  - Compressed: the document is too tall for an NSView frame, so the frame
//    is clamped and scroll position maps *proportionally* onto the line
//    space. Visible lines are drawn anchored at the clip top.
//

import CoreGraphics
import Foundation

public struct LargeLineGeometry: Equatable {

    public var lineCount: Int
    public var lineHeight: CGFloat
    public var topInset: CGFloat
    public var maxFrameHeight: CGFloat

    public init(lineCount: Int,
                lineHeight: CGFloat,
                topInset: CGFloat = 4,
                maxFrameHeight: CGFloat = 12_000_000) {
        self.lineCount = max(0, lineCount)
        self.lineHeight = max(1, lineHeight)
        self.topInset = topInset
        self.maxFrameHeight = maxFrameHeight
    }

    /// Uncapped document height: insets top+bottom plus every line.
    public var rawContentHeight: CGFloat {
        topInset * 2 + CGFloat(lineCount) * lineHeight
    }

    /// The height the scrollable document view should actually take.
    public var frameHeight: CGFloat {
        max(1, min(rawContentHeight, maxFrameHeight))
    }

    /// True when the raw height exceeds the frame cap and scrolling becomes
    /// a proportional mapping instead of an exact one.
    public var isCompressed: Bool {
        rawContentHeight > maxFrameHeight
    }

    /// Absolute top y of a line in flipped document coordinates.
    /// Only meaningful when `isCompressed == false`.
    public func absoluteY(forLine line: Int) -> CGFloat {
        topInset + CGFloat(line) * lineHeight
    }

    /// Lines to draw for a given clip window, plus the y (flipped document
    /// coords) at which the first of them should be drawn.
    public func layout(clipOriginY: CGFloat,
                       clipHeight: CGFloat,
                       overdraw: Int) -> (range: Range<Int>, firstLineY: CGFloat) {
        guard lineCount > 0 else { return (0..<0, topInset) }

        if !isCompressed {
            let rawFirst = Int(floor((clipOriginY - topInset) / lineHeight)) - overdraw
            let first = max(0, rawFirst)
            let rawLast = Int(ceil((clipOriginY + clipHeight - topInset) / lineHeight)) + overdraw
            let last = min(lineCount, rawLast)
            let range = first..<max(first, last)
            return (range, absoluteY(forLine: first))
        }

        // Compressed: map scroll fraction onto the first visible line and
        // anchor the drawn window at the clip top so lines never overlap.
        let visibleCount = max(1, Int(ceil(clipHeight / lineHeight)))
        let denom = max(1, frameHeight - clipHeight)
        let frac = min(1, max(0, clipOriginY / denom))
        let scrollableLines = CGFloat(max(0, lineCount - visibleCount))
        let first = Int((frac * scrollableLines).rounded())
        let range = first..<min(lineCount, first + visibleCount + overdraw)
        return (range, clipOriginY)
    }

    /// Clip origin that reveals a given line (used for caret-reveal scrolling).
    public func clipOriginY(toShowLine line: Int, clipHeight: CGFloat) -> CGFloat {
        let maxOrigin = max(0, frameHeight - clipHeight)
        if !isCompressed {
            return min(maxOrigin, max(0, absoluteY(forLine: line) - clipHeight / 2))
        }
        let visibleCount = max(1, Int(ceil(clipHeight / lineHeight)))
        let denom = max(1, frameHeight - clipHeight)
        let scrollableLines = CGFloat(max(1, lineCount - visibleCount))
        let raw = denom * (CGFloat(line) / scrollableLines)
        return min(maxOrigin, max(0, raw))
    }
}
