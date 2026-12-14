//
//  CodeFoldingTextView.swift
//  ShubhranshProxy
//
//  Xcode-style selectable text view with JSON syntax coloring, bracket/parenthesis
//  matching, vertical scope connectors, inline { … } code folding, and Cmd+F search.
//

import AppKit
import SwiftUI

struct CodeFoldingTextView: NSViewRepresentable {
    let text: String
    let isJSON: Bool
    let searchQuery: String
    let activeMatchIndex: Int
    var onActivatePane: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.wantsLayer = true
        scrollView.layer?.masksToBounds = true
        scrollView.contentView.wantsLayer = true
        scrollView.contentView.clipsToBounds = true

        let textView = InteractiveCodeTextView()
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scrollView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.usesFindBar = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        textView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.delegate = context.coordinator
        textView.coordinator = context.coordinator

        let gutter = CodeFoldGutterView(scrollView: scrollView, orientation: .verticalRuler)
        gutter.clientView = textView
        gutter.coordinator = context.coordinator
        gutter.ruleThickness = 52
        gutter.wantsLayer = true
        gutter.clipsToBounds = true

        scrollView.verticalRulerView = gutter
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        scrollView.documentView = textView

        context.coordinator.scrollView = scrollView
        context.coordinator.textView = textView
        context.coordinator.gutterView = gutter
        context.coordinator.applySource(text, isJSON: isJSON, searchQuery: searchQuery, activeMatchIndex: activeMatchIndex)

        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.applySource(text, isJSON: isJSON, searchQuery: searchQuery, activeMatchIndex: activeMatchIndex)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeFoldingTextView
        weak var scrollView: NSScrollView?
        weak var textView: InteractiveCodeTextView?
        weak var gutterView: CodeFoldGutterView?

        private(set) var sourceText: String = ""
        private(set) var isJSON: Bool = true
        private(set) var parsedDoc: ParsedFoldDocument = ParsedFoldDocument(source: "")
        private(set) var renderedDoc: RenderedFoldDocument = RenderedFoldDocument(document: ParsedFoldDocument(source: ""), foldedPairIDs: [])
        private(set) var foldedPairIDs: Set<Int> = []
        private(set) var activeBracketPair: DisplayBracketPair?
        private(set) var hoveredPairID: Int?

        private var lastSearchQuery: String = ""
        private var lastActiveMatchIndex: Int = -1
        private var isUpdatingText = false

        init(parent: CodeFoldingTextView) {
            self.parent = parent
        }

        func applySource(_ newText: String, isJSON: Bool, searchQuery: String, activeMatchIndex: Int) {
            let textChanged = (newText != sourceText) || (isJSON != self.isJSON)
            let searchChanged = (searchQuery != lastSearchQuery) || (activeMatchIndex != lastActiveMatchIndex)

            if textChanged {
                sourceText = newText
                self.isJSON = isJSON
                parsedDoc = ParsedFoldDocument(source: newText)
                foldedPairIDs = []
                activeBracketPair = nil
                hoveredPairID = nil
            }

            if searchChanged && !searchQuery.isEmpty {
                unfoldBlockContainingActiveMatch(query: searchQuery, activeIndex: activeMatchIndex)
            }

            if textChanged || searchChanged {
                lastSearchQuery = searchQuery
                lastActiveMatchIndex = activeMatchIndex
                rerender(scrollToActiveMatch: searchChanged && !searchQuery.isEmpty, searchQuery: searchQuery, activeMatchIndex: activeMatchIndex)
            }
        }

        func toggleFold(pairID: Int) {
            if foldedPairIDs.contains(pairID) {
                foldedPairIDs.remove(pairID)
            } else {
                foldedPairIDs.insert(pairID)
            }
            rerender(scrollToActiveMatch: false, searchQuery: parent.searchQuery, activeMatchIndex: parent.activeMatchIndex)
        }

        func unfoldPair(pairID: Int) {
            guard foldedPairIDs.contains(pairID) else { return }
            foldedPairIDs.remove(pairID)
            rerender(scrollToActiveMatch: false, searchQuery: parent.searchQuery, activeMatchIndex: parent.activeMatchIndex)
        }

        func foldEnclosingAtCursor() {
            guard let tv = textView else { return }
            let sel = tv.selectedRange()
            if let pair = renderedDoc.innermostFoldableDisplayPair(containingDisplayOffset: sel.location) {
                if !foldedPairIDs.contains(pair.id) {
                    foldedPairIDs.insert(pair.id)
                    rerender(scrollToActiveMatch: false, searchQuery: parent.searchQuery, activeMatchIndex: parent.activeMatchIndex)
                }
            }
        }

