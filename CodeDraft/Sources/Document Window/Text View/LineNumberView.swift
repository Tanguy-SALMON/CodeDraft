//
//  LineNumberView.swift
//
//  CotEditor
//  https://coteditor.com
//
//  Created by nakamuxu on 2005-03-30.
//
//  ---------------------------------------------------------------------------
//
//  © 2004-2007 nakamuxu
//  © 2014-2026 1024jp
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
import Combine
import CoreText.CTFont
import SwiftUI
import Defaults
import LineEnding
import StringUtils

final class LineNumberView: NSView {
    
    private struct DrawingInfo: Equatable {
        
        var fontSize: CGFloat
        var charWidth: CGFloat
        var digitGlyphs: [CGGlyph]
        var tickLength: CGFloat
        
        
        init(font: CGFont, fontSize: CGFloat, scale: CGFloat) {
            
            self.fontSize = scale * fontSize
            
            let ctFont = CTFontCreateWithGraphicsFont(font, self.fontSize, nil, nil)
            self.digitGlyphs = (0...9).map { ctFont.glyph(for: Character(String($0))) }
            self.charWidth = ctFont.advance(for: self.digitGlyphs[8]).width  // use '8' to get width
            
            self.tickLength = self.fontSize / 3
        }
    }
    
    
    private enum ColorStrength: Double {
        
        case normal = 0.6
        case bold = 1.0
        case stroke = 0.4
        
        static let highContrastCoefficient = 0.4
    }
    
    
    // MARK: Public Properties
    
    var orientation: NSLayoutManager.TextLayoutOrientation = .horizontal {
        
        didSet {
            if !self.isHiddenOrHasHiddenAncestor {
                self.invalidateThickness()
            }
        }
    }
    
    @Invalidating(.display) var layoutDirection: NSUserInterfaceLayoutDirection = .leftToRight
    
    
    // MARK: Private Properties
    
    private let lineNumberFont: CGFont = NSFont.lineNumberFont().cgFont
    private let boldLineNumberFont: CGFont = NSFont.lineNumberFont(weight: .medium).cgFont
    private let highContrastBoldLineNumberFont: CGFont = NSFont.lineNumberFont(weight: .semibold).cgFont
    
    private let minimumNumberOfDigits = 3
    
    private weak let textView: NSTextView?
    
    private var drawingInfo: DrawingInfo
    @Invalidating(.display, .intrinsicContentSize) private var thickness: Double = 32
    
    @Invalidating(.display) private var textColor: NSColor = .textColor
    @Invalidating(.display) private var backgroundColor: NSColor = .textBackgroundColor
    
    private var textViewObservers: Set<AnyCancellable> = []

    private var draggingInfo: DraggingInfo?

    /// The width of the change-marker bar drawn at the text-facing edge of the gutter.
    private static let changeMarkerBarWidth: CGFloat = 3
    /// How far in from that edge a click still counts as hitting the marker strip.
    private static let changeMarkerHitWidth: CGFloat = 11
    /// Skip the (whole-document) diff above this length, matching the syntax-highlighting gate.
    private static let changeMarkerMaximumLength = 4_000_000

    private var revertPopover: NSPopover?
    
    
    // MARK: Lifecycle
    
    init(textView: NSTextView) {
        
        self.textView = textView
        self.drawingInfo = DrawingInfo(font: self.lineNumberFont, fontSize: textView.font!.pointSize, scale: textView.scale)
        
        super.init(frame: .zero)
        
        self.observeTextView(textView)
    }
    
    
    required init(coder: NSCoder) {
        
        fatalError("init(coder:) has not been implemented")
    }
    
    
    // MARK: View Methods
    
    override func accessibilityLabel() -> String? {
        
        String(localized: "Line Numbers", table: "Document", comment: "accessibility label")
    }
    
    
    override var isOpaque: Bool {
        
        self.textView?.isOpaque != false
    }
    
    
    override var isHidden: Bool {
        
        didSet {
            if !self.isHidden {
                self.invalidateThickness()
            }
        }
    }
    
    
    override var intrinsicContentSize: NSSize {
        
        switch self.orientation {
            case .horizontal:
                NSSize(width: self.thickness, height: NSView.noIntrinsicMetric)
            case .vertical:
                NSSize(width: NSView.noIntrinsicMetric, height: self.thickness + self.safeAreaInsets.top)
            @unknown default:
                fatalError()
        }
    }
    
    
    override func draw(_ dirtyRect: NSRect) {
        
        NSGraphicsContext.saveGraphicsState()
        
        // fill background
        if self.isOpaque {
            self.backgroundColor.setFill()
            dirtyRect.intersection(self.bounds).fill()
        }
        
        self.drawNumbers(in: dirtyRect)

        NSGraphicsContext.restoreGraphicsState()

        // change markers paint in the view's own (untransformed) coordinate space
        self.drawChangeMarkers(in: dirtyRect)
    }
    
    
    // MARK: Private Methods
    
