import CoreGraphics
import Foundation
import RegexBuilder

/// A Vision selection and its matching screenshot, rounded to the same physical pixels.
struct ImageTranslationRegion {
    let image: CGImage
    let screenRect: CGRect
    private let selection: CGRect

    init?(
        image: CGImage,
        captureRect: CGRect,
        selection: CGRect? = nil,
        padding: CGFloat = 0
    ) {
        guard let selection else {
            self.image = image
            self.screenRect = captureRect
            self.selection = CGRect(x: 0, y: 0, width: 1, height: 1)
            return
        }

        let size = CGSize(width: image.width, height: image.height)
        let pixels = selection.applying(CGAffineTransform(scaleX: size.width, y: size.height))
            .insetBy(dx: -padding, dy: -padding)
            .integral.intersection(CGRect(origin: .zero, size: size))
        guard !selection.isEmpty, !pixels.isEmpty else { return nil }

        // Vision and AppKit count from the bottom. CGImage.cropping counts from the top.
        let crop = CGRect(x: pixels.minX, y: size.height - pixels.maxY, width: pixels.width, height: pixels.height)
        guard let cropped = image.cropping(to: crop) else { return nil }
        self.image = cropped
        self.selection = pixels.applying(CGAffineTransform(scaleX: 1 / size.width, y: 1 / size.height))
        screenRect = self.selection.applying(CGAffineTransform(
            a: captureRect.width, b: 0, c: 0, d: captureRect.height,
            tx: captureRect.minX, ty: captureRect.minY
        ))
    }

    func relativeBox(_ box: CGRect) -> CGRect {
        box.offsetBy(dx: -selection.minX, dy: -selection.minY)
            .applying(CGAffineTransform(scaleX: 1 / selection.width, y: 1 / selection.height))
    }

    func pixelBox(_ box: CGRect) -> CGRect {
        relativeBox(box).applying(CGAffineTransform(scaleX: CGFloat(image.width), y: CGFloat(image.height)))
    }
}

/// The same ordered blocks drive the text preview, translation request and placement.
struct LocalImageTranslation: Equatable {
    private struct Block: Equatable {
        let source: ParagraphTextBlock
        let rects: [CGRect]
    }

    private let image: CGImage
    private let blocks: [Block]
    private let preservedRects: [CGRect]

    var texts: [String] { blocks.map { $0.source.bodyText } }
    var originalText: String { blocks.map { $0.source.displayText }.joined(separator: "\n") }

    init(region: ImageTranslationRegion, lines: [RecognizedTextLine]) {
        image = region.image
        let ordered = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in
                if lhs.boundingBox.midY == rhs.boundingBox.midY {
                    return lhs.boundingBox.minX < rhs.boundingBox.minX
                }
                return lhs.boundingBox.midY > rhs.boundingBox.midY
            }

        var preserved: [CGRect] = []
        let boxes = ordered.map { region.pixelBox($0.boundingBox) }
        let metadata = Self.postMetadata(in: ordered, boxes: boxes)
        let translates = ordered.indices.map {
            !metadata.contains($0) && Self.needsTranslation(ordered[$0].text.trimmingCharacters(in: .whitespacesAndNewlines))
        }