        func unfoldEnclosingAtCursor() {
            guard let tv = textView else { return }
            let sel = tv.selectedRange()
            if let pill = renderedDoc.foldedPills.first(where: { NSLocationInRange(sel.location, $0.displayRange) || sel.location == $0.displayRange.location || sel.location == NSMaxRange($0.displayRange) }) {
                unfoldPair(pairID: pill.pairID)
            }
        }

        func setHoveredPair(_ pairID: Int?) {
            guard hoveredPairID != pairID else { return }
            hoveredPairID = pairID
            textView?.needsDisplay = true
            gutterView?.needsDisplay = true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingText, let tv = textView else { return }
            parent.onActivatePane?()
            let loc = tv.selectedRange().location
            let matched = renderedDoc.displayPair(atDisplayOffset: loc)
            if matched != activeBracketPair {
                activeBracketPair = matched
                updateBracketHighlightAttributes()
                tv.needsDisplay = true
                gutterView?.needsDisplay = true
            }
        }

        private func unfoldBlockContainingActiveMatch(query: String, activeIndex: Int) {
            guard !query.isEmpty, !sourceText.isEmpty else { return }
            let ns = sourceText as NSString
            var searchStart = 0
            var count = 0
            while searchStart < ns.length {
                let range = ns.range(of: query, options: .caseInsensitive, range: NSRange(location: searchStart, length: ns.length - searchStart))
                if range.location == NSNotFound { break }
                if count == activeIndex {
                    for pid in parsedDoc.foldablePairIDs(containingSourceOffset: range.location) {
                        foldedPairIDs.remove(pid)
                    }
                    break
                }
                count += 1
                searchStart = NSMaxRange(range)
            }
        }

        private func rerender(scrollToActiveMatch: Bool, searchQuery: String, activeMatchIndex: Int) {
            guard let tv = textView, let storage = tv.textStorage else { return }
            isUpdatingText = true
            defer { isUpdatingText = false }

            let savedSelection = tv.selectedRange()
            renderedDoc = RenderedFoldDocument(document: parsedDoc, foldedPairIDs: foldedPairIDs)

            let attributed = buildAttributedText(
                displayText: renderedDoc.displayText,
                isJSON: isJSON,
                foldedPills: renderedDoc.foldedPills,
                searchQuery: searchQuery,
                activeMatchIndex: activeMatchIndex
            )

            storage.setAttributedString(attributed.string)

            let maxLen = (renderedDoc.displayText as NSString).length
            let clampedLoc = min(savedSelection.location, maxLen)
            tv.setSelectedRange(NSRange(location: clampedLoc, length: 0))
            activeBracketPair = renderedDoc.displayPair(atDisplayOffset: clampedLoc)
            updateBracketHighlightAttributes()

            if scrollToActiveMatch, let activeRange = attributed.activeMatchRange {
                tv.scrollRangeToVisible(activeRange)
            }

            tv.needsDisplay = true
            gutterView?.needsDisplay = true
        }

        private func updateBracketHighlightAttributes() {
            guard let tv = textView, let storage = tv.textStorage else { return }
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.removeAttribute(.backgroundColor, range: fullRange)

            // Re-apply folded pill & search match backgrounds first
            applyOverlayHighlights(to: storage, searchQuery: parent.searchQuery, activeMatchIndex: parent.activeMatchIndex)

            if let pair = activeBracketPair {
                let highlightColor = NSColor.systemYellow.withAlphaComponent(0.38)
                if pair.openOffset < storage.length {
                    storage.addAttribute(.backgroundColor, value: highlightColor, range: NSRange(location: pair.openOffset, length: 1))
                }
                if pair.closeOffset < storage.length {
                    storage.addAttribute(.backgroundColor, value: highlightColor, range: NSRange(location: pair.closeOffset, length: 1))
                }
            }
            storage.endEditing()
        }

        private func applyOverlayHighlights(to storage: NSTextStorage, searchQuery: String, activeMatchIndex: Int) {
            let pillBg = NSColor.controlAccentColor.withAlphaComponent(0.16)
            for pill in renderedDoc.foldedPills where NSMaxRange(pill.displayRange) <= storage.length {
                storage.addAttribute(.backgroundColor, value: pillBg, range: pill.displayRange)
            }
            _ = applySearchHighlights(to: storage, query: searchQuery, activeMatchIndex: activeMatchIndex)
        }