    /// The total number of lines in the text view.
    private var numberOfLines: Int {
        
        guard let textView = self.textView else { return 0 }
        
        return textView.lineNumber(at: textView.string.length)
    }
    
    
    /// Returns line number font for selected lines by considering the current accessibility setting.
    private var effectiveBoldLineNumberFont: CGFont {
        
        NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            ? self.highContrastBoldLineNumberFont
            : self.boldLineNumberFont
    }
    
    
    /// Draws line numbers.
    ///
    /// - Parameter rect: The drawing rectangle.
    private func drawNumbers(in rect: NSRect) {
        
        guard
            let textView = self.textView,
            let layoutManager = textView.layoutManager as? LayoutManager
        else { return }
        
        guard
            let range = textView.range(for: textView.visibleRect, withoutAdditionalLayout: true),
            let context = NSGraphicsContext.current?.cgContext
        else { return assertionFailure() }
        
        let drawingInfo = self.drawingInfo
        
        context.setFont(self.lineNumberFont)
        context.setFontSize(drawingInfo.fontSize)
        context.setFillColor(self.foregroundColor().cgColor)
        context.setStrokeColor(self.foregroundColor(.stroke).cgColor)
        
        // workaround issue #1938 that numbers don't get the soft edge effect (2026-03, macOS 26.4)
        context.clip(to: self.safeAreaRect)
        
        let isVerticalText = textView.layoutOrientation == .vertical
        let scale = textView.scale
        
        // adjust drawing coordinate
        let relativePoint = self.convert(NSPoint.zero, from: textView)
        let originOffset = scale * textView.textContainerOrigin.y
        let lineOffset = scale * layoutManager.baselineOffset(for: textView.layoutOrientation)
        switch textView.layoutOrientation {
            case .horizontal:
                context.translateBy(x: self.safeAreaRect.maxX, y: relativePoint.y - originOffset)
            case .vertical:
                context.translateBy(x: relativePoint.x - originOffset, y: 0)
            @unknown default: fatalError()
        }
        
        // draw labels
        let options: NSTextView.LineEnumerationOptions = isVerticalText ? .onlySelectionBoundary : []
        textView.enumerateLineFragments(in: range, options: options) { lineRect, lineNumber, isSelected in
            let y = (scale * -lineRect.minY) - lineOffset
            
            // draw tick
            if isVerticalText {
                let rect = CGRect(x: y.rounded() + 0.5, y: 1, width: 0, height: drawingInfo.tickLength)
                context.stroke(rect, width: scale)
            }
            
            // skip intermediate lines by vertical orientation
            let drawsNumber = !isVerticalText || lineNumber.isMultiple(of: 5) || lineNumber == 1 || lineNumber == self.numberOfLines
            guard isSelected || drawsNumber else { return }
            
            let digits = lineNumber.digits
            
            // calculate base position
            let basePosition = isVerticalText
                ? CGPoint(x: y + drawingInfo.charWidth * Double(digits.count) / 2, y: drawingInfo.fontSize)
                : CGPoint(x: -drawingInfo.charWidth, y: y)
            
            // get glyphs and positions
            let positions: [CGPoint] = digits.indices
                .map { basePosition.offsetBy(dx: -Double($0 + 1) * drawingInfo.charWidth) }
            let glyphs: [CGGlyph] = digits
                .map { drawingInfo.digitGlyphs[$0] }
            
            // draw number
            if isSelected {
                context.setFillColor(self.foregroundColor(.bold).cgColor)
                context.setFont(self.effectiveBoldLineNumberFont)
            }
            context.showGlyphs(glyphs, at: positions)
            if isSelected {
                context.setFillColor(self.foregroundColor().cgColor)
                context.setFont(self.lineNumberFont)
            }
        }
    }
    
    
    /// Draws the git-style change markers (added / modified / deleted) at the text-facing edge of the
    /// gutter, next to every line changed since the last save.
    ///
    /// Paints in the view's own coordinate space — each visible line fragment is converted from the
    /// text view, sidestepping the digit-drawing transform — so bars line up with the text whatever
    /// the scroll position, scale, or wrapping.
    ///
    /// - Parameter dirtyRect: The drawing rectangle.
    private func drawChangeMarkers(in dirtyRect: NSRect) {

        guard
            UserDefaults.standard[.showsChangeMarkers],
            self.orientation == .horizontal,
            let textView = self.textView as? EditorTextView,
            let theme = textView.theme,
            (textView.textStorage?.length ?? 0) <= Self.changeMarkerMaximumLength
        else { return }

        let result = textView.changeMarkerResult()
        guard !result.isEmpty else { return }

        guard let range = textView.range(for: textView.visibleRect, withoutAdditionalLayout: true) else { return }

        let barWidth = Self.changeMarkerBarWidth
        let isRTL = self.layoutDirection == .rightToLeft
        let barX = isRTL ? 0 : self.bounds.width - barWidth

        let addedColor = theme.insertion.color
        let modifiedColor = theme.modification.color
        let deletedColor = theme.deletion.color

        var lastLineRect: NSRect?
        var lastLineNumber = 0

        // `lineRect` is in text-container coordinates; lift it into the text view's own space by the
        // container origin before converting to the gutter, so bars/wedges sit on the same baseline as
        // the line numbers (which apply the very same `textContainerOrigin.y` offset).
        let origin = textView.textContainerOrigin

        textView.enumerateLineFragments(in: range, options: []) { lineRect, lineNumber, _ in
            let rect = self.convert(lineRect.offsetBy(dx: origin.x, dy: origin.y), from: textView)
            lastLineRect = rect
            lastLineNumber = lineNumber

            // a deletion sits *above* the surviving line: a wedge at its top edge
            if let removed = result.deletions[lineNumber], !removed.isEmpty {
                self.drawDeletionWedge(atY: rect.maxY, barX: barX, isRTL: isRTL, color: deletedColor)
            }

            guard let change = result.lineKinds[lineNumber] else { return }

            // round both edges independently so the bars of consecutive changed lines tile
            // seam-free (rounding y + height separately can open 1-px gaps between them)
            let y = rect.minY.rounded()
            (change.kind == .added ? addedColor : modifiedColor).setFill()
            NSRect(x: barX, y: y, width: barWidth, height: rect.maxY.rounded() - y).fill()
        }

        // a deletion past the final line → a wedge at the bottom edge of the last line
        if result.trailingDeletion != nil, lastLineNumber >= self.numberOfLines, let rect = lastLineRect {
            self.drawDeletionWedge(atY: rect.minY, barX: barX, isRTL: isRTL, color: deletedColor)
        }
    }