        // Keep a separate open paragraph per column. The array retains the
        // order of the first line, even when rows from two columns alternate.
        var runs: [[RecognizedTextLine]] = []
        var open: [Int] = []
        var index = 0
        while index < ordered.count {
            var line = ordered[index]
            let isText = translates[index]
            index += 1
            // A single word before an inline icon can have a much smaller
            // box than the rest of the row. Measure the complete row first.
            while isText, index < ordered.count, translates[index],
                  let joined = Self.joinInlineFragments(line, ordered[index], in: region),
                  !Self.hasParallelRows(region.pixelBox(line.boundingBox), boxes[index], among: boxes) {
                line = joined
                index += 1
            }

            // A number, byline or heading only interrupts the column it
            // physically crosses. A full-width row closes all lanes it spans.
            let box = region.pixelBox(line.boundingBox)
            var candidates: [Int] = []
            open.removeAll { id in
                guard let previous = runs[id].last else { return true }
                let previousBox = region.pixelBox(previous.boundingBox)
                let gap = previousBox.minY - box.maxY
                if gap > previousBox.height * 1.6 { return true }
                let overlap = min(previousBox.maxX, box.maxX) - max(previousBox.minX, box.minX)
                guard overlap > min(previousBox.width, box.width) * 0.25 else { return false }
                candidates.append(id)
                return true
            }
            guard isText else {
                preserved.append(region.relativeBox(line.boundingBox))
                continue
            }
            if candidates.count == 1, let id = candidates.first, let previous = runs[id].last,
               Self.canWrap(previous, line, in: region) {
                runs[id].append(line)
                open.append(id)
            } else {
                open.append(runs.count)
                runs.append([line])
            }
        }