        @discardableResult
        private func applySearchHighlights(to storage: NSTextStorage, query: String, activeMatchIndex: Int) -> NSRange? {
            guard !query.isEmpty, storage.length > 0 else { return nil }
            let ns = storage.string as NSString
            var searchStart = 0
            var matchIdx = 0
            var activeRange: NSRange?
            while searchStart < ns.length {
                let r = ns.range(of: query, options: .caseInsensitive, range: NSRange(location: searchStart, length: ns.length - searchStart))
                if r.location == NSNotFound { break }
                let isActive = (matchIdx == activeMatchIndex)
                let bg = isActive ? NSColor.systemOrange.withAlphaComponent(0.65) : NSColor.systemYellow.withAlphaComponent(0.28)
                storage.addAttribute(.backgroundColor, value: bg, range: r)
                if isActive { activeRange = r }
                matchIdx += 1
                searchStart = NSMaxRange(r)
            }
            return activeRange
        }

        private func buildAttributedText(
            displayText: String,
            isJSON: Bool,
            foldedPills: [FoldedPill],
            searchQuery: String,
            activeMatchIndex: Int
        ) -> (string: NSAttributedString, activeMatchRange: NSRange?) {
            let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            let boldFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 2.5

            let attr = NSMutableAttributedString(
                string: displayText,
                attributes: [
                    .font: font,
                    .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: paragraph
                ]
            )

            if isJSON {
                applyJSONSyntaxColoring(to: attr, font: font, boldFont: boldFont)
            }

            let pillBg = NSColor.controlAccentColor.withAlphaComponent(0.16)
            for pill in foldedPills where NSMaxRange(pill.displayRange) <= attr.length {
                attr.addAttributes([
                    .backgroundColor: pillBg,
                    .foregroundColor: NSColor.controlAccentColor,
                    .font: boldFont
                ], range: pill.displayRange)
            }

            var activeRange: NSRange?
            if !searchQuery.isEmpty, attr.length > 0 {
                let ns = displayText as NSString
                var searchStart = 0
                var matchIdx = 0
                while searchStart < ns.length {
                    let r = ns.range(of: searchQuery, options: .caseInsensitive, range: NSRange(location: searchStart, length: ns.length - searchStart))
                    if r.location == NSNotFound { break }
                    let isActive = (matchIdx == activeMatchIndex)
                    let bg = isActive ? NSColor.systemOrange.withAlphaComponent(0.65) : NSColor.systemYellow.withAlphaComponent(0.28)
                    attr.addAttribute(.backgroundColor, value: bg, range: r)
                    if isActive { activeRange = r }
                    matchIdx += 1
                    searchStart = NSMaxRange(r)
                }
            }

            return (attr, activeRange)
        }

        private func applyJSONSyntaxColoring(to attr: NSMutableAttributedString, font: NSFont, boldFont: NSFont) {
            let text = attr.string as NSString
            let len = text.length
            guard len > 0 else { return }

            let keyColor = NSColor.systemBlue
            let stringColor = NSColor.systemGreen
            let numberColor = NSColor.systemOrange
            let keywordColor = NSColor.systemPurple
            let braceColor = NSColor.secondaryLabelColor

            // Fast regex-free single pass over UTF-16
            let units = Array(attr.string.utf16)
            var i = 0
            while i < units.count {
                let ch = units[i]
                if ch == 0x22 { // "
                    let start = i
                    i += 1
                    var esc = false
                    while i < units.count {
                        let c = units[i]
                        if esc {
                            esc = false
                        } else if c == 0x5C {
                            esc = true
                        } else if c == 0x22 {
                            i += 1
                            break
                        }
                        i += 1
                    }
                    // Look ahead for ':' (ignoring whitespace) to distinguish keys from string values
                    var j = i
                    while j < units.count && (units[j] == 0x20 || units[j] == 0x09) {
                        j += 1
                    }
                    let isKey = j < units.count && units[j] == 0x3A // ':'
                    let range = NSRange(location: start, length: i - start)
                    attr.addAttribute(.foregroundColor, value: isKey ? keyColor : stringColor, range: range)
                    continue
                }

                if ch == 0x7B || ch == 0x7D || ch == 0x5B || ch == 0x5D || ch == 0x28 || ch == 0x29 {
                    attr.addAttributes([
                        .foregroundColor: braceColor,
                        .font: boldFont
                    ], range: NSRange(location: i, length: 1))
                    i += 1
                    continue
                }

                if (ch >= 0x30 && ch <= 0x39) || ch == 0x2D { // 0-9 or '-'
                    let start = i
                    i += 1
                    while i < units.count {
                        let c = units[i]
                        if (c >= 0x30 && c <= 0x39) || c == 0x2E || c == 0x65 || c == 0x45 || c == 0x2B || c == 0x2D {
                            i += 1
                        } else {
                            break
                        }
                    }
                    attr.addAttribute(.foregroundColor, value: numberColor, range: NSRange(location: start, length: i - start))
                    continue
                }

                if ch == 0x74 || ch == 0x66 || ch == 0x6E { // t, f, n (true, false, null)
                    if i + 4 <= units.count, text.substring(with: NSRange(location: i, length: 4)) == "true" || text.substring(with: NSRange(location: i, length: 4)) == "null" {
                        attr.addAttributes([.foregroundColor: keywordColor, .font: boldFont], range: NSRange(location: i, length: 4))
                        i += 4
                        continue
                    }
                    if i + 5 <= units.count, text.substring(with: NSRange(location: i, length: 5)) == "false" {
                        attr.addAttributes([.foregroundColor: keywordColor, .font: boldFont], range: NSRange(location: i, length: 5))
                        i += 5
                        continue
                    }
                }

                i += 1
            }
        }
    }
}

