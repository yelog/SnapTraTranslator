import AppKit

enum ImageTranslationRegionHandle: CaseIterable, Hashable {
    case move
    case top
    case right
    case bottom
    case left
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    static let displayOrder: [ImageTranslationRegionHandle] = [
        .topLeft,
        .topRight,
        .bottomLeft,
        .bottomRight,
        .left,
        .right,
        .top,
        .bottom,
        .move,
    ]

    var accessibilityLabel: String {
        self == .move ? L("Move selected area") : L("Resize selected area")
    }

    var isAlwaysVisibleAtRest: Bool {
        self == .move || self == .bottom
    }

    var movesLeftEdge: Bool {
        self == .left || self == .topLeft || self == .bottomLeft
    }

    var movesRightEdge: Bool {
        self == .right || self == .topRight || self == .bottomRight
    }

    var movesTopEdge: Bool {
        self == .top || self == .topLeft || self == .topRight
    }

    var movesBottomEdge: Bool {
        self == .bottom || self == .bottomLeft || self == .bottomRight
    }

    func cursor(isDragging: Bool) -> NSCursor {
        if self == .move {
            return isDragging ? .closedHand : .openHand
        }
        return ImageTranslationRegionCursorFactory.cursor(for: self)
    }
}

enum ImageTranslationRegionGeometry {
    static let minimumSize = CGSize(width: 80, height: 24)
    static let dragThreshold: CGFloat = 3
    static let cornerHitSize: CGFloat = 18
    static let edgeHitThickness: CGFloat = 12
    static let moveHitSize = CGSize(width: 40, height: 18)

    static func dragHasStarted(_ delta: CGSize) -> Bool {
        hypot(delta.width, delta.height) >= dragThreshold
    }

    static func rectsDiffer(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 0.5) -> Bool {
        abs(lhs.minX - rhs.minX) >= tolerance
            || abs(lhs.minY - rhs.minY) >= tolerance
            || abs(lhs.width - rhs.width) >= tolerance
            || abs(lhs.height - rhs.height) >= tolerance
    }

