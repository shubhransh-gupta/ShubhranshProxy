//
//  JSONFoldEngine.swift
//  ShubhranshProxy
//
//  UTF-16 bracket matching, scope-connector analysis, and Xcode-style code folding.
//

import Foundation

enum BracketKind: Equatable, Hashable {
    case brace   // { }
    case bracket // [ ]
    case paren   // ( )

    var openChar: String {
        switch self {
        case .brace: return "{"
        case .bracket: return "["
        case .paren: return "("
        }
    }

    var closeChar: String {
        switch self {
        case .brace: return "}"
        case .bracket: return "]"
        case .paren: return ")"
        }
    }

    var placeholder: String {
        switch self {
        case .brace: return "{ … }"
        case .bracket: return "[ … ]"
        case .paren: return "( … )"
        }
    }
}

struct BracketPair: Equatable, Hashable, Identifiable {
    let id: Int
    let kind: BracketKind
    let openOffset: Int   // UTF-16 offset in source
    let closeOffset: Int  // UTF-16 offset in source
    let openLine: Int     // 0-based source line
    let closeLine: Int    // 0-based source line
    let depth: Int

    var isFoldable: Bool {
        closeLine > openLine
    }

    var lineSpan: Int {
        closeLine - openLine
    }
}

struct FoldedPill: Equatable {
    let pairID: Int
    let displayRange: NSRange
}

struct VisibleLineInfo: Equatable {
    let sourceLine: Int
    let displayRange: NSRange
    let foldablePairID: Int?
    let isFolded: Bool
    let scopeDepth: Int
}

struct DisplayBracketPair: Equatable {
    let id: Int
    let kind: BracketKind
    let openOffset: Int   // UTF-16 offset in displayText
    let closeOffset: Int  // UTF-16 offset in displayText
    let openLine: Int     // 0-based visible line
    let closeLine: Int    // 0-based visible line
    let depth: Int
}

struct ParsedFoldDocument {
    let source: String
    let utf16Count: Int
    let lineStarts: [Int]
    let pairs: [BracketPair]
    let foldablePairs: [BracketPair]

    private let openLookup: [Int: BracketPair]
    private let closeLookup: [Int: BracketPair]

    init(source: String) {
        self.source = source
        let units = Array(source.utf16)
        self.utf16Count = units.count

        var starts: [Int] = [0]
        var stack: [(kind: BracketKind, offset: Int, line: Int)] = []
        var foundPairs: [BracketPair] = []
        var nextID = 0

        var inString = false
        var escaped = false
        var currentLine = 0

        for i in 0..<units.count {
            let ch = units[i]
            if ch == 0x0A { // \n
                currentLine += 1
                starts.append(i + 1)
                escaped = false
                continue
            }

            if inString {
                if escaped {
                    escaped = false
                } else if ch == 0x5C { // \
                    escaped = true
                } else if ch == 0x22 { // "
                    inString = false
                }
                continue
            }

            switch ch {
            case 0x22: // "
                inString = true
            case 0x7B: // {
                stack.append((.brace, i, currentLine))
            case 0x5B: // [
                stack.append((.bracket, i, currentLine))
            case 0x28: // (
                stack.append((.paren, i, currentLine))
            case 0x7D, 0x5D, 0x29: // }, ], )
                let expected: BracketKind = ch == 0x7D ? .brace : (ch == 0x5D ? .bracket : .paren)
                if let matchIdx = stack.lastIndex(where: { $0.kind == expected }) {
                    let open = stack[matchIdx]
                    stack.removeSubrange(matchIdx..<stack.count)
                    let pair = BracketPair(
                        id: nextID,
                        kind: expected,
                        openOffset: open.offset,
                        closeOffset: i,
                        openLine: open.line,
                        closeLine: currentLine,
                        depth: stack.count
                    )
                    nextID += 1
                    foundPairs.append(pair)
                }
            default:
                break
            }
        }

        foundPairs.sort { $0.openOffset < $1.openOffset }
        self.lineStarts = starts
        self.pairs = foundPairs
        self.foldablePairs = foundPairs.filter(\.isFoldable)

        var oMap: [Int: BracketPair] = [:]
        var cMap: [Int: BracketPair] = [:]
        for p in foundPairs {
            oMap[p.openOffset] = p
            cMap[p.closeOffset] = p
        }
        self.openLookup = oMap
        self.closeLookup = cMap
    }