final class InteractiveCodeTextView: NSTextView {
    weak var coordinator: CodeFoldingTextView.Coordinator?

    override func mouseDown(with event: NSEvent) {
        coordinator?.parent.onActivatePane?()
        let point = convert(event.locationInWindow, from: nil)
        let charIdx = characterIndexForInsertion(at: point)
        if let pill = coordinator?.renderedDoc.foldedPills.first(where: { NSLocationInRange(charIdx, $0.displayRange) }) {
            coordinator?.unfoldPair(pairID: pill.pairID)
            return
        }
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains([.option, .command]) {
            if event.keyCode == 123 { // Left arrow: fold
                coordinator?.foldEnclosingAtCursor()
                return
            }
            if event.keyCode == 124 { // Right arrow: unfold
                coordinator?.unfoldEnclosingAtCursor()
                return
            }
        }
        super.keyDown(with: event)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let coord = coordinator,
              let lm = layoutManager,
              let tc = textContainer else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        defer { NSGraphicsContext.restoreGraphicsState() }

        let origin = textContainerOrigin
        let storageLen = (string as NSString).length

        // Draw subtle vertical scope connector lines for multi-line pairs, and highlight the active/hovered pair
        for pair in coord.renderedDoc.visiblePairs where pair.closeLine > pair.openLine {
            guard pair.openOffset < storageLen, pair.closeOffset < storageLen else { continue }
            let isActive = (coord.activeBracketPair?.id == pair.id) || (coord.hoveredPairID == pair.id)
            if !isActive && pair.depth > 6 { continue }

            let openGlyph = lm.glyphRange(forCharacterRange: NSRange(location: pair.openOffset, length: 1), actualCharacterRange: nil)
            let closeGlyph = lm.glyphRange(forCharacterRange: NSRange(location: pair.closeOffset, length: 1), actualCharacterRange: nil)
            let openRect = lm.boundingRect(forGlyphRange: openGlyph, in: tc)
            let closeRect = lm.boundingRect(forGlyphRange: closeGlyph, in: tc)

            // Align the vertical guide line to the closing bracket's indentation x (Xcode-style indent guide)
            let guideX = floor(origin.x + closeRect.minX + 3.5) + 0.5
            let startY = origin.y + openRect.maxY
            let endY = origin.y + closeRect.minY
            guard endY > startY else { continue }

            let path = NSBezierPath()
            path.move(to: NSPoint(x: guideX, y: startY))
            path.line(to: NSPoint(x: guideX, y: endY))
            path.lineWidth = isActive ? 1.5 : 1.0

            if isActive {
                NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
            } else {
                NSColor.separatorColor.withAlphaComponent(0.35).setStroke()
            }
            path.stroke()

            // Horizontal tick connecting the vertical guide to the opening/closing bracket when active
            if isActive {
                let tick = NSBezierPath()
                tick.move(to: NSPoint(x: guideX, y: endY))
                tick.line(to: NSPoint(x: guideX + 4, y: endY))
                tick.lineWidth = 1.5
                NSColor.controlAccentColor.withAlphaComponent(0.75).setStroke()
                tick.stroke()
            }
        }
    }
}