    /// Draws a small triangular wedge marking a deletion point at the given vertical position.
    private func drawDeletionWedge(atY y: CGFloat, barX: CGFloat, isRTL: Bool, color: NSColor) {

        color.setFill()

        let y = y.rounded()  // center the tip on the pixel grid so both slopes anti-alias evenly
        let halfHeight: CGFloat = 4
        let depth = Self.changeMarkerBarWidth + 3
        let path = NSBezierPath()

        // Anchor the tip on the gutter's text-facing edge and extend the base inward, so the wedge
        // always stays within the view's bounds (a tip past the edge gets clipped — truncated point).
        if isRTL {  // gutter on the right, wedge points left toward the text (left edge)
            let tipX = barX  // == 0
            path.move(to: NSPoint(x: tipX + depth, y: y - halfHeight))
            path.line(to: NSPoint(x: tipX + depth, y: y + halfHeight))
            path.line(to: NSPoint(x: tipX, y: y))
        } else {  // gutter on the left, wedge points right toward the text (right edge)
            let tipX = barX + Self.changeMarkerBarWidth  // == bounds.width
            path.move(to: NSPoint(x: tipX - depth, y: y - halfHeight))
            path.line(to: NSPoint(x: tipX - depth, y: y + halfHeight))
            path.line(to: NSPoint(x: tipX, y: y))
        }

        path.close()
        path.fill()
    }


