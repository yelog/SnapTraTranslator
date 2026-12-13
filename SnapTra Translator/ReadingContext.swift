import Foundation

/// Only the sentence containing the exact OCR token is offered for translation or saving.
nonisolated struct WordReadingContext: Equatable, Sendable {
    let text: String
    let hit: NSRange
    let isFragment: Bool
    let sourceRect: CGRect?

    init?(word: String, line: String?, token: NSRange?, sourceRect: CGRect? = nil, clipped: Bool = false) {
        guard let line, !word.isEmpty, let token, let range = Range(token, in: line),
              line[range] == word else { return nil }
        var sentence: Range<String.Index>?
        line.enumerateSubstrings(in: line.startIndex..<line.endIndex, options: [.bySentences, .substringNotRequired]) {
            _, part, _, stop in
            if part.lowerBound <= range.lowerBound && part.upperBound >= range.upperBound {
                sentence = part
                stop = true
            }
        }
        guard let sentence else { return nil }
        let trimmed = line[sentence].trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != word, let part = line.range(of: trimmed, options: .literal, range: sentence) else { return nil }
        let location = token.location - NSRange(part, in: line).location
        guard location >= 0, location + token.length <= trimmed.utf16.count else { return nil }
        text = trimmed
        hit = NSRange(location: location, length: token.length)
        self.sourceRect = sourceRect
        let end = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "\"'’”」』）》)】"))
        isFragment = clipped || trimmed.first?.isLowercase == true || !(end.last.map { ".!?。！？…".contains($0) } ?? false)
    }
}

enum ManualEntryReason: Equatable {
    case menu, noText, noWord, captureFailed, recognitionFailed, permission

    var message: String? {
        switch self {
        case .menu: return nil
        case .noText: return L("No text detected")
        case .noWord: return L("No word detected")
        case .captureFailed: return L("Capture failed")
        case .recognitionFailed: return L("Text recognition failed. Please try again.")
        case .permission: return L("Enable Screen Recording")
        }
    }
}