final class CodeFoldGutterView: NSRulerView {
    weak var coordinator: CodeFoldingTextView.Coordinator?
    private var trackingAreaRef: NSTrackingArea?
    private var chevronHits: [(rect: NSRect, pairID: Int)] = []

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = chevronHits.first { $0.rect.contains(pt) }
        coordinator?.setHoveredPair(hit?.pairID)
    }

    override func mouseExited(with event: NSEvent) {
        coordinator?.setHoveredPair(nil)
    }

    override func mouseDown(with event: NSEvent) {
        coordinator?.parent.onActivatePane?()
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = chevronHits.first(where: { $0.rect.contains(pt) }) {
            coordinator?.toggleFold(pairID: hit.pairID)
        }
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        chevronHits.removeAll(keepingCapacity: true)
        guard let coord = coordinator,
              let tv = clientView as? NSTextView,
              let lm = tv.layoutManager,
              let tc = tv.textContainer else { return }

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        defer { NSGraphicsContext.restoreGraphicsState() }

        // Subtle gutter background & right divider
        NSColor.controlBackgroundColor.withAlphaComponent(0.35).setFill()
        rect.fill()
        NSColor.separatorColor.withAlphaComponent(0.45).setFill()
        NSRect(x: bounds.width - 1, y: rect.minY, width: 1, height: rect.height).fill()

        let visibleRect = scrollView?.contentView.bounds ?? bounds
        let glyphRange = lm.glyphRange(forBoundingRect: visibleRect, in: tc)
        let charRange = lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        let numberAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ]
        let chevronAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        let activeChevronAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10, weight: .bold),
            .foregroundColor: NSColor.controlAccentColor
        ]

        let originY = tv.textContainerOrigin.y
        let foldRibbonX = bounds.width - 16

        // Draw active scope bar in the fold ribbon if hovering or cursor is on a bracket
        let highlightPairID = coord.hoveredPairID ?? coord.activeBracketPair?.id
        if let pid = highlightPairID,
           let vp = coord.renderedDoc.visiblePairs.first(where: { $0.id == pid }),
           vp.closeLine > vp.openLine,
           vp.openOffset < (tv.string as NSString).length,
           vp.closeOffset < (tv.string as NSString).length {
            let openRect = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: vp.openOffset), effectiveRange: nil)
            let closeRect = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: vp.closeOffset), effectiveRange: nil)
            let barTop = openRect.minY + originY - visibleRect.minY
            let barBottom = closeRect.maxY + originY - visibleRect.minY
            let barRect = NSRangeRect(x: foldRibbonX, y: barTop, width: 13, height: max(0, barBottom - barTop))
            NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: barRect, xRadius: 3, yRadius: 3).fill()
        }

        for lineInfo in coord.renderedDoc.visibleLines {
            let lineLoc = lineInfo.displayRange.location
            if lineLoc > NSMaxRange(charRange) && lineInfo.displayRange.length > 0 { break }
            if NSMaxRange(lineInfo.displayRange) < charRange.location && lineLoc < charRange.location { continue }

            let glyphIndex = lm.glyphIndexForCharacter(at: min(lineLoc, max(0, (tv.string as NSString).length - 1)))
            let lineRect: NSRect
            if (tv.string as NSString).length == 0 {
                lineRect = NSRect(x: 0, y: 0, width: 10, height: 16)
            } else {
                lineRect = lm.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil)
            }

            let y = lineRect.minY + originY - visibleRect.minY
            let lineStr = "\(lineInfo.sourceLine + 1)" as NSString
            let strSize = lineStr.size(withAttributes: numberAttrs)
            lineStr.draw(
                at: NSPoint(x: foldRibbonX - strSize.width - 5, y: y + (lineRect.height - strSize.height) / 2),
                withAttributes: numberAttrs
            )

            if let pairID = lineInfo.foldablePairID {
                let hitRect = NSRect(x: foldRibbonX - 1, y: y, width: 15, height: max(15, lineRect.height))
                chevronHits.append((rect: hitRect, pairID: pairID))
                let glyph = (lineInfo.isFolded ? "▸" : "▾") as NSString
                let isHighlighted = (pairID == highlightPairID) || lineInfo.isFolded
                let attrs = isHighlighted ? activeChevronAttrs : chevronAttrs
                let gSize = glyph.size(withAttributes: attrs)
                glyph.draw(
                    at: NSPoint(x: foldRibbonX + (13 - gSize.width) / 2, y: y + (lineRect.height - gSize.height) / 2),
                    withAttributes: attrs
                )
            }
        }
    }

    private func NSRangeRect(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
        NSRect(x: x, y: y, width: width, height: height)
    }
}