    /// Returns foreground color by considering the current accessibility setting.
    ///
    /// - Parameter strength: The color strength.
    /// - Returns: The foreground color adjusted for the current accessibility setting.
    private func foregroundColor(_ strength: ColorStrength = .normal) -> NSColor {
        
        let fraction = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            ? strength.rawValue + ColorStrength.highContrastCoefficient
            : strength.rawValue
        
        return fraction < 1
            ? self.textColor.withAlphaComponent(1 - fraction)
            : self.textColor
    }
    
    
    /// Updates parameters related to drawing and layout based on textView's status.
    private func invalidateDrawingInfo() {
        
        guard
            let textView = self.textView,
            let editorFont = textView.font
        else { return assertionFailure() }
        
        let drawingInfo = DrawingInfo(font: self.lineNumberFont, fontSize: editorFont.pointSize, scale: textView.scale)
        
        guard self.drawingInfo != drawingInfo else { return }
        
        self.drawingInfo = drawingInfo
        self.needsDisplay = true
        
        self.invalidateThickness()
    }
    
    
    /// Updates receiver's thickness based on drawingInfo and textView's status.
    private func invalidateThickness() {
        
        let thickness: Double
        let drawingInfo = self.drawingInfo
        switch self.orientation {
            case .horizontal:
                let numberOfDigits = max(self.numberOfLines.digits.count, self.minimumNumberOfDigits)
                thickness = max(Double(numberOfDigits + 2) * drawingInfo.charWidth, 32)
            case .vertical:
                thickness = max(2 * drawingInfo.fontSize + drawingInfo.tickLength, 20)
            @unknown default:
                fatalError()
        }
        
        self.thickness = thickness.rounded(.up)
    }
    
    
    /// Observes textView's update to update line number drawing.
    ///
    /// - Parameter textView: The text view to observe.
    private func observeTextView(_ textView: NSTextView) {
        
        assert(textView.enclosingScrollView?.contentView != nil)
        
        self.textViewObservers = [
            // workaround the issue where the view is trucked under the titlebar area (2025-09, macOS 26)
            self.publisher(for: \.safeAreaInsets)
                .filter { [weak self] _ in self?.orientation == .vertical }
                .sink { [weak self] _ in self?.invalidateIntrinsicContentSize() },
            
            NotificationCenter.default.publisher(for: NSTextStorage.didProcessEditingNotification, object: textView.textStorage)
                .map { $0.object as! NSTextStorage }
                .filter { $0.editedMask.contains(.editedCharacters) }
                .sink { [weak self] _ in
                    // -> The digit of the line numbers affect thickness.
                    if self?.orientation == .horizontal {
                        self?.invalidateThickness()
                    }
                    // the buffer changed → the cached change-marker diff is stale
                    (self?.textView as? EditorTextView)?.changeTracker.invalidate()
                    self?.needsDisplay = true
                },
            
            NotificationCenter.default.publisher(for: EditorTextView.DidLiveChangeSelectionMessage.name, object: textView)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: textView)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: textView.enclosingScrollView?.contentView)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            textView.publisher(for: \.defaultParagraphStyle?.lineHeightMultiple)
                .sink { [weak self] _ in self?.needsDisplay = true },
            
            textView.publisher(for: \.textColor, options: .initial)
                .compactMap(\.self)
                .sink { [weak self] in self?.textColor = $0 },
            
            textView.publisher(for: \.backgroundColor, options: .initial)
                .sink { [weak self] in self?.backgroundColor = $0 },
            
            textView.publisher(for: \.font)
                .sink { [weak self] _ in self?.invalidateDrawingInfo() },
            
            textView.publisher(for: \.scale)
                .sink { [weak self] _ in self?.invalidateDrawingInfo() },
        ]
    }
}


// MARK: - Controlling Text View

extension LineNumberView {
    
    private struct DraggingInfo {
        
        var index: Int
        var selectedRanges: [NSRange]
    }
    
    
    // MARK: View Methods
    
