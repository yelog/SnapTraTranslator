import CoreGraphics
import Foundation

/// Vision can bundle a status, an accent-colored action and their icons into
/// one observation. Only split when the image and the word boxes agree.
nonisolated enum ImageTranslationLabels {
    static func split(
        _ text: String, in box: CGRect, image: CGImage,
        wordBox: (Range<String.Index>) -> CGRect?
    ) -> [RecognizedTextLine]? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count >= 2, !text.contains("@"), !text.contains("://"),
              let first = words.first, let last = words.last else { return nil }
        func isIcon(_ word: Substring) -> Bool {
            word.count == 1 && word.first.map { $0.isSymbol || "•·‹›".contains($0) } == true
        }
        let start = isIcon(first) ? 1 : 0
        guard start > 0 || isIcon(last) || words.dropFirst().contains(where: { $0.first?.isUppercase == true }),
              let ending = last.last, !".!?。！？".contains(ending) else { return nil }

        let width = CGFloat(image.width), height = CGFloat(image.height)
        let crop = CGRect(x: box.minX * width, y: (1 - box.maxY) * height,
                          width: box.width * width, height: box.height * height)
            .integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard crop.height >= 8, crop.width > crop.height * 3, let strip = image.cropping(to: crop),
              let context = CGContext(
                data: nil, width: strip.width, height: strip.height, bitsPerComponent: 8,
                bytesPerRow: strip.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ), let data = context.data else { return nil }
        context.draw(strip, in: CGRect(origin: .zero, size: crop.size))
        let pixels = data.assumingMemoryBound(to: SIMD4<UInt8>.self)
        var colored = [Bool](repeating: false, count: strip.width)
        for y in 0..<strip.height {
            for x in 0..<strip.width where !colored[x] {
                let pixel = pixels[y * strip.width + x]
                colored[x] = max(pixel.x, pixel.y, pixel.z) - min(pixel.x, pixel.y, pixel.z) > 65
            }
        }
        guard let left = colored.firstIndex(of: true), let right = colored.lastIndex(of: true),
              right - left > strip.height, left > strip.height,
              colored[left...right].count(where: { $0 }) * 2 > right - left else { return nil }
        let accent = (CGFloat(left) + crop.minX)...(CGFloat(right) + crop.minX)
        // Sometimes Vision assigns the leading icon to the first word, even
        // though it leaves the symbol out of the recognized string.
        let background = pixels[0]
        func hasInk(_ x: Int) -> Bool {
            (0..<strip.height).contains { y in
                let pixel = pixels[y * strip.width + x]
                return abs(Int(pixel.x) - Int(background.x)) > 8
                    || abs(Int(pixel.y) - Int(background.y)) > 8
                    || abs(Int(pixel.z) - Int(background.z)) > 8
            }
        }
        var spans: [CGRect] = []
        for word in words {
            guard let rect = wordBox(word.startIndex..<word.endIndex), !rect.isEmpty,
                  rect.intersects(box), rect.maxX.isFinite, rect.minX.isFinite else { return nil }
            spans.append(rect)
        }
        let coloredWords = spans.indices.filter { accent.contains(spans[$0].midX * width) }
        guard let link = coloredWords.first, let end = coloredWords.last, link > start,
              words[link].first?.isLowercase == false,
              coloredWords.count == end - link + 1,
              abs(spans[link].minX * width - accent.lowerBound) < crop.height * 0.5,
              abs(spans[end].maxX * width - accent.upperBound) < crop.height else { return nil }

        let firstWord = spans[start]
        var startX = firstWord.minX * width
        let firstLimit = min(left, Int(firstWord.maxX * width - crop.minX))
        var leadingIcon = start > 0
        if firstLimit > strip.height, let firstInk = (0..<firstLimit).first(where: hasInk),
           start > 0 || (firstWord.width * width > crop.height * 2 && firstInk < strip.height / 2) {
            let gap = max(4, strip.height / 6)
            let limit = min(firstInk + strip.height * 3 / 2, firstLimit - gap)
            if firstInk < limit, let seam = (firstInk..<limit).first(where: { x in
                !(x..<(x + gap)).contains(where: hasInk)
            }), let next = (seam..<firstLimit).first(where: hasInk) {
                startX = crop.minX + CGFloat(next) - 1
                leadingIcon = true
            }
        }
        // The recognizer sometimes assigns a few letters to a trailing gear.
        if end < words.count - 1 {
            guard end == words.count - 2,
                  isIcon(last) || (leadingIcon && last.count <= 2 && last.allSatisfy(\.isLetter)
                                    && spans[end + 1].width * width < 1.5 * crop.height) else { return nil }
        }
        func label(_ range: Range<Int>, from x: CGFloat, to right: CGFloat) -> RecognizedTextLine {
            RecognizedTextLine(
                text: words[range].joined(separator: " "),
                boundingBox: CGRect(x: x / width, y: box.minY, width: (right - x) / width, height: box.height)
            )
        }
        let stopX = min(spans[link - 1].maxX * width, accent.lowerBound - 5)
        guard stopX > startX else { return nil }
        return [
            label(start..<link, from: startX, to: stopX),
            label(link..<(end + 1), from: accent.lowerBound - 1, to: accent.upperBound + 2),
        ]
    }
}
