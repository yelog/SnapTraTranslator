import CoreGraphics
import Foundation

/// Automatic lookups keep the sentence or list item containing the original OCR hit.
nonisolated struct WordReadingContext: Equatable, Sendable {
    let text: String
    let hit: NSRange
    let isFragment: Bool
    let sourceRect: CGRect?
    let wordRect: CGRect?
    let isLeadingTruncated: Bool
    let isTrailingTruncated: Bool
    let needsExpansion: Bool

    @MainActor
    init?(
        word: String, line: String?, token: NSRange?, sourceRect: CGRect? = nil,
        wordRect: CGRect? = nil, leadingClipped: Bool = false, trailingClipped: Bool = false
    ) {
        guard let line, !word.isEmpty, let token, let range = Range(token, in: line),
              line[range] == word else { return nil }
        let listItem = ParagraphTextStructure.fromText(line).blocks.first?.marker != nil
        var sentence = line.startIndex..<line.endIndex
        if !listItem {
            line.enumerateSubstrings(in: sentence, options: [.bySentences, .substringNotRequired]) { _, part, _, stop in
                if part.lowerBound <= range.lowerBound && part.upperBound >= range.upperBound {
                    sentence = part
                    stop = true
                }
            }
        }
        let trimmed = line[sentence].trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != word, let part = line.range(of: trimmed, options: .literal, range: sentence) else { return nil }
        let location = token.location - NSRange(part, in: line).location
        guard location >= 0, location + token.length <= trimmed.utf16.count else { return nil }
        text = trimmed
        hit = NSRange(location: location, length: token.length)
        self.sourceRect = sourceRect
        self.wordRect = wordRect
        let first = line[..<part.lowerBound].allSatisfy(\.isWhitespace)
        let last = line[part.upperBound...].allSatisfy(\.isWhitespace)
        isLeadingTruncated = first && leadingClipped
        isTrailingTruncated = last && trailingClipped
        let end = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'’”」』）》)】"))
        let terminated = end.last.map { ".!?。！？…".contains($0) } ?? false
        let uncertain = !listItem && (!terminated || (first && trimmed.first?.isLowercase == true))
        isFragment = isLeadingTruncated || isTrailingTruncated || uncertain
        // A bullet can end without punctuation, but may still wrap to the next line.
        needsExpansion = wordRect != nil && (isFragment || (listItem && !terminated))
    }

    private init(text: String, hit: NSRange, sourceRect: CGRect?, wordRect: CGRect? = nil) {
        self.text = text
        self.hit = hit
        self.sourceRect = sourceRect
        self.wordRect = wordRect
        isFragment = false
        isLeadingTruncated = false
        isTrailingTruncated = false
        needsExpansion = false
    }

    /// A user-selected or edited excerpt has explicit boundaries. Keep it verbatim,
    /// even when it contains several sentences. Never guess between repeated words.
    static func reviewed(
        word: String, text: String, previous: WordReadingContext?, sourceRect: CGRect?
    ) -> WordReadingContext? {
        let target = word.lowercased()
        let matches = OCRService.tokenRanges(in: text).filter { text[$0].lowercased() == target }
        let candidates = matches.count <= 1 ? matches : matches.filter {
            previous?.matchesSurroundings(in: text, token: $0) == true
        }
        guard candidates.count == 1, let range = candidates.first else { return nil }
        return WordReadingContext(text: text, hit: NSRange(range, in: text), sourceRect: sourceRect)
    }

    private func matchesSurroundings(in line: String, token: Range<String.Index>) -> Bool {
        guard let range = Range(hit, in: text) else { return false }
        // A short flank on each side verifies the local context without requiring
        // a second OCR pass to spell unrelated words identically.
        let before = text[..<range.lowerBound].suffix(6).trimmingCharacters(in: .whitespacesAndNewlines)
        let after = text[range.upperBound...].prefix(6).trimmingCharacters(in: .whitespacesAndNewlines)
        return line[..<token.lowerBound].suffix(6).trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix(before)
            && line[token.upperBound...].prefix(6).trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(after)
    }

    /// Vision returns normalized coordinates. Compare in screen points so a narrow
    /// strip does not inflate horizontal tolerances and join neighboring columns.
    @MainActor
    static func expanded(
        word: String, previous: WordReadingContext, lines: [RecognizedTextLine],
        words: [RecognizedWord], captureRect: CGRect
    ) -> WordReadingContext? {
        guard let original = previous.wordRect, !original.isEmpty, !captureRect.isEmpty else { return nil }
        let toScreen = CGAffineTransform(translationX: captureRect.minX, y: captureRect.minY)
            .scaledBy(x: captureRect.width, y: captureRect.height)
        let candidates = words.filter {
            guard $0.text == word, !$0.boundingBox.isEmpty else { return false }
            let box = $0.boundingBox.applying(toScreen)
            let intersection = box.intersection(original)
            return intersection.width >= min(box.width, original.width) * 0.5
                && intersection.height >= min(box.height, original.height) * 0.5
        }
        guard candidates.count == 1, let selected = candidates.first,
              let observation = selected.contextText, let token = selected.contextRange,
              let range = Range(token, in: observation), observation[range] == word else { return nil }
        let wordRect = selected.boundingBox.applying(toScreen)
        let rows = OCRService.mergeHorizontallyAdjacentLineFragments(
            in: lines.map { RecognizedTextLine(text: $0.text, boundingBox: $0.boundingBox.applying(toScreen)) },
            contextLineHeight: wordRect.height
        )
        guard let anchor = rows.first(where: {
            $0.boundingBox.contains(CGPoint(x: wordRect.midX, y: wordRect.midY))
        }) else { return nil }
        let column = contextColumn(containing: anchor, in: rows)
        guard let index = column.firstIndex(of: anchor) else { return nil }
        var start = 0
        for block in ParagraphTextStructure.fromRecognizedLines(column).blocks {
            let end = start + block.bodyLines.count
            defer { start = end }
            guard (start..<end).contains(index) else { continue }
            let text = block.displayText
            // The list parser normalizes the whitespace following a marker.
            guard let body = ParagraphTextStructure.fromText(observation).blocks.first?.bodyText,
                  let part = observation.range(of: body), let slice = text.range(of: body),
                  slice == text.range(of: body, options: .backwards) else { return nil }
            let offset = NSRange(slice, in: text).location - NSRange(part, in: observation).location
            let updated = NSRange(location: token.location + offset, length: token.length)
            guard let hit = Range(updated, in: text), previous.matchesSurroundings(in: text, token: hit) else {
                return nil
            }
            let bounds = column[start..<end].reduce(CGRect.null) { $0.union($1.boundingBox) }
            let margin = anchor.boundingBox.height * 0.4
            guard let context = WordReadingContext(
                word: word, line: text, token: updated, sourceRect: bounds, wordRect: wordRect,
                leadingClipped: bounds.minX < captureRect.minX + margin,
                trailingClipped: bounds.maxX > captureRect.maxX - margin
            ), !context.isLeadingTruncated, !context.isTrailingTruncated else { return nil }
            // An unpunctuated item needs enough space below its final row to
            // distinguish an actual end from another line outside the capture.
            if block.marker != nil, context.needsExpansion,
               bounds.minY - captureRect.minY < anchor.boundingBox.height * 1.5 { return nil }
            if context.isFragment {
                // An isolated heading or cell can be complete without a full stop.
                let stillClipped = previous.text == context.text &&
                    (previous.isLeadingTruncated || previous.isTrailingTruncated)
                let vicinity = bounds.insetBy(dx: 0, dy: -anchor.boundingBox.height)
                guard !stillClipped, captureRect.contains(vicinity), !column.enumerated().contains(where: {
                    !(start..<end).contains($0.offset) && vicinity.intersects($0.element.boundingBox)
                }) else { return nil }
            }
            return WordReadingContext(text: context.text, hit: context.hit, sourceRect: bounds, wordRect: wordRect)
        }
        return nil
    }

    private static func contextColumn(
        containing anchor: RecognizedTextLine, in rows: [RecognizedTextLine]
    ) -> [RecognizedTextLine] {
        let box = anchor.boundingBox
        let height = box.height
        let column = rows.filter { abs($0.boundingBox.minX - box.minX) <= height * 3 }
        // Two rows of short, aligned cells are more likely to be a table than
        // wrapped prose. A lone sidebar on the same baseline isn't enough.
        guard box.width < height * 16 else { return column }
        let peers = rows.filter {
            abs($0.boundingBox.midY - box.midY) < height * 0.4 &&
                abs($0.boundingBox.minX - box.minX) > height * 3
        }
        guard !peers.isEmpty else { return column }
        for row in column {
            let next = row.boundingBox
            let distance = abs(next.midY - box.midY)
            guard next.width < height * 16, abs(next.minX - box.minX) < height,
                  distance > height * 0.7, distance < height * 2 else { continue }
            if rows.contains(where: { other in
                abs(other.boundingBox.midY - next.midY) < height * 0.4 &&
                    peers.contains { abs($0.boundingBox.minX - other.boundingBox.minX) < height }
            }) {
                return [anchor]
            }
        }
        return column
    }
}