    /// Scrolls parent textView with scroll event.
    override func scrollWheel(with event: NSEvent) {
        
        self.textView?.scrollWheel(with: event)
    }
    
    
    /// Starts selecting correspondent lines in text view with a dragging / clicking event.
    override func mouseDown(with event: NSEvent) {
        
        guard
            let textView = self.textView,
            let window = self.window
        else { return assertionFailure() }

        // a click on the change-marker strip of a changed line opens the revert popover instead of
        // starting a line selection
        if self.orientation == .horizontal,
           UserDefaults.standard[.showsChangeMarkers],
           self.presentChangeMarkerPopover(with: event, textView: textView, window: window)
        {
            return
        }

        // get start point
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let index = textView.characterIndex(for: point)
        
        let selectedRanges = textView.selectedRanges.map(\.rangeValue)
        
        self.draggingInfo = DraggingInfo(index: index, selectedRanges: selectedRanges)
        
        // for single click event
        self.selectLines(with: event)
    }
    
    
    /// Selects lines while dragging event.
    override func mouseDragged(with event: NSEvent) {

        // only extend a selection that actually began on this view with `mouseDown`;
        // stray drags forwarded from other gestures (e.g. magnify on resize) arrive
        // with no active dragging session and must be ignored, not treated as a fault
        guard self.draggingInfo != nil else { return }

        self.selectLines(with: event)
    }
    
    
    /// Ends selecting correspondent lines in text view with drag event.
    override func mouseUp(with event: NSEvent) {
        
        self.draggingInfo = nil
    }
    
    
    // MARK: Private Methods
    
    /// Selects lines while dragging event.
    ///
    /// - Parameter event: The dragging event.
    private func selectLines(with event: NSEvent) {
        
        guard
            let textView = self.textView,
            let window = self.window,
            let draggingInfo = self.draggingInfo
        else { return assertionFailure() }
        
        // scroll text view if needed
        let point = textView.convert(event.locationInWindow, from: nil)  // textView-based
        textView.scrollToVisible(NSRect(origin: point, size: .zero))
        
        // move focus to textView
        window.makeFirstResponderDiscardingMarkedText(textView)
        
        // select lines
        let pointInScreen = window.convertPoint(toScreen: event.locationInWindow)
        let currentIndex = textView.characterIndex(for: pointInScreen)
        let clickedIndex = draggingInfo.index
        let string = textView.string as NSString
        let currentLineRange = string.lineRange(at: currentIndex)
        let clickedLineRange = string.lineRange(at: clickedIndex)
        var range = currentLineRange.union(clickedLineRange)
        
        let affinity: NSSelectionAffinity = (currentIndex < clickedIndex) ? .upstream : .downstream
        
        // with Command key (add selection)
        if event.modifierFlags.contains(.command) {
            var selectedRanges: [NSRange] = []
            var intersects = false
            
            for selectedRange in draggingInfo.selectedRanges {
                if selectedRange.lowerBound <= range.lowerBound, range.upperBound <= selectedRange.upperBound {  // exclude
                    let range1 = NSRange(selectedRange.lowerBound..<range.lowerBound)
                    let range2 = NSRange(range.upperBound..<selectedRange.upperBound)
                    
                    if !range1.isEmpty {
                        selectedRanges.append(range1)
                    }
                    if !range2.isEmpty {
                        selectedRanges.append(range2)
                    }
                    
                    intersects = true
                    continue
                }
                
                // add
                selectedRanges.append(selectedRange)
            }
            
            if !intersects {  // add current dragging selection
                selectedRanges.append(range)
            }
            
            textView.setSelectedRanges(selectedRanges as [NSValue], affinity: affinity, stillSelecting: false)
            
            return
        }
        
        // with Shift key (expand selection)
        if event.modifierFlags.contains(.shift) {
            let selectedRange = textView.selectedRange
            
            if selectedRange.contains(currentIndex) {  // reduce
                let inUpperSelection = (currentIndex - selectedRange.lowerBound) < selectedRange.length / 2
                range = inUpperSelection  // clicked upper half section of selected range
                    ? NSRange(currentIndex..<selectedRange.upperBound)
                    : NSRange(selectedRange.lowerBound..<currentLineRange.upperBound)
                
            } else {  // expand
                range.formUnion(selectedRange)
            }
        }
        
        textView.setSelectedRange(range, affinity: affinity, stillSelecting: false)
    }


    // MARK: Change Markers

    /// What a change-marker click targets.
    private enum ChangeRevertTarget {

        case line(Int, ChangeTracker.LineChange)   // an added or modified current line
        case deletion(Int, String)                 // text removed above the given 1-based line
        case trailingDeletion(String)              // text removed past the final line
    }


