import CoreGraphics
import Foundation

nonisolated struct HoveredTextLine: Equatable, Sendable {
    let text: String
    let bounds: CGRect
}

nonisolated struct HoveredTextParagraph: Equatable, Sendable {
    let text: String
    let lines: [HoveredTextLine]

    var bounds: CGRect {
        guard let first = lines.first else { return .null }
        return lines.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
    }
}

nonisolated struct HoveredTextSelection: Equatable, Sendable {
    let text: String
    let bounds: CGRect
    let paragraph: HoveredTextParagraph?
}

nonisolated enum ParagraphAccessibilityTextPolicy {
    static func shouldRequest(
        supportsSelectedText: Bool,
        selectedTextEnabled: Bool,
        hasAccessibilityPermission: Bool,
        presentationMode: SentenceTranslationPresentationMode
    ) -> Bool {
        let canUseAccessibility = supportsSelectedText
            && selectedTextEnabled
            && hasAccessibilityPermission
        switch presentationMode {
        case .overlayPanel, .imageTranslation:
            return canUseAccessibility
        }
    }
}

nonisolated enum HoveredTextParagraphResolver {
    struct VisualLine: Equatable, Sendable {
        let range: NSRange
        let bounds: CGRect
    }

    static func isKnown(_ range: NSRange, utf16Count: Int) -> Bool {
        range.location >= 0 && range.length > 0
            && range.location <= utf16Count
            && range.length <= utf16Count - range.location
    }

    static func isFinitePositive(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite
            && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0
    }

    static func areAdjacentLineRanges(_ first: NSRange, _ second: NSRange, in rawText: String) -> Bool {
        let length = rawText.utf16.count
        guard isKnown(first, utf16Count: length), isKnown(second, utf16Count: length),
              first.location <= second.location,
              NSMaxRange(first) <= second.location else { return false }

        let text = rawText as NSString
        let firstText = text.substring(with: first)
        let gap = text.substring(with: NSRange(
            location: NSMaxRange(first),
            length: second.location - NSMaxRange(first)
        ))
        guard gap.unicodeScalars.allSatisfy(CharacterSet.whitespacesAndNewlines.contains) else {
            return false
        }

        let trailingWhitespace = firstText.reversed().prefix { $0.isWhitespace }
        let trailingBreakCount = trailingWhitespace.contains(where: isLineBreak) ? 1 : 0
        return lineBreakCount(in: gap) + trailingBreakCount <= 1
    }

    static func resolvedParagraph(
        rawText: String,
        elementBounds: CGRect,
        mouseLocation: CGPoint,
        pointerRange: NSRange,
        pointerBounds: CGRect,
        visualLines: [VisualLine]
    ) -> HoveredTextParagraph? {
        let utf16Count = rawText.utf16.count
        guard isFinitePositive(elementBounds),
              isFinitePositive(pointerBounds),
              elementBounds.contains(mouseLocation),
              isKnown(pointerRange, utf16Count: utf16Count) else { return nil }

        let lines = visualLines
            .filter { isKnown($0.range, utf16Count: utf16Count) && isFinitePositive($0.bounds) }
            .sorted { $0.range.location < $1.range.location }
        guard !lines.isEmpty else { return nil }
        for index in lines.indices.dropFirst() {
            guard NSMaxRange(lines[index - 1].range) <= lines[index].range.location else { return nil }
        }

        guard let hoveredIndex = lines.firstIndex(where: {
            $0.range.location <= pointerRange.location
                && NSMaxRange(pointerRange) <= NSMaxRange($0.range)
        }) else { return nil }

        let hoveredLine = lines[hoveredIndex]
        guard hasNonemptyText(hoveredLine.range, in: rawText),
              isLineBoundsValid(hoveredLine.bounds, elementBounds: elementBounds),
              hoveredLine.bounds.insetBy(dx: -2, dy: -2).contains(mouseLocation),
              hoveredLine.bounds.insetBy(dx: -4, dy: -4).intersects(pointerBounds),
              isComparableHeight(hoveredLine.bounds.height, pointerBounds.height) else { return nil }

        var start = hoveredIndex
        while start > 0,
              canJoin(
                  lines[start - 1], lines[start],
                  referenceHeight: hoveredLine.bounds.height,
                  rawText: rawText,
                  elementBounds: elementBounds
              ) {
            start -= 1
        }

        var end = hoveredIndex
        while end + 1 < lines.count,
              canJoin(
                  lines[end], lines[end + 1],
                  referenceHeight: hoveredLine.bounds.height,
                  rawText: rawText,
                  elementBounds: elementBounds
              ) {
            end += 1
        }

        let selectedLines = Array(lines[start...end])
        let nsText = rawText as NSString
        let paragraphLines = selectedLines.map { line in
            HoveredTextLine(
                text: nsText.substring(with: line.range).trimmingCharacters(in: .whitespacesAndNewlines),
                bounds: line.bounds
            )
        }
        guard paragraphLines.allSatisfy({ !$0.text.isEmpty }),
              let firstRange = selectedLines.first?.range,
              let lastRange = selectedLines.last?.range else { return nil }

        let paragraphRange = NSRange(
            location: firstRange.location,
            length: NSMaxRange(lastRange) - firstRange.location
        )
        let paragraphText = nsText.substring(with: paragraphRange)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !paragraphText.isEmpty else { return nil }
        return HoveredTextParagraph(text: paragraphText, lines: paragraphLines)
    }

    private static func canJoin(
        _ upper: VisualLine,
        _ lower: VisualLine,
        referenceHeight: CGFloat,
        rawText: String,
        elementBounds: CGRect
    ) -> Bool {
        guard upper.range.location < lower.range.location,
              areAdjacentLineRanges(upper.range, lower.range, in: rawText),
              isLineBoundsValid(upper.bounds, elementBounds: elementBounds),
              isLineBoundsValid(lower.bounds, elementBounds: elementBounds),
              hasNonemptyText(upper.range, in: rawText),
              hasNonemptyText(lower.range, in: rawText),
              isComparableHeight(upper.bounds.height, referenceHeight),
              isComparableHeight(lower.bounds.height, referenceHeight) else { return false }

        let minHeight = min(upper.bounds.height, lower.bounds.height)
        let maxHeight = max(upper.bounds.height, lower.bounds.height)
        let verticalGap = upper.bounds.minY - lower.bounds.maxY
        guard verticalGap <= maxHeight * 1.1,
              verticalGap >= -minHeight * 0.25,
              upper.bounds.midY > lower.bounds.midY else { return false }

        let horizontalOverlap = min(upper.bounds.maxX, lower.bounds.maxX)
            - max(upper.bounds.minX, lower.bounds.minX)
        return horizontalOverlap > 0
    }

    private static func isLineBoundsValid(_ lineBounds: CGRect, elementBounds: CGRect) -> Bool {
        let tolerance: CGFloat = 4
        return isFinitePositive(lineBounds)
            && elementBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(lineBounds)
    }

    private static func isComparableHeight(_ first: CGFloat, _ second: CGFloat) -> Bool {
        first <= second * 1.8 + 2 && second <= first * 1.5 + 2
    }

    private static func hasNonemptyText(_ range: NSRange, in rawText: String) -> Bool {
        let substring = (rawText as NSString).substring(with: range)
        return !substring.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func lineBreakCount(in text: String) -> Int {
        var count = 0
        var previousWasCarriageReturn = false
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x000D:
                count += 1
                previousWasCarriageReturn = true
                continue
            case 0x000A:
                if !previousWasCarriageReturn { count += 1 }
            case 0x2028, 0x2029:
                count += 1
            default:
                break
            }
            previousWasCarriageReturn = false
        }
        return count
    }

    private static func isLineBreak(_ character: Character) -> Bool {
        character == "\n" || character == "\r" || character == "\u{2028}" || character == "\u{2029}"
    }
}
