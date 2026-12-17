import CoreGraphics
import CoreText
import Foundation
import ImageIO
import simd
import UniformTypeIdentifiers

/// Only commit complete, non-overlapping blocks. If none fit, the caller
/// displays the validated text inside the original selection.
nonisolated enum LocalImageRenderer {
    struct TextColors: Equatable, Sendable {
        let background: CGColor
        let foreground: CGColor
    }

    /// Sample only when the entire selection needs a text fallback. Nearest
    /// neighbor sampling avoids mixing antialiased glyphs into the page color.
    static func textColors(in image: CGImage) -> TextColors? {
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        let width = min(128, image.width), height = min(80, image.height)
        guard let canvas = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ), let data = canvas.data, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        canvas.interpolationQuality = .none
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        typealias Pixel = SIMD4<UInt8>
        let pixels = UnsafeBufferPointer(start: data.assumingMemoryBound(to: Pixel.self), count: width * height)
        var counts: [Pixel: Int] = [:]
        var total = SIMD4<Float>.zero
        var count = 0
        withExtendedLifetime(canvas) {
            for pixel in pixels where pixel.w == 255 {
                counts[pixel, default: 0] += 1
                total += SIMD4<Float>(pixel)
                count += 1
            }
        }
        guard let dominant = counts.max(by: { $0.value < $1.value }) else { return nil }
        func color(_ pixel: Pixel) -> CGColor? {
            CGColor(colorSpace: space, components: [
                CGFloat(pixel.x) / 255, CGFloat(pixel.y) / 255, CGFloat(pixel.z) / 255, 1,
            ])
        }
        func luminance(_ color: CGColor) -> CGFloat {
            guard let rgb = color.converted(to: sRGB, intent: .defaultIntent, options: nil)?.components else { return 0 }
            func linear(_ c: CGFloat) -> CGFloat {
                c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2])
        }
        // Textured captures may have no dominant color. Keep their overall hue.
        let base = dominant.value * 5 >= count
            ? dominant.key : Pixel((total / Float(count)).rounded(.toNearestOrAwayFromZero))
        guard let background = color(base) else { return nil }
        let light = luminance(background)
        let candidates = counts.filter { $0.key != base && $0.value >= max(2, count / 200) }
        for candidate in candidates.sorted(by: { $0.value > $1.value }) {
            guard let foreground = color(candidate.key) else { continue }
            let ink = luminance(foreground)
            if (max(light, ink) + 0.05) / (min(light, ink) + 0.05) >= 4.5 {
                return TextColors(background: background, foreground: foreground)
            }
        }
        return TextColors(background: background, foreground: CGColor(gray: light > 0.179 ? 0 : 1, alpha: 1))
    }

    struct Block: Sendable {
        /// Vision coordinates, in reading order, relative to this capture.
        let lineRects: [CGRect]
        let translation: String
        let mention: String?

        init(lineRects: [CGRect], translation: String, mention: String? = nil) {
            self.lineRects = lineRects
            self.translation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
            self.mention = mention
        }
    }

    struct Output: Sendable {
        let data: Data
        let text: ImageTranslationText
    }

    private enum Background {
        case interpolated([(start: SIMD4<Float>, slope: SIMD4<Float>)])
        case solid(CGColor)
    }

    private struct Row {
        let rect: CGRect
        let ink: CGColor
        let centered: Bool
        let accent: CGColor?
        let patch: CGRect
        let background: Background
        let symbol: Range<Int>?

        var textAreas: [CGRect] {
            guard let symbol else { return [rect] }
            let start = CGFloat(symbol.lowerBound) - 2
            let end = CGFloat(symbol.upperBound) + 2
            let before = CGRect(x: rect.minX, y: rect.minY, width: start - rect.minX, height: rect.height)
            let after = CGRect(x: end, y: rect.minY, width: rect.maxX - end, height: rect.height)
            // Do not strand a single character on the other side of an icon.
            return [before, after].filter { $0.size.width >= 2 * rect.height }
        }

        func erase(in canvas: CGContext) {
            if case .solid(let color) = background {
                canvas.setFillColor(color)
                canvas.fill(patch)
                return
            }
            guard case .interpolated(let columns) = background else { return }
            guard let data = canvas.data else { return }
            let pixels = data.assumingMemoryBound(to: SIMD4<UInt8>.self)
            let stride = canvas.bytesPerRow / 4
            for (dx, column) in columns.enumerated() {
                let x = Int(patch.minX) + dx
                if symbol?.contains(x) == true { continue }
                for dy in 0..<Int(patch.height) {
                    let y = Int(patch.minY) + dy
                    let color = column.start + column.slope * Float(dy + 1)
                    pixels[(canvas.height - 1 - y) * stride + x] = SIMD4<UInt8>(color.rounded(.toNearestOrAwayFromZero))
                }
            }
        }
    }

    private struct Label {
        let rect: CGRect
        let ink: CGColor
        let centered: Bool
        let line: CTLine
    }

    private enum Layout {
        case lines([Label])
        case paragraph(CTFrame, CGRect)
    }

    static func render(image: CGImage, blocks: [Block], preserving: [CGRect] = []) throws -> Output? {
        try Task.checkCancellation()
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB()
        guard !blocks.isEmpty,
              let canvas = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
              ) else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        canvas.draw(image, in: bounds)
        let scale = CGAffineTransform(scaleX: bounds.width, y: bounds.height)
        func pixelRect(_ box: CGRect) -> CGRect {
            guard box.size.width > 0, box.size.height > 0, box.minX.isFinite, box.minY.isFinite,
                  box.maxX.isFinite, box.maxY.isFinite else { return .null }
            return box.applying(scale).integral.intersection(bounds)
        }

        // Plan every line against the original pixels. A failed layout must not
        // erase even the first line of a multi-line block.
        let originals = blocks.map { $0.lineRects.map(pixelRect) }
        let boxes = originals.flatMap { $0 }.filter { !$0.isEmpty }
        var reserved = preserving.map(pixelRect).filter { !$0.isEmpty }
        var plans: [(rows: [Row], layout: Layout, text: String)] = []
        for (index, block) in blocks.enumerated() {
            try Task.checkCancellation()
            let rows = try originals[index].compactMap { box -> Row? in
                try Task.checkCancellation()
                guard box.width >= 4, box.height >= 10 else { return nil }
                let rect = separated(box, from: boxes)
                return inspect(rect, in: canvas, bounds: bounds, space: space, findAccent: block.mention != nil)
                    ?? backedRow(rect, in: canvas, space: space)
            }
            guard rows.count == block.lineRects.count, !rows.isEmpty else {
                reserved.append(contentsOf: originals[index].filter { !$0.isEmpty })
                continue
            }
            // Keep the original baselines where possible. For expanded text,
            // try the paragraph's whitespace before shrinking the type further.
            if let labels = layout(block, in: rows, scales: [0.94, 0.86, 0.78, 0.70]) {
                plans.append((rows, .lines(labels), block.translation))
            } else if let layout = paragraphLayout(block, rows: rows, canvas: canvas, isFree: { area in
                !reserved.contains(where: area.intersects) && !originals.indices.contains { other in
                    other != index && originals[other].contains(where: area.intersects)
                }
            }) {
                plans.append((rows, layout, block.translation))
            } else if let labels = layout(block, in: rows, scales: [0.60, 0.50]) {
                plans.append((rows, .lines(labels), block.translation))
            } else {
                reserved.append(contentsOf: originals[index].filter { !$0.isEmpty })
            }
        }

        // Neither side of a conflict wins by iteration order.
        var rejected = Set<Int>()
        var occupied: [(index: Int, patch: CGRect)] = []
        for (index, plan) in plans.enumerated() {
            let patches: [CGRect]
            switch plan.layout {
            case .lines:
                patches = plan.rows.map(\.patch)
            case .paragraph(_, let area):
                // The glyphs can use the spaces between the original rows.
                patches = [plan.rows.reduce(area) { $0.union($1.patch) }]
            }
            for patch in patches {
                if reserved.contains(where: { !$0.intersection(patch).isEmpty }) {
                    rejected.insert(index)
                }
                for previous in occupied where !previous.patch.intersection(patch).isEmpty {
                    rejected.insert(index)
                    rejected.insert(previous.index)
                }
                occupied.append((index, patch))
            }
        }
        try Task.checkCancellation()
        guard plans.count > rejected.count else { return nil }

        var text = ImageTranslationText("")
        for (index, plan) in plans.enumerated() where !rejected.contains(index) {
            try Task.checkCancellation()
            let block = text.append(plan.text)
            for row in plan.rows {
                row.erase(in: canvas)
            }
            if case .paragraph(let frame, let area) = plan.layout {
                canvas.saveGState()
                canvas.clip(to: area)
                CTFrameDraw(frame, canvas)
                canvas.restoreGState()
                guard let lines = CTFrameGetLines(frame) as? [CTLine], !lines.isEmpty else { continue }
                var origins = [CGPoint](repeating: .zero, count: lines.count)
                CTFrameGetLineOrigins(frame, CFRange(), &origins)
                for (line, origin) in zip(lines, origins) {
                    let baseline = CGPoint(x: area.minX + origin.x, y: area.minY + origin.y)
                    text.record(line, at: baseline, clippedTo: area, block: block)
                }
                continue
            }
            guard case .lines(let labels) = plan.layout else { continue }
            for label in labels {
                let ink = CTLineGetBoundsWithOptions(label.line, .useGlyphPathBounds)
                let x = label.centered ? label.rect.midX - ink.midX : label.rect.minX - ink.minX
                let baseline = CGPoint(x: x, y: label.rect.midY - ink.midY)
                canvas.saveGState()
                canvas.clip(to: label.rect)
                canvas.setFillColor(label.ink)
                canvas.textPosition = baseline
                CTLineDraw(label.line, canvas)
                canvas.restoreGState()
                text.record(label.line, at: baseline, clippedTo: label.rect, block: block)
            }
        }

        try Task.checkCancellation()
        let data = NSMutableData()
        guard let output = canvas.makeImage(),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, output, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Output(data: data as Data, text: text)
    }

    /// Vision may include a few pixels of the same blank leading in two rows.
    /// Probe their shared midpoint. The normal clean-edge checks still apply.
    private static func separated(_ box: CGRect, from boxes: [CGRect]) -> CGRect {
        var low = box.minY, high = box.maxY
        for other in boxes {
            let overlap = box.intersection(other)
            guard !overlap.isEmpty, overlap.height <= min(6, min(box.height, other.height) * 0.25) else { continue }
            let seam = floor(overlap.midY)
            if box.midY > other.midY {
                low = max(low, seam)
            } else {
                high = min(high, seam + 1)
            }
        }
        return CGRect(x: box.minX, y: low, width: box.width, height: high - low)
    }

    /// The sampled colors and the drawing context must use the same profile,
    /// including on wide-gamut screens. Bitmap rows start at the top.
    private static func inspect(
        _ rect: CGRect, in canvas: CGContext, bounds: CGRect, space: CGColorSpace, findAccent: Bool
    ) -> Row? {
        guard let data = canvas.data else { return nil }
        let pixels = data.assumingMemoryBound(to: SIMD4<UInt8>.self)
        let height = canvas.height
        let stride = canvas.bytesPerRow / 4
        func index(_ x: Int, _ y: Int) -> Int {
            (height - 1 - y) * stride + x
        }
        func sample(_ x: Int, _ y: Int) -> SIMD4<Float> {
            SIMD4<Float>(pixels[index(x, y)])
        }

        let patch = rect.insetBy(dx: -2, dy: -2).intersection(bounds)
        let left = Int(patch.minX), right = Int(patch.maxX) - 1
        // Closely spaced Vision boxes can include the neighboring line. Find the
        // nearest smooth scanline between them before removing any pixels.
        func cleanEdge(_ edge: Int, outward: Int) -> Int? {
            for shift in [0, 1, 2, -1, -2, 3] {
                let y = edge + shift * outward
                guard (0..<height).contains(y) else { continue }
                let a = sample(left, y)
                let slope = (sample(right, y) - a) / Float(right - left)
                if (left...right).allSatisfy({ x in
                    // Faint antialiasing on this edge would be smeared across the entire patch.
                    simd_reduce_max(abs(sample(x, y) - (a + slope * Float(x - left)))) <= 2
                }) { return y }
            }
            return nil
        }
        guard let bottom = cleanEdge(Int(rect.minY), outward: -1),
              let top = cleanEdge(Int(rect.maxY) - 1, outward: 1), top > bottom + 1 else { return nil }
        let lower = sample(left, bottom)
        var ink = lower
        var maxContrast: Float = 0
        var backgroundCount = 0
        var accentInk: SIMD4<Float>?
        var maxChroma: Float = 60
        func chroma(_ color: SIMD4<Float>) -> Float {
            max(color.x, color.y, color.z) - min(color.x, color.y, color.z)
        }

        var columns: [(SIMD4<Float>, SIMD4<Float>)] = []
        columns.reserveCapacity(right - left + 1)
        var hasInk = [Bool](repeating: false, count: right - left + 1)
        var firstColor = right, lastColor = left, colorCount = 0
        for x in left...right {
            // Only attempt smooth backgrounds. Borders, icons and texture crossing
            // the patch boundary make it unsafe to interpolate beneath the text.
            let a = sample(x, bottom), b = sample(x, top)
            let slope = (b - a) / Float(top - bottom)
            columns.append((a, slope))
            for y in bottom...top {
                let color = sample(x, y)
                guard color.w == 255 else { return nil }
                let background = a + slope * Float(y - bottom)
                let contrast = simd_reduce_max(abs(color - background))
                if contrast > 2 { hasInk[x - left] = true }
                if contrast <= 12 {
                    backgroundCount += 1
                } else if x == left || x == right {
                    // Vision can underestimate a final glyph by two pixels.
                    // Accept only a stroke connected to the inside of the box
                    // that ends here. Never grow the erase patch into a neighbor.
                    let step = x == left ? -1 : 1
                    guard (0..<canvas.width).contains(x + step), chroma(color) < 40,
                          simd_reduce_max(abs(sample(x + step, y) - background)) <= 2,
                          simd_reduce_max(abs(sample(x - step, y) - background)) >= contrast - 2,
                          simd_reduce_max(abs(sample(x - 2 * step, y) - background)) > 12 else { return nil }
                } else if contrast >= 40, chroma(background) < 32, chroma(color) > 60 {
                    firstColor = min(firstColor, x)
                    lastColor = max(lastColor, x)
                    colorCount += 1
                    if findAccent, chroma(color) > maxChroma {
                        maxChroma = chroma(color)
                        accentInk = color
                    }
                }
                if contrast > maxContrast {
                    maxContrast = contrast
                    ink = color
                }
            }
        }

        func cgColor(_ pixel: SIMD4<Float>) -> CGColor? {
            CGColor(colorSpace: space, components: [
                CGFloat(pixel.x) / 255, CGFloat(pixel.y) / 255, CGFloat(pixel.z) / 255, 1,
            ])
        }
        guard maxContrast >= 40, backgroundCount * 2 >= Int(patch.width) * (top - bottom + 1),
              let color = cgColor(ink) else { return nil }
        // A short light label on an accent-colored background is usually a button.
        let centered = min(ink.x, ink.y, ink.z) > 200 && chroma(lower) > 48
        let slot = CGRect(x: left, y: bottom + 1, width: right - left + 1, height: top - bottom - 1)
        // Preserve compact, saturated symbols embedded in neutral prose. Include
        // highlights and antialiased edges up to the adjacent whitespace.
        var symbol: Range<Int>?
        if !findAccent, chroma(ink) < 32, rect.width > 4 * rect.height,
           CGFloat(colorCount) > 0.16 * rect.height * rect.height {
            while firstColor > left, hasInk[firstColor - left] { firstColor -= 1 }
            while lastColor < right, hasInk[lastColor - left] { lastColor += 1 }
            let width = CGFloat(lastColor - firstColor)
            if width >= 0.4 * rect.height, width <= 1.4 * rect.height {
                symbol = firstColor..<(lastColor + 1)
            }
        }
        return Row(rect: rect.intersection(slot), ink: color, centered: centered, accent: accentInk.flatMap(cgColor),
                   patch: slot, background: .interpolated(columns), symbol: symbol)
    }

    /// A tight crop may have no clean outside scanline. Use the predominant
    /// background inside the line, or a contrasting strip on textured pixels.
    /// Only extend the patch to the capture boundary for a clipped descender.
    private static func backedRow(_ rect: CGRect, in canvas: CGContext, space: CGColorSpace) -> Row? {
        guard rect.width >= 4, rect.height >= 10, let data = canvas.data else { return nil }
        let pixels = data.assumingMemoryBound(to: SIMD4<UInt8>.self)
        let stride = canvas.bytesPerRow / 4
        let left = rect.minX <= 2 ? 0 : Int(rect.minX)
        let right = rect.maxX >= CGFloat(canvas.width - 2) ? canvas.width - 1 : Int(rect.maxX) - 1
        let bottom = rect.minY <= 2 ? 0 : Int(rect.minY)
        let top = rect.maxY >= CGFloat(canvas.height - 2) ? canvas.height - 1 : Int(rect.maxY) - 1
        let patch = CGRect(x: left, y: bottom, width: right - left + 1, height: top - bottom + 1)
        // Majority vote keeps memory bounded even if every pixel is different.
        var base = SIMD4<UInt8>.zero
        var votes = 0
        var hasTextContrast = false
        var hasColoredEdge = false
        var brightness = 0
        for y in bottom...top {
            let offset = (canvas.height - 1 - y) * stride
            let first = pixels[offset + left]
            for x in left...right {
                let pixel = pixels[offset + x]
                guard pixel.w == 255 else { return nil }
                if !hasTextContrast {
                    hasTextContrast = simd_reduce_max(abs(SIMD4<Float>(pixel) - SIMD4<Float>(first))) >= 40
                }
                if (x == left && left > 0) || (x == right && right < canvas.width - 1),
                   max(pixel.x, pixel.y, pixel.z) - min(pixel.x, pixel.y, pixel.z) > 60 {
                    hasColoredEdge = true
                }
                brightness += Int(pixel.x) + 2 * Int(pixel.y) + Int(pixel.z)
                if votes == 0 { base = pixel }
                votes += pixel == base ? 1 : -1
            }
        }
        guard hasTextContrast else { return nil }
        let count = Int(patch.width * patch.height)
        var matches = 0
        for y in bottom...top {
            let offset = (canvas.height - 1 - y) * stride
            for x in left...right where pixels[offset + x] == base { matches += 1 }
        }
        let flat = matches * 2 > count
        // Protect an icon crossing a neutral background. A colorful photo
        // or a solid accent-colored button may itself reach the edge.
        if flat, hasColoredEdge, max(base.x, base.y, base.z) - min(base.x, base.y, base.z) < 32 {
            return nil
        }
        let dark = flat ? Int(base.x) + 2 * Int(base.y) + Int(base.z) < 512 : brightness < count * 512
        let shade: CGFloat = dark ? 0.12 : 0.97
        let components: [CGFloat] = flat
            ? [CGFloat(base.x) / 255, CGFloat(base.y) / 255, CGFloat(base.z) / 255, 1]
            : [shade, shade, shade, 1]
        guard let backing = CGColor(colorSpace: space, components: components) else { return nil }
        let ink = CGColor(gray: dark ? 1 : 0, alpha: 1)
        return Row(rect: rect, ink: ink, centered: false, accent: nil,
                   patch: patch, background: .solid(backing), symbol: nil)
    }

    /// A short last source line does not limit the width of a translated
    /// paragraph. Reuse only verified empty space inside its original bounds.
    private static func paragraphLayout(
        _ block: Block, rows: [Row], canvas: CGContext, isFree: (CGRect) -> Bool
    ) -> Layout? {
        guard rows.count >= 2, block.mention == nil, let first = rows.first,
              let height = rows.map(\.rect.height).min(), height >= 10 else { return nil }
        guard rows.allSatisfy({ row in
            !row.centered && row.symbol == nil && row.ink == first.ink
                && abs(row.rect.minX - first.rect.minX) <= height * 0.75
        }) else { return nil }
        let area = rows.reduce(CGRect.null) { $0.union($1.rect) }
        guard isFree(area), hasClearGaps(in: area, rows: rows, canvas: canvas) else { return nil }

        let path = CGPath(rect: area, transform: nil)
        let text = block.translation
        guard !text.isEmpty else { return nil }
        let largest = max(10, floor(height * 0.9))
        let smallest = max(10, floor(height * 0.5))
        let step = max(1, floor(height / 24))
        for candidate in stride(from: largest, to: smallest - step, by: -step) {
            guard !Task.isCancelled else { return nil }
            let size = max(smallest, candidate)
            guard let font = CTFontCreateUIFontForLanguage(.system, size, nil) else { return nil }
            let string = NSAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): first.ink,
            ])
            let setter = CTFramesetterCreateWithAttributedString(string)
            let frame = CTFramesetterCreateFrame(setter, CFRange(), path, nil)
            if CTFrameGetVisibleStringRange(frame).length == string.length {
                return .paragraph(frame, area)
            }
        }
        return nil
    }

    /// Only the original patches will be erased. Check both their sampled
    /// background and every newly occupied pixel for borders or missed icons.
    private static func hasClearGaps(in area: CGRect, rows: [Row], canvas: CGContext) -> Bool {
        guard let data = canvas.data, let first = rows.first,
              case .interpolated(let columns) = first.background,
              let base = columns.first?.start else { return false }
        for row in rows {
            guard case .interpolated(let samples) = row.background, samples.allSatisfy({ column in
                let end = column.start + column.slope * Float(row.patch.height + 1)
                return simd_reduce_max(abs(column.start - base)) <= 2 && simd_reduce_max(abs(end - base)) <= 2
            }) else { return false }
        }
        let pixels = data.assumingMemoryBound(to: SIMD4<UInt8>.self)
        for y in Int(area.minY)..<Int(area.maxY) {
            let patch = rows.first { $0.patch.minY <= CGFloat(y) && CGFloat(y) < $0.patch.maxY }?.patch
            let left = Int(patch?.minX ?? area.minX), right = Int(patch?.maxX ?? area.minX)
            let offset = (canvas.height - 1 - y) * (canvas.bytesPerRow / 4)
            for x in Int(area.minX)..<Int(area.maxX) where x < left || x >= right {
                if simd_reduce_max(abs(SIMD4<Float>(pixels[offset + x]) - base)) > 2 { return false }
            }
        }
        return true
    }

    private static func layout(_ block: Block, in rows: [Row], scales: [CGFloat]) -> [Label]? {
        let text = block.translation
        guard !text.isEmpty, let height = rows.map(\.rect.height).min() else { return nil }
        let bold = height >= 40 || (rows.count == 1 && rows[0].centered)
        guard height >= 10 else { return nil }
        for scale in scales {
            let size = max(10, height * scale)
            guard let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, nil)
            else { return nil }
            let string = NSMutableAttributedString(string: text, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
            ])
            if let mention = block.mention, let range = text.range(of: mention),
               let row = rows.first(where: { $0.accent != nil }), let accent = row.accent {
                // Core Text changes the context's fill color when drawing an attributed run.
                // Set both colors explicitly so the following words keep their original ink.
                let full = NSRange(location: 0, length: string.length)
                let foreground = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
                string.removeAttribute(.init(kCTForegroundColorFromContextAttributeName as String), range: full)
                string.addAttribute(foreground, value: row.ink, range: full)
                string.addAttribute(foreground, value: accent, range: NSRange(range, in: text))
            }
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var lines: [Label] = []
            var offset = 0
            layoutRows: for row in rows {
                for area in row.textAreas {
                    let count = CTTypesetterSuggestLineBreak(typesetter, offset, area.width)
                    guard count > 0 else { break layoutRows }
                    let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
                    let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
                    guard !ink.isEmpty, ink.width <= area.width, ink.height <= area.height else { break layoutRows }
                    lines.append(Label(rect: area, ink: row.ink, centered: row.centered, line: line))
                    offset += count
                    if offset == string.length { return lines }
                }
            }
        }
        return nil
    }
}