    /// Shows the revert popover if the event hit the marker strip of a changed line.
    ///
    /// - Returns: `true` if a popover was presented (and the click consumed).
    private func presentChangeMarkerPopover(with event: NSEvent, textView: NSTextView, window: NSWindow) -> Bool {

        guard
            let editorTextView = textView as? EditorTextView,
            let theme = editorTextView.theme
        else { return false }

        // hit-test the strip at the text-facing edge of the gutter
        let localPoint = self.convert(event.locationInWindow, from: nil)
        let isRTL = self.layoutDirection == .rightToLeft
        let inStrip = isRTL
            ? localPoint.x <= Self.changeMarkerHitWidth
            : localPoint.x >= self.bounds.width - Self.changeMarkerHitWidth
        guard inStrip else { return false }

        let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
        let index = textView.characterIndex(for: screenPoint)
        let lineNumber = textView.lineNumber(at: index)

        let result = editorTextView.changeMarkerResult()

        let target: ChangeRevertTarget
        if let change = result.lineKinds[lineNumber] {
            target = .line(lineNumber, change)
        } else if let removed = result.deletions[lineNumber] {
            target = .deletion(lineNumber, removed)
        } else if let removed = result.trailingDeletion, lineNumber >= self.numberOfLines {
            target = .trailingDeletion(removed)
        } else {
            return false
        }

        self.showRevertPopover(for: target, textView: editorTextView, theme: theme, at: localPoint)

        return true
    }


    /// Builds and presents the revert popover for the resolved target.
    private func showRevertPopover(for target: ChangeRevertTarget, textView: EditorTextView, theme: Theme, at localPoint: NSPoint) {

        let kind: ChangeMarkerRevertView.Kind
        let oldText: String?
        switch target {
            case .line(_, let change):
                kind = (change.kind == .added) ? .added : .modified
                oldText = change.oldText
            case .deletion(_, let removed), .trailingDeletion(let removed):
                kind = .deleted
                oldText = removed
        }

        // the popover echoes the clicked marker in the theme's own change colors
        let markerColor: NSColor = switch kind {
            case .added: theme.insertion.color
            case .modified: theme.modification.color
            case .deleted: theme.deletion.color
        }

        let rootView = ChangeMarkerRevertView(
            kind: kind,
            oldText: oldText,
            markerColor: Color(nsColor: markerColor),
            accentColor: Color(nsColor: theme.effectiveAccentColor)
        ) { [weak self, weak textView] in
            guard let self, let textView else { return }
            self.performRevert(target, textView: textView)
            self.revertPopover?.performClose(nil)
        }

        let controller = NSHostingController(rootView: rootView)
        controller.sizingOptions = .preferredContentSize

        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        popover.contentViewController = controller
        self.revertPopover = popover

        // anchor on the marker strip itself (not the raw click point), so the arrow
        // always points at the bar no matter where in the hit strip the click fell
        let isRTL = self.layoutDirection == .rightToLeft
        let anchor = NSRect(x: isRTL ? 0 : self.bounds.width - Self.changeMarkerHitWidth,
                            y: localPoint.y - 1,
                            width: Self.changeMarkerHitWidth, height: 2)
        popover.show(relativeTo: anchor, of: self, preferredEdge: isRTL ? .minX : .maxX)
    }


    /// Restores the saved text for a single hunk as one undoable edit.
    private func performRevert(_ target: ChangeRevertTarget, textView: EditorTextView) {

        let string = textView.string as NSString
        let lineEnding = textView.lineEnding.string
        let actionName = String(localized: "Revert Change", comment: "undo action name")

        switch target {
            case .line(let line, let change):
                switch change.kind {
                    case .added:
                        guard let range = ChangeTracker.rangeToDeleteLine(line, in: string) else { return }
                        textView.replace(with: "", range: range,
                                         selectedRange: NSRange(location: range.location, length: 0),
                                         actionName: actionName)
                    case .modified:
                        guard
                            let range = ChangeTracker.characterRange(ofLine: line, in: string, includingTerminator: false),
                            let oldText = change.oldText
                        else { return }
                        textView.replace(with: oldText, range: range, selectedRange: nil, actionName: actionName)
                }

            case .deletion(let line, let removed):
                guard let range = ChangeTracker.characterRange(ofLine: line, in: string, includingTerminator: false) else { return }
                let start = NSRange(location: range.location, length: 0)
                textView.replace(with: removed + lineEnding, range: start,
                                 selectedRange: NSRange(location: range.location, length: 0),
                                 actionName: actionName)

            case .trailingDeletion(let removed):
                let end = NSRange(location: string.length, length: 0)
                textView.replace(with: lineEnding + removed, range: end, selectedRange: nil, actionName: actionName)
        }
    }
}