    static func resizedRect(
        from sourceRect: CGRect,
        handle: ImageTranslationRegionHandle,
        screenDelta: CGSize,
        screenFrame: CGRect,
        minimumSize: CGSize = minimumSize
    ) -> CGRect {
        let screen = screenFrame.standardized
        let start = sourceRect.standardized
        let minimumWidth = min(minimumSize.width, screen.width)
        let minimumHeight = min(minimumSize.height, screen.height)

        if handle == .move {
            let horizontal = clampedTranslation(
                screenDelta.width,
                lower: screen.minX - start.minX,
                upper: screen.maxX - start.maxX
            )
            let vertical = clampedTranslation(
                screenDelta.height,
                lower: screen.minY - start.minY,
                upper: screen.maxY - start.maxY
            )
            return start.offsetBy(dx: horizontal, dy: vertical)
        }

        var minX = start.minX
        var maxX = start.maxX
        var minY = start.minY
        var maxY = start.maxY

        if handle.movesLeftEdge {
            let upper = max(screen.minX, start.maxX - minimumWidth)
            minX = clamp(start.minX + screenDelta.width, lower: screen.minX, upper: upper)
        } else if handle.movesRightEdge {
            let lower = min(screen.maxX, start.minX + minimumWidth)
            maxX = clamp(start.maxX + screenDelta.width, lower: lower, upper: screen.maxX)
        }

        if handle.movesBottomEdge {
            let upper = max(screen.minY, start.maxY - minimumHeight)
            minY = clamp(start.minY + screenDelta.height, lower: screen.minY, upper: upper)
        } else if handle.movesTopEdge {
            let lower = min(screen.maxY, start.minY + minimumHeight)
            maxY = clamp(start.maxY + screenDelta.height, lower: lower, upper: screen.maxY)
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func handleFrames(
        in sourceRect: CGRect,
        screenFrame: CGRect
    ) -> [ImageTranslationRegionHandle: CGRect] {
        let rect = sourceRect.standardized
        let screen = screenFrame.standardized
        guard !rect.isNull, !rect.isEmpty, !screen.isNull, !screen.isEmpty else { return [:] }

        let cornerSize = CGSize(width: cornerHitSize, height: cornerHitSize)
        let topLeft = clippedFrame(
            center: CGPoint(x: rect.minX, y: rect.maxY), size: cornerSize, within: screen
        )
        let topRight = clippedFrame(
            center: CGPoint(x: rect.maxX, y: rect.maxY), size: cornerSize, within: screen
        )
        let bottomLeft = clippedFrame(
            center: CGPoint(x: rect.minX, y: rect.minY), size: cornerSize, within: screen
        )
        let bottomRight = clippedFrame(
            center: CGPoint(x: rect.maxX, y: rect.minY), size: cornerSize, within: screen
        )

        var frames: [ImageTranslationRegionHandle: CGRect] = [
            .topLeft: topLeft,
            .topRight: topRight,
            .bottomLeft: bottomLeft,
            .bottomRight: bottomRight,
        ]

        let horizontalStart = topLeft.maxX
        let horizontalEnd = topRight.minX
        if horizontalEnd > horizontalStart {
            let width = horizontalEnd - horizontalStart
            let centerX = horizontalStart + width / 2
            let top = clippedFrame(
                center: CGPoint(x: centerX, y: rect.maxY),
                size: CGSize(width: width, height: edgeHitThickness),
                within: screen
            )
            let bottom = clippedFrame(
                center: CGPoint(x: centerX, y: rect.minY),
                size: CGSize(width: width, height: edgeHitThickness),
                within: screen
            )
            frames[.top] = top
            frames[.bottom] = bottom
        }

        let verticalStart = bottomLeft.maxY
        let verticalEnd = topLeft.minY
        if verticalEnd > verticalStart {
            let height = verticalEnd - verticalStart
            let centerY = verticalStart + height / 2
            let left = clippedFrame(
                center: CGPoint(x: rect.minX, y: centerY),
                size: CGSize(width: edgeHitThickness, height: height),
                within: screen
            )
            let right = clippedFrame(
                center: CGPoint(x: rect.maxX, y: centerY),
                size: CGSize(width: edgeHitThickness, height: height),
                within: screen
            )
            frames[.left] = left
            frames[.right] = right
        }

        frames[.move] = clippedFrame(
            center: CGPoint(x: rect.midX, y: rect.maxY),
            size: moveHitSize,
            within: screen
        )
        return frames
    }

    private static func clippedFrame(
        center: CGPoint,
        size: CGSize,
        within bounds: CGRect
    ) -> CGRect {
        let frame = CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
        return frame.intersection(bounds)
    }

    private static func clamp(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard lower <= upper else { return (lower + upper) / 2 }
        return min(max(value, lower), upper)
    }

    private static func clampedTranslation(_ value: CGFloat, lower: CGFloat, upper: CGFloat) -> CGFloat {
        guard lower <= upper else { return (lower + upper) / 2 }
        return min(max(value, lower), upper)
    }
}

final class ImageTranslationRegionHandlePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class ImageTranslationRegionHandleView: NSView {
    let handle: ImageTranslationRegionHandle

    var onHoverChanged: ((Bool) -> Void)?
    var onPressed: ((CGPoint) -> Void)?
    var onDragged: ((CGPoint) -> Void)?
    var onReleased: ((CGPoint) -> Void)?

    var isExpanded = false {
        didSet { if oldValue != isExpanded { needsDisplay = true } }
    }
    var isHighlighted = false {
        didSet { if oldValue != isHighlighted { needsDisplay = true } }
    }
    var isActive = false {
        didSet {
            guard oldValue != isActive else { return }
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }

    private var isPressed = false
    private var trackingArea: NSTrackingArea?
    private let blue = NSColor(srgbRed: 0.086, green: 0.498, blue: 0.894, alpha: 1)
    private let lightBlue = NSColor(srgbRed: 0.443, green: 0.753, blue: 1, alpha: 1)

    init(handle: ImageTranslationRegionHandle) {
        self.handle = handle
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        toolTip = handle.accessibilityLabel
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(handle.accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        bounds.contains(convert(point, from: superview)) ? self : nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        window?.invalidateCursorRects(for: self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [
                .activeAlways,
                .cursorUpdate,
                .inVisibleRect,
                .mouseEnteredAndExited,
                .mouseMoved,
            ],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        self.trackingArea = trackingArea
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: handle.cursor(isDragging: isActive))
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover()
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover()
    }

    override func mouseExited(with event: NSEvent) {
        guard !isPressed, !isActive else { return }
        onHoverChanged?(false)
    }

    override func cursorUpdate(with event: NSEvent) {
        handle.cursor(isDragging: isActive).set()
        updateHover()
    }

    override func mouseDown(with event: NSEvent) {
        guard event.buttonNumber == 0 else { return }
        isPressed = true
        onHoverChanged?(true)
        handle.cursor(isDragging: false).set()
        onPressed?(screenPoint(from: event))
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPressed else { return }
        onDragged?(screenPoint(from: event))
        handle.cursor(isDragging: isActive).set()
    }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        onReleased?(screenPoint(from: event))
        needsDisplay = true
    }

    func resetPressState() {
        guard isPressed else { return }
        isPressed = false
        needsDisplay = true
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            isPressed = false
            isActive = false
            isHighlighted = false
            isExpanded = false
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        guard handle.isAlwaysVisibleAtRest || isExpanded || isHighlighted || isActive else { return }

        let highlighted = isHighlighted || isActive
        switch handle {
        case .move:
            drawMovePill(highlighted: highlighted)
        case .bottom:
            drawBottomGrip(highlighted: highlighted)
        case .top:
            drawTopEdge(highlighted: highlighted)
        case .left, .right:
            drawVerticalEdge(highlighted: highlighted)
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            drawCornerDot(highlighted: highlighted)
        }
    }

    private func updateHover() {
        guard !isActive else { return }
        onHoverChanged?(true)
        handle.cursor(isDragging: isActive).set()
    }

    private func screenPoint(from event: NSEvent) -> CGPoint {
        guard let window else { return .zero }
        return window.convertPoint(toScreen: event.locationInWindow)
    }

    private func drawMovePill(highlighted: Bool) {
        let scale: CGFloat = highlighted ? 1.1 : 1
        let size = CGSize(width: 32 * scale, height: 14 * scale)
        let pillRect = centeredRect(size: size)
        let pill = NSBezierPath(roundedRect: pillRect, xRadius: pillRect.height / 2, yRadius: pillRect.height / 2)
        fillAndStroke(pill, highlighted: highlighted, defaultFill: blue, defaultStroke: lightBlue, lineWidth: 1)

        NSColor.white.setFill()
        let dotRadius: CGFloat = 1
        for x in [-4.5, 0.0, 4.5] {
            for y in [-2.0, 2.0] {
                let center = CGPoint(
                    x: pillRect.midX + x * scale,
                    y: pillRect.midY + y * scale
                )
                NSBezierPath(ovalIn: CGRect(
                    x: center.x - dotRadius,
                    y: center.y - dotRadius,
                    width: dotRadius * 2,
                    height: dotRadius * 2
                )).fill()
            }
        }
    }

    private func drawBottomGrip(highlighted: Bool) {
        let scale: CGFloat = highlighted ? 1.15 : 1
        let rect = centeredRect(size: CGSize(width: 24 * scale, height: 6 * scale))
        let path = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        fillAndStroke(
            path,
            highlighted: highlighted,
            defaultFill: .white,
            defaultStroke: blue,
            lineWidth: highlighted ? 1.25 : 1.1
        )
    }

    private func drawTopEdge(highlighted: Bool) {
        let width = max(0, bounds.width - 4)
        guard width > 0 else { return }
        let lineHeight: CGFloat = highlighted ? 3 : 2
        let rim = centeredRect(size: CGSize(width: width, height: lineHeight + 1.5))
        NSColor.white.withAlphaComponent(highlighted ? 0.78 : 0.56).setFill()
        NSBezierPath(roundedRect: rim, xRadius: rim.height / 2, yRadius: rim.height / 2).fill()
        let line = centeredRect(size: CGSize(width: width, height: lineHeight))
        (highlighted ? blue : blue.withAlphaComponent(0.72)).setFill()
        NSBezierPath(roundedRect: line, xRadius: line.height / 2, yRadius: line.height / 2).fill()
    }

    private func drawVerticalEdge(highlighted: Bool) {
        let width: CGFloat = highlighted ? 6 : 5
        let height = max(4, min(16, bounds.height - 2))
        let rect = centeredRect(size: CGSize(width: width, height: height))
        let path = NSBezierPath(roundedRect: rect, xRadius: width / 2, yRadius: width / 2)
        fillAndStroke(
            path,
            highlighted: highlighted,
            defaultFill: .white,
            defaultStroke: blue,
            lineWidth: 1.1
        )
    }

    private func drawCornerDot(highlighted: Bool) {
        let diameter: CGFloat = highlighted ? 10 : 8
        let rect = centeredRect(size: CGSize(width: diameter, height: diameter))
        let path = NSBezierPath(ovalIn: rect)
        fillAndStroke(
            path,
            highlighted: highlighted,
            defaultFill: .white,
            defaultStroke: blue,
            lineWidth: 1.35
        )
    }

    private func centeredRect(size: CGSize) -> CGRect {
        CGRect(
            x: bounds.midX - size.width / 2,
            y: bounds.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    private func fillAndStroke(
        _ path: NSBezierPath,
        highlighted: Bool,
        defaultFill: NSColor,
        defaultStroke: NSColor,
        lineWidth: CGFloat
    ) {
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = CGSize(width: 0, height: -1)

        NSGraphicsContext.saveGraphicsState()
        shadow.set()
        (highlighted ? blue : defaultFill).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()

        (highlighted ? NSColor.white.withAlphaComponent(0.96) : defaultStroke).setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }
}

private enum ImageTranslationRegionCursorFactory {
    private static let horizontal = makeCursor(
        start: CGPoint(x: 8, y: 16),
        end: CGPoint(x: 24, y: 16)
    )
    private static let vertical = makeCursor(
        start: CGPoint(x: 16, y: 8),
        end: CGPoint(x: 16, y: 24)
    )
    private static let topLeftBottomRight = makeCursor(
        start: CGPoint(x: 8, y: 24),
        end: CGPoint(x: 24, y: 8)
    )
    private static let topRightBottomLeft = makeCursor(
        start: CGPoint(x: 24, y: 24),
        end: CGPoint(x: 8, y: 8)
    )

    static func cursor(for handle: ImageTranslationRegionHandle) -> NSCursor {
        switch handle {
        case .left, .right:
            return horizontal
        case .top, .bottom:
            return vertical
        case .topLeft, .bottomRight:
            return topLeftBottomRight
        case .topRight, .bottomLeft:
            return topRightBottomLeft
        case .move:
            return .openHand
        }
    }

    private static func makeCursor(start: CGPoint, end: CGPoint) -> NSCursor {
        let imageSize = CGSize(width: 32, height: 32)
        let image = NSImage(size: imageSize)

        image.lockFocus()
        drawCursorPath(start: start, end: end, color: .white, lineWidth: 5.5)
        drawCursorPath(start: start, end: end, color: .black, lineWidth: 2.4)
        image.unlockFocus()

        return NSCursor(image: image, hotSpot: CGPoint(x: imageSize.width / 2, y: imageSize.height / 2))
    }

    private static func drawCursorPath(start: CGPoint, end: CGPoint, color: NSColor, lineWidth: CGFloat) {
        let path = cursorPath(start: start, end: end)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        path.lineWidth = lineWidth
        color.setStroke()
        path.stroke()
    }

    private static func cursorPath(start: CGPoint, end: CGPoint) -> NSBezierPath {
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        appendArrowhead(to: start, from: end, path: path)
        appendArrowhead(to: end, from: start, path: path)
        return path
    }

    private static func appendArrowhead(to tip: CGPoint, from body: CGPoint, path: NSBezierPath) {
        let dx = tip.x - body.x
        let dy = tip.y - body.y
        let length = hypot(dx, dy)
        guard length > 0 else { return }

        let unit = CGPoint(x: dx / length, y: dy / length)
        let normal = CGPoint(x: -unit.y, y: unit.x)
        let base = CGPoint(x: tip.x - unit.x * 7, y: tip.y - unit.y * 7)
        let first = CGPoint(x: base.x + normal.x * 4.5, y: base.y + normal.y * 4.5)
        let second = CGPoint(x: base.x - normal.x * 4.5, y: base.y - normal.y * 4.5)

        path.move(to: first)
        path.line(to: tip)
        path.line(to: second)
    }
}