    func pair(atSourceOffset offset: Int) -> BracketPair? {
        if let p = openLookup[offset] ?? closeLookup[offset] {
            return p
        }
        if offset > 0, let p = openLookup[offset - 1] ?? closeLookup[offset - 1] {
            return p
        }
        return nil
    }

    func innermostFoldablePair(containingSourceOffset offset: Int) -> BracketPair? {
        foldablePairs
            .filter { $0.openOffset <= offset && offset <= $0.closeOffset }
            .max { lhs, rhs in
                if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
                return lhs.openOffset < rhs.openOffset
            }
    }

    func foldablePairIDs(containingSourceOffset offset: Int) -> [Int] {
        foldablePairs
            .filter { $0.openOffset < offset && offset < $0.closeOffset }
            .map(\.id)
    }

    func lineIndex(forSourceOffset offset: Int) -> Int {
        var lo = 0
        var hi = lineStarts.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if lineStarts[mid] <= offset {
                lo = mid + 1
            } else {
                hi = mid - 1
            }
        }
        return max(0, hi)
    }
}

struct RenderedFoldDocument {
    let displayText: String
    let foldedPills: [FoldedPill]
    let visiblePairs: [DisplayBracketPair]
    let visibleLines: [VisibleLineInfo]
    private let sourceToDisplayTable: [(sourceStart: Int, sourceEnd: Int, displayStart: Int, delta: Int)]

