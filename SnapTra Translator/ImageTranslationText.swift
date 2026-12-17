import CoreText
import Foundation

nonisolated struct ImageTranslationText: Equatable, Sendable {
    struct CharacterBox: Equatable, Sendable {
        let rect: CGRect
        let range: NSRange
        let block: NSRange
    }

    private(set) var string: String
    private(set) var boxes: [CharacterBox] = []

    init(_ string: String) {
        self.string = string
    }

    mutating func append(_ text: String) -> NSRange {
        if !string.isEmpty { string.append("\n") }
        let block = NSRange(location: string.utf16.count, length: text.utf16.count)
        string.append(text)
        return block
    }

    mutating func record(_ line: CTLine, at baseline: CGPoint, clippedTo clip: CGRect, block: NSRange) {
        let bounds = CTLineGetBoundsWithOptions(line, []).offsetBy(dx: baseline.x, dy: baseline.y)
        var characters: [CharacterBox] = []
        var left: (position: CGFloat, index: Int)?
        CTLineEnumerateCaretOffsets(line) { offset, index, _, _ in
            let position = baseline.x + CGFloat(offset)
            guard let start = left else {
                left = (position, index)
                return
            }
            left = nil
            let rect = CGRect(
                x: start.position, y: bounds.minY,
                width: position - start.position, height: bounds.height
            ).intersection(clip)
            guard !rect.isEmpty, min(start.index, index) >= 0, max(start.index, index) < block.length else { return }
            let range = NSRange(
                location: block.location + min(start.index, index),
                length: abs(start.index - index) + 1
            )
            characters.append(CharacterBox(rect: rect, range: range, block: block))
        }
        boxes.append(contentsOf: characters)
    }

    func positionedBoxes(imageSize: CGSize, in rect: CGRect) -> [CharacterBox] {
        guard imageSize.width > 0, imageSize.height > 0 else { return [] }
        let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
        let transform = CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: rect.midX - imageSize.width * scale / 2, ty: rect.midY - imageSize.height * scale / 2
        )
        return boxes.compactMap { box in
            let visible = box.rect.applying(transform).intersection(rect)
            guard !visible.isEmpty else { return nil }
            return CharacterBox(rect: visible, range: box.range, block: box.block)
        }
    }
}