extension OCRRecognitionFailure {
    @MainActor
    var message: String {
        switch self {
        case .busy:
            return L("Text recognition is busy. Please try again.")
        case .timedOut:
            return L("Text recognition timed out. Please try again.")
        case .failed:
            return L("Text recognition failed. Please try again.")
        }
    }
}

enum ManualEntryReason: Equatable {
    case menu, noText, noWord, captureFailed
    case recognitionFailed
    case recognitionBusy
    case recognitionTimedOut
    case permission

    init(recognition failure: OCRRecognitionFailure) {
        switch failure {
        case .busy:
            self = .recognitionBusy
        case .timedOut:
            self = .recognitionTimedOut
        case .failed:
            self = .recognitionFailed
        }
    }

    var isRetryableFailure: Bool {
        switch self {
        case .captureFailed, .recognitionFailed, .recognitionBusy, .recognitionTimedOut:
            return true
        case .menu, .noText, .noWord, .permission:
            return false
        }
    }

    var message: String? {
        switch self {
        case .menu: return nil
        case .noText: return L("No text detected")
        case .noWord: return L("No word detected")
        case .captureFailed: return L("Capture failed")
        case .recognitionFailed: return L("Text recognition failed. Please try again.")
        case .recognitionBusy: return L("Text recognition is busy. Please try again.")
        case .recognitionTimedOut: return L("Text recognition timed out. Please try again.")
        case .permission: return L("Enable Screen Recording")
        }
    }
}