    init(document: ParsedFoldDocument, foldedPairIDs: Set<Int>) {
        // Pick top-level folded pairs (skip any pair nested inside an already-folded ancestor).
        let activeFolded = document.foldablePairs
            .filter { foldedPairIDs.contains($0.id) }
            .sorted { $0.openOffset < $1.openOffset }

        var topFolded: [BracketPair] = []
        var maxCoveredEnd = -1
        for pair in activeFolded {
            if pair.openOffset > maxCoveredEnd {
                topFolded.append(pair)
                maxCoveredEnd = pair.closeOffset
            }
        }

        let sourceNS = document.source as NSString
        var out = ""
        out.reserveCapacity(document.utf16Count)
        var pills: [FoldedPill] = []
        var segments: [(sourceStart: Int, sourceEnd: Int, displayStart: Int, delta: Int)] = []

        var cursor = 0
        var displayLen = 0

        for pair in topFolded {
            if pair.openOffset > cursor {
                let len = pair.openOffset - cursor
                out += sourceNS.substring(with: NSRange(location: cursor, length: len))
                segments.append((cursor, pair.openOffset, displayLen, displayLen - cursor))
                displayLen += len
            }

            let placeholder = pair.kind.placeholder
            let pLen = (placeholder as NSString).length
            let pillRange = NSRange(location: displayLen, length: pLen)
            pills.append(FoldedPill(pairID: pair.id, displayRange: pillRange))
            out += placeholder
            displayLen += pLen
            cursor = pair.closeOffset + 1
        }

        if cursor < document.utf16Count {
            let len = document.utf16Count - cursor
            out += sourceNS.substring(with: NSRange(location: cursor, length: len))
            segments.append((cursor, document.utf16Count, displayLen, displayLen - cursor))
            displayLen += len
        }

        self.displayText = out
        self.foldedPills = pills
        self.sourceToDisplayTable = segments

        // Map visible lines
        let outNS = out as NSString
        var lines: [VisibleLineInfo] = []
        var displayLineStarts: [Int] = [0]
        let outUnits = Array(out.utf16)
        for i in 0..<outUnits.count where outUnits[i] == 0x0A {
            displayLineStarts.append(i + 1)
        }

        // Map source openOffset -> foldablePair
        var openLineToPair: [Int: BracketPair] = [:]
        for p in document.foldablePairs {
            // If multiple start on the same line, keep the outermost one.
            if openLineToPair[p.openLine] == nil {
                openLineToPair[p.openLine] = p
            }
        }

        // Helper to map a source offset to display offset if visible
        func mapSourceToDisplay(_ srcOffset: Int) -> Int? {
            for seg in segments {
                if srcOffset >= seg.sourceStart && srcOffset < seg.sourceEnd {
                    return srcOffset + seg.delta
                }
            }
            return nil
        }

        // Build visible pairs
        var visPairs: [DisplayBracketPair] = []
        func displayLine(forDisplayOffset off: Int) -> Int {
            var lo = 0
            var hi = displayLineStarts.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                if displayLineStarts[mid] <= off {
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            return max(0, hi)
        }

        for p in document.pairs {
            if let dOpen = mapSourceToDisplay(p.openOffset),
               let dClose = mapSourceToDisplay(p.closeOffset) {
                visPairs.append(
                    DisplayBracketPair(
                        id: p.id,
                        kind: p.kind,
                        openOffset: dOpen,
                        closeOffset: dClose,
                        openLine: displayLine(forDisplayOffset: dOpen),
                        closeLine: displayLine(forDisplayOffset: dClose),
                        depth: p.depth
                    )
                )
            }
        }
        self.visiblePairs = visPairs

        // Build visible line infos
        let foldedSet = Set(topFolded.map(\.id))
        var foldedOpenLineToPair: [Int: BracketPair] = [:]
        for p in topFolded {
            foldedOpenLineToPair[p.openLine] = p
        }

        // Map each display line to its source line by tracking line numbers across segments
        var segIdx = 0
        for dLineIdx in 0..<displayLineStarts.count {
            let lineStart = displayLineStarts[dLineIdx]
            let lineEnd = (dLineIdx + 1 < displayLineStarts.count)
                ? max(lineStart, displayLineStarts[dLineIdx + 1] - 1)
                : outNS.length
            let lineRange = NSRange(location: lineStart, length: max(0, lineEnd - lineStart))

            while segIdx < segments.count && lineStart >= segments[segIdx].displayStart + (segments[segIdx].sourceEnd - segments[segIdx].sourceStart) {
                segIdx += 1
            }

            let srcLine: Int
            if segIdx < segments.count && lineStart >= segments[segIdx].displayStart {
                let srcOff = lineStart - segments[segIdx].delta
                srcLine = document.lineIndex(forSourceOffset: srcOff)
            } else if let pill = pills.first(where: { NSLocationInRange(lineStart, $0.displayRange) || ($0.displayRange.location >= lineStart && $0.displayRange.location <= lineEnd) }),
                      let pair = topFolded.first(where: { $0.id == pill.pairID }) {
                srcLine = pair.openLine
            } else {
                srcLine = dLineIdx
            }

            let pairOnLine = foldedOpenLineToPair[srcLine] ?? openLineToPair[srcLine]
            let isFolded = pairOnLine.map { foldedSet.contains($0.id) } ?? false

            let scopeDepth = visPairs.reduce(0) { count, vp in
                (vp.openLine < dLineIdx && dLineIdx < vp.closeLine) ? count + 1 : count
            }

            lines.append(
                VisibleLineInfo(
                    sourceLine: srcLine,
                    displayRange: lineRange,
                    foldablePairID: pairOnLine?.id,
                    isFolded: isFolded,
                    scopeDepth: scopeDepth
                )
            )
        }
        self.visibleLines = lines
    }

    func displayPair(atDisplayOffset offset: Int) -> DisplayBracketPair? {
        if let exact = visiblePairs.first(where: { $0.openOffset == offset || $0.closeOffset == offset }) {
            return exact
        }
        if offset > 0,
           let adj = visiblePairs.first(where: { $0.openOffset == offset - 1 || $0.closeOffset == offset - 1 }) {
            return adj
        }
        return nil
    }

    func innermostFoldableDisplayPair(containingDisplayOffset offset: Int) -> DisplayBracketPair? {
        visiblePairs
            .filter { $0.closeLine > $0.openLine && $0.openOffset <= offset && offset <= $0.closeOffset }
            .max { lhs, rhs in
                if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
                return lhs.openOffset < rhs.openOffset
            }
    }
}