        blocks = runs.flatMap { run in
            var start = 0
            return ParagraphTextStructure.fromRecognizedLines(run, maximumLineHeightRatio: 1.6).blocks.map { block in
                let end = start + block.bodyLines.count
                let rects = run[start..<end].map { region.relativeBox($0.boundingBox) }
                start = end
                return Block(source: block, rects: rects)
            }
        }
        preservedRects = preserved
    }

    private static func canWrap(
        _ previous: RecognizedTextLine, _ next: RecognizedTextLine, in region: ImageTranslationRegion
    ) -> Bool {
        let text = previous.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 12, let last = text.last, !".!?。！？:：".contains(last) else { return false }
        if next.text.first?.isUppercase == true, text.count < 32 || text.first?.isSymbol == true { return false }
        let a = region.pixelBox(previous.boundingBox), b = region.pixelBox(next.boundingBox)
        let height = min(a.height, b.height)
        guard height > 0, a.midY - b.midY >= height * 0.5 else { return false }
        let indent = abs(a.minX - b.minX)
        // A taller Vision box is common for a line containing math or a
        // model name. Only tolerate this for closely stacked, aligned prose.
        if max(a.height, b.height) > height * 1.4 {
            return indent <= height * 0.75 && a.minY - b.maxY <= height * 0.5
                && min(a.width, b.width) >= height * 5 && next.text.first?.isUppercase != true
        }
        return indent <= height * 2 || abs(a.midX - b.midX) <= height
    }

    /// A repeated gutter distinguishes two close columns from text split by an inline symbol.
    private static func hasParallelRows(_ a: CGRect, _ b: CGRect, among boxes: [CGRect]) -> Bool {
        let height = min(a.height, b.height)
        let nearby = boxes.filter {
            let distance = abs($0.midY - a.midY)
            return distance > height * 0.6 && distance < height * 2
        }
        return nearby.contains { left in
            abs(left.minX - a.minX) < height * 0.5 && nearby.contains { right in
                abs(right.minX - b.minX) < height * 0.5 && abs(left.midY - right.midY) < height * 0.4
            }
        }
    }

    /// Vision can split a prose line around an inline symbol, and even return
    /// the right half first. Don't treat the two halves as independent labels.
    private static func joinInlineFragments(
        _ first: RecognizedTextLine, _ second: RecognizedTextLine, in region: ImageTranslationRegion
    ) -> RecognizedTextLine? {
        let (left, right) = first.boundingBox.minX < second.boundingBox.minX ? (first, second) : (second, first)
        let a = region.relativeBox(left.boundingBox), b = region.relativeBox(right.boundingBox)
        let height = min(a.height, b.height)
        let gap = (b.minX - a.maxX) * CGFloat(region.image.width)
        let pixelHeight = height * CGFloat(region.image.height)
        guard height > 0, abs(a.midY - b.midY) < height * 0.35, max(a.height, b.height) < height * 1.6,
              gap >= -0.25 * pixelHeight, gap <= pixelHeight * 1.6 else { return nil }
        // Vision may split an unspaced line at a comma and overlap the
        // resulting boxes. Join these before testing for paragraph wraps.
        if gap <= 0.5 * pixelHeight, let last = left.text.last, "，、；".contains(last),
           right.text.unicodeScalars.first?.properties.isIdeographic == true,
           min(a.width, b.width) * CGFloat(region.image.width) >= 3 * pixelHeight {
            return RecognizedTextLine(
                text: left.text + right.text,
                boundingBox: left.boundingBox.union(right.boundingBox)
            )
        }
        guard right.text.first?.isLowercase == true,
              left.text.contains(where: \.isWhitespace) || right.text.contains(where: \.isWhitespace) else { return nil }

        var prefix = left.text
        // A compact icon sometimes becomes a standalone letter or bullet in Vision.
        // Only remove it if a dense color patch is present at that end of the line.
        if let suffix = prefix.firstMatch(of: #/\s+[a-zA-Z•·]$/#),
           hasTrailingSymbol(in: a, image: region.image) {
            prefix.removeSubrange(suffix.range)
        }
        guard !prefix.isEmpty, prefix.last?.isPunctuation != true else { return nil }
        return RecognizedTextLine(
            text: prefix + " " + right.text,
            boundingBox: left.boundingBox.union(right.boundingBox)
        )
    }

    private static func hasTrailingSymbol(in box: CGRect, image: CGImage) -> Bool {
        let size = box.height * CGFloat(image.height)
        let area = CGRect(x: box.maxX * CGFloat(image.width) - size, y: (1 - box.maxY) * CGFloat(image.height),
                          width: size, height: size)
        guard size >= 10, let crop = image.cropping(to: area.integral),
              let sample = CGContext(data: nil, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 48,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = sample.data else { return false }
        sample.draw(crop, in: CGRect(x: 0, y: 0, width: 12, height: 12))
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: SIMD4<UInt8>.self), count: 144)
        let colored = pixels.count { pixel in
            max(pixel.x, pixel.y, pixel.z) - min(pixel.x, pixel.y, pixel.z) > 60
        }
        return colored > pixels.count / 4 && colored < pixels.count * 3 / 4
    }

    /// Each quoted post has its own byline. Vision may split the name and badge
    /// from the handle, or misread a row of action icons and counts as short words.
    private static func postMetadata(in lines: [RecognizedTextLine], boxes: [CGRect]) -> Set<Int> {
        // Vision may separate the @, read an underscore as a space, or
        // substitute a noncharacter for the dot and Cyrillic З for digit 3.
        let byline = Regex {
            #/(?i)@\s*[a-z0-9_]+(?:\s+[a-z0-9_]+)?\s*[·•.\u{FFFE}\u{FFFF}\u{FFFD}]\s*/#
            ChoiceOf {
                #/(?i)[\p{Nd}З]+\s*(?:s|m|h|d|w|mo|y)/#
                #/(?i)(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\p{Nd}{1,2}(?:,\s*\p{Nd}{4})?/#
            }
            #/\s*$/#
        }
        let missingDot = #/(?i)(?:^|[·•]\s*)@[a-z0-9_]+\s+\p{Nd}+\s*(?:s|m|h|d|w|mo|y)\s*$/#
        var skip = Set<Int>()
        for (id, header) in lines.enumerated() where header.text.contains(byline) || header.text.contains(missingDot) {
            skip.insert(id)
            let box = boxes[id]
            let band = box.minY...box.maxY
            let row = boxes.indices.filter { boxes[$0].minX < box.minX && band.contains(boxes[$0].midY) }
                .sorted { boxes[$0].maxX > boxes[$1].maxX }
            // Follow the display name and badges to the left of the handle.
            // Other columns can share this baseline.
            var neighbor = box
            for index in row {
                let candidate = boxes[index]
                guard neighbor.minX - candidate.maxX <= box.height * 4,
                      !hasParallelRows(candidate, neighbor, among: boxes) else { break }
                skip.insert(index)
                neighbor = candidate
            }
            // A menu icon or a different column can occur between the repost and the byline.
            for index in lines.indices where lines[index].text.lowercased().hasSuffix("reposted") {
                let above = boxes[index]
                if above.midY > box.maxY, above.minY - box.maxY < box.height,
                   above.maxX > neighbor.minX, above.minX < box.maxX {
                    skip.insert(index)
                }
            }
        }
        if let lastHeader = skip.max(), let bottom = boxes.last, bottom.maxY < boxes[lastHeader].minY {
            let footer = boxes.indices.filter { abs(boxes[$0].midY - bottom.midY) < bottom.height * 0.5 }
            let singleCounter = footer.count == 1
                && bottom.width > bottom.height * 2
                && lines[footer[0]].text.wholeMatch(of: #/\p{L}\s*\p{Nd}{1,3}/#) != nil
            if (footer.count > 1 || singleCounter), footer.allSatisfy({
                lines[$0].text.drop(while: { $0.isWhitespace || $0.isPunctuation }).count <= 4
            }),
               footer.contains(where: { lines[$0].text.contains(where: \.isNumber) }) {
                skip.formUnion(footer)
            }
        }
        return skip
    }

    // A mention is independent of its surrounding text, including unspaced Chinese.
    // Requiring a domain keeps "说@t3dotcodes比" from matching as an email address.
    private static let email = #/(?i)[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}/#
    private static let mention = #/@[a-zA-Z0-9_]+/#

    private static func needsTranslation(_ text: String) -> Bool {
        guard text.contains(where: \.isLetter) else { return false }
        // Standalone addresses, shortcuts and measurements remain part of the original bitmap.
        guard text.wholeMatch(of: email) == nil, text.wholeMatch(of: mention) == nil else { return false }
        return text.wholeMatch(of: #/(?i)(?:https?://|www\.|--|/|~/)\S+|[⌘⌥⇧⌃]+\S+|[\p{Nd}.,]+\s*(?:[kmgt]?i?b|px|hz|ms|kg|km|cm|mm)/#) == nil
    }

    private static let cjkNumericDate = #/(\p{Nd}+)\s*月\s*(\p{Nd}+)\s*[日号]/#
    private static let koreanNumericDate = #/(\p{Nd}+)\s*월\s*(\p{Nd}+)\s*일/#
    private static let chineseNumeralDate = #/([一二三四五六七八九十]{1,3})\s*月\s*([一二三四五六七八九十]{1,3})\s*[日号]/#
    private static let cjkNumericMonthYear = #/(\p{Nd}+)\s*[年년]\s*(\p{Nd}+)\s*[月월]/#
    private static let chineseNumeralMonthYear = #/(\p{Nd}+)\s*年\s*([一二三四五六七八九十]{1,3})\s*月/#
    private static let englishMonthDay = #/(?i)\b(January|February|March|April|May|June|July|August|September|October|November|December|Sept|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\.?\s+(\p{Nd}+)(?:st|nd|rd|th)?(?![\p{L}\p{N}])/#
    private static let englishDayMonth = #/(?i)\b(\p{Nd}+)(?:st|nd|rd|th)?\s+(?:of\s+)?(January|February|March|April|May|June|July|August|September|October|November|December|Sept|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\.?(?![\p{L}\p{N}])/#
    private static let englishMonthYear = #/(?i)\b(January|February|March|April|May|June|July|August|September|October|November|December|Sept|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\.?\s+(\p{Nd}+)(?![\p{L}\p{N}])/#

    private static func protectedDateMatches(
        in text: String
    ) -> [(range: Range<String.Index>, value: String)] {
        var accepted: [(range: Range<String.Index>, value: String)] = []
        func accepts(_ range: Range<String.Index>) -> Bool {
            !accepted.contains {
                $0.range.lowerBound < range.upperBound && range.lowerBound < $0.range.upperBound
            }
        }
        func add<Output>(_ regex: Regex<Output>, _ transform: (Regex<Output>.Match) -> String?) {
            for match in text.matches(of: regex) {
                guard accepts(match.range), let value = transform(match) else { continue }
                accepted.append((match.range, value))
            }
        }
        add(cjkNumericDate) { match in
            guard let month = decimalNumber(match.1), let day = decimalNumber(match.2) else { return nil }
            return canonicalDate(month: month, day: day)
        }
        add(koreanNumericDate) { match in
            guard let month = decimalNumber(match.1), let day = decimalNumber(match.2) else { return nil }
            return canonicalDate(month: month, day: day)
        }
        add(chineseNumeralDate) { match in
            guard let month = chineseNumber(match.1), let day = chineseNumber(match.2) else { return nil }
            return canonicalDate(month: month, day: day)
        }
        add(cjkNumericMonthYear) { match in
            guard let year = decimalYear(match.1), let month = decimalNumber(match.2) else { return nil }
            return canonicalMonthYear(month: month, year: year)
        }
        add(chineseNumeralMonthYear) { match in
            guard let year = decimalYear(match.1), let month = chineseNumber(match.2) else { return nil }
            return canonicalMonthYear(month: month, year: year)
        }
        add(englishMonthDay) { match in
            guard match.1.first?.isUppercase == true,
                  let month = englishMonth(match.1), let day = decimalNumber(match.2) else { return nil }
            return canonicalDate(month: month, day: day)
        }
        add(englishDayMonth) { match in
            guard match.2.first?.isUppercase == true,
                  let day = decimalNumber(match.1), let month = englishMonth(match.2) else { return nil }
            return canonicalDate(month: month, day: day)
        }
        add(englishMonthYear) { match in
            guard match.1.first?.isUppercase == true,
                  let month = englishMonth(match.1), let year = decimalYear(match.2) else { return nil }
            return canonicalMonthYear(month: month, year: year)
        }
        return accepted.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func canonicalDate(month: Int, day: Int) -> String? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        return "date(\(month),\(day))"
    }

    private static func canonicalMonthYear(month: Int, year: Int) -> String? {
        guard (1...12).contains(month) else { return nil }
        return "monthYear(\(month),\(year))"
    }

    private static func decimalNumber(_ text: Substring) -> Int? {
        Int(text.folding(options: .widthInsensitive, locale: nil))
    }

    private static func decimalYear(_ text: Substring) -> Int? {
        guard text.count == 4, let year = decimalNumber(text) else { return nil }
        return year
    }

    private static func chineseNumber(_ text: Substring) -> Int? {
        let digits: [Character: Int] = [
            "一": 1,
            "二": 2,
            "三": 3,
            "四": 4,
            "五": 5,
            "六": 6,
            "七": 7,
            "八": 8,
            "九": 9,
        ]
        if text == "十" { return 10 }
        if text.count == 1, let character = text.first { return digits[character] }
        guard let ten = text.firstIndex(of: "十") else { return nil }
        let tensText = text[..<ten]
        let onesText = text[text.index(after: ten)...]
        let tens: Int
        if tensText.isEmpty {
            tens = 1
        } else if tensText.count == 1, let character = tensText.first, let value = digits[character] {
            tens = value
        } else {
            return nil
        }
        let ones: Int
        if onesText.isEmpty {
            ones = 0
        } else if onesText.count == 1, let character = onesText.first, let value = digits[character] {
            ones = value
        } else {
            return nil
        }
        return tens * 10 + ones
    }

    private static func englishMonth(_ text: Substring) -> Int? {
        switch text.lowercased().prefix(3) {
        case "jan": return 1
        case "feb": return 2
        case "mar": return 3
        case "apr": return 4
        case "may": return 5
        case "jun": return 6
        case "jul": return 7
        case "aug": return 8
        case "sep": return 9
        case "oct": return 10
        case "nov": return 11
        case "dec": return 12
        default: return nil
        }
    }

    private static func protectedValues(_ text: String) -> [String] {
        // Swift's \d also matches Han numerals such as 一 in 另一个. Only compare decimal digits.
        let number = #/(?i)[+＋−\-－$€£¥]?\p{Nd}+(?:[.,:．：]\p{Nd}+)*(?:\s*(?:[%％]|[kmgt]?i?b|px|hz|ms|kg|km|cm|mm)(?![a-z]))?/#
        let pattern = ChoiceOf {
            #/(?i)(?:https?://|www\.)[^\s，。！？、]+/#
            email
            mention
            #/(?i)[⌘⌥⇧⌃]+[a-z0-9]/#
            number
        }
        let nonNumericRanges = text.matches(of: pattern).compactMap { match -> Range<String.Index>? in
            String(match.output).wholeMatch(of: number) == nil ? match.range : nil
        }
        let protectedDates = protectedDateMatches(in: text).filter { date in
            !nonNumericRanges.contains {
                $0.lowerBound < date.range.upperBound && date.range.lowerBound < $0.upperBound
            }
        }
        var masked = ""
        var cursor = text.startIndex
        for date in protectedDates {
            masked += text[cursor..<date.range.lowerBound]
            masked += " "
            cursor = date.range.upperBound
        }
        masked += text[cursor...]
        var values = masked.matches(of: pattern).map { match in
            let token = String(match.output)
            guard token.wholeMatch(of: number) != nil else {
                return token.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:)"))
            }
            return token.folding(options: .widthInsensitive, locale: nil)
                .replacingOccurrences(of: "−", with: "-").filter { !$0.isWhitespace }
        }
        values.append(contentsOf: protectedDates.map(\.value))
        return values.sorted()
    }

    enum Result {
        case image(LocalImageRenderer.Output)
        case text(String)
        case unchanged
        case changedValue
    }

    @concurrent
    func fallbackColors() async -> LocalImageRenderer.TextColors? {
        LocalImageRenderer.textColors(in: image)
    }

    func applying(_ translations: [String]) async throws -> Result {
        guard translations.count == blocks.count, !blocks.isEmpty else { throw TranslationError.invalidResponse }
        var drawing: [LocalImageRenderer.Block] = []
        var preserving = preservedRects
        var output: [String] = []
        var keptOriginal = false
        for (block, translation) in zip(blocks, translations) {
            let body = translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { throw TranslationError.invalidResponse }
            // Compare a multiset per paragraph, not per visual line. Reordering
            // within the translation is safe, moving a value to another block isn't.
            let values = Self.protectedValues(block.source.bodyText)
            guard values == Self.protectedValues(body) else {
                // Leave this block's pixels untouched. The text fallback must also use the safe original.
                keptOriginal = true
                preserving.append(contentsOf: block.rects)
                output.append(block.source.displayText)
                continue
            }
            let translated = ParagraphTextBlock(kind: block.source.kind, bodyLines: [body]).displayText
            output.append(translated)
            if translated != block.source.displayText {
                let mentions = values.filter { $0.hasPrefix("@") }
                drawing.append(.init(
                    lineRects: block.rects, translation: translated,
                    mention: mentions.count == 1 ? mentions.first : nil
                ))
            } else {
                preserving.append(contentsOf: block.rects)
            }
        }

        // A selection containing only names or already-translated words
        // should not be covered with a duplicate copy of the source text.
        if drawing.isEmpty { return keptOriginal ? .changedValue : .unchanged }
        if let image = try await Self.render(image: image, blocks: drawing, preserving: preserving) {
            return .image(image)
        }
        return .text(output.joined(separator: "\n"))
    }

    @concurrent
    private static func render(
        image: CGImage, blocks: [LocalImageRenderer.Block], preserving: [CGRect]
    ) async throws -> LocalImageRenderer.Output? {
        try LocalImageRenderer.render(image: image, blocks: blocks, preserving: preserving)
    }
}
