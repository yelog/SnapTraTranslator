import AppKit

final class ImageTranslationCopyView: NSView, NSMenuDelegate {
    private typealias CharacterBox = ImageTranslationText.CharacterBox

    private let text: NSString
    private let boxes: [CharacterBox]
    private let imageRect: CGRect
    private let statusCenter: CGPoint?
    private let pasteboard: NSPasteboard
    private var press: (point: CGPoint, box: CharacterBox)?
    private(set) var selectedRange: NSRange? {
        didSet {
            guard oldValue != selectedRange else { return }
            setAccessibilitySelectedTextRange(selectedRange ?? NSRange(location: 0, length: 0))
            needsDisplay = true
        }
    }
    private var feedback: Task<Void, Never>?
    private weak var trackingMenu: NSMenu?

    var isTrackingMenu: Bool { trackingMenu != nil }
    var focusedSelection: NSRange? {
        guard let window, window.isKeyWindow, window.firstResponder === self else { return nil }
        return selectedRange
    }

    init?(state: InPlaceImageTranslationState, layout: ImageTranslationOverlayLayout, pasteboard: NSPasteboard) {
        let frame = CGRect(origin: .zero, size: layout.panelFrame.size)
        imageRect = CGRect(
            x: layout.imageRect.minX, y: frame.height - layout.imageRect.maxY,
            width: layout.imageRect.width, height: layout.imageRect.height
        )
        statusCenter = layout.statusCenter.map { CGPoint(x: $0.x, y: frame.height - $0.y) }
        switch state {
        case .ready(let image, let translation):
            text = translation.string as NSString
            boxes = translation.positionedBoxes(imageSize: image.size, in: imageRect)
        case .text(let translation, _):
            text = translation as NSString
            boxes = []
        default:
            return nil
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        self.pasteboard = pasteboard
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityHelp(L("Drag to select text, then press ⌘C to copy."))
        setAccessibilityValue(text as String)
        addTrackingArea(NSTrackingArea(
            rect: imageRect, options: [.activeAlways, .cursorUpdate, .mouseMoved, .mouseEnteredAndExited],
            owner: self, userInfo: nil
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var needsPanelToBecomeKey: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        var span = boxes.isEmpty ? imageRect : CGRect.null
        for box in boxes {
            if !span.isNull, span.minY != box.rect.minY || span.maxY != box.rect.maxY || span.maxX < box.rect.minX {
                addCursorRect(span, cursor: .iBeam)
                span = .null
            }
            span = span.union(box.rect)
        }
        if !span.isNull { addCursorRect(span, cursor: .iBeam) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        imageRect.contains(convert(point, from: superview)) ? self : nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            feedback?.cancel()
            trackingMenu?.cancelTracking()
            press = nil
            selectedRange = nil
        }
    }

    private var fullRange: NSRange { NSRange(location: 0, length: text.length) }

    private func box(at point: CGPoint) -> CharacterBox? {
        guard imageRect.contains(point) else { return nil }
        if boxes.isEmpty { return CharacterBox(rect: imageRect, range: fullRange, block: fullRange) }
        return boxes.first { $0.rect.contains(point) }
    }

    private func updateCursor(_ event: NSEvent) {
        let overText = press != nil || box(at: convert(event.locationInWindow, from: nil)) != nil
        (overText ? NSCursor.iBeam : NSCursor.arrow).set()
    }

    override func mouseEntered(with event: NSEvent) { updateCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }
    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }

    override func mouseExited(with event: NSEvent) {
        if press == nil, NSCursor.current == .iBeam { NSCursor.arrow.set() }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        feedback?.cancel()
        feedback = nil
        let point = convert(event.locationInWindow, from: nil)
        press = box(at: point).map { (point, $0) }
        selectedRange = nil
        updateCursor(event)
        needsDisplay = true
    }

    private func selection(at point: CGPoint) -> NSRange? {
        guard let press, hypot(point.x - press.point.x, point.y - press.point.y) >= 3 else { return nil }
        if boxes.isEmpty { return fullRange }
        func distance(to rect: CGRect) -> (vertical: CGFloat, horizontal: CGFloat) {
            let vertical = max(rect.minY - point.y, point.y - rect.maxY, 0)
            let horizontal = max(rect.minX - point.x, point.x - rect.maxX, 0)
            return (vertical, horizontal)
        }
        guard let end = box(at: point) ?? boxes.min(by: { distance(to: $0.rect) < distance(to: $1.rect) })
        else { return nil }
        return text.rangeOfComposedCharacterSequences(for: NSUnionRange(press.box.range, end.range))
    }

    override func mouseDragged(with event: NSEvent) {
        selectedRange = selection(at: convert(event.locationInWindow, from: nil))
        updateCursor(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard press != nil else { return }
        selectedRange = selection(at: convert(event.locationInWindow, from: nil))
        press = nil
        updateCursor(event)
        guard selectedRange != nil, let window else { return }
        window.makeFirstResponder(self)
        window.makeKey()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let focusedSelection,
              event.type == .keyDown,
              event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "c"
        else { return super.performKeyEquivalent(with: event) }
        return copyText(in: focusedSelection)
    }

    @objc func copy(_ sender: Any?) {
        if let focusedSelection { copyText(in: focusedSelection) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard imageRect.contains(point) else { return nil }
        let menu = NSMenu()
        menu.delegate = self
        func addItem(_ title: String, range: NSRange) {
            let item = menu.addItem(withTitle: title, action: #selector(copyMenuItem), keyEquivalent: "")
            item.target = self
            item.representedObject = NSValue(range: range)
        }
        if let selectedRange, selectedRange != fullRange {
            addItem(L("Copy"), range: selectedRange)
        } else if let block = box(at: point)?.block, block != fullRange {
            addItem(L("Copy Translation"), range: block)
        }
        addItem(boxes.isEmpty ? L("Copy Translation") : L("Copy All Translations"), range: fullRange)
        return menu
    }

    func menuWillOpen(_ menu: NSMenu) { trackingMenu = menu }
    func menuDidClose(_ menu: NSMenu) { trackingMenu = nil }

    @objc private func copyMenuItem(_ item: NSMenuItem) {
        if let value = item.representedObject as? NSValue { copyText(in: value.rangeValue) }
    }

    @discardableResult
    private func copyText(in range: NSRange) -> Bool {
        guard window?.isVisible == true else { return false }
        let value = text.substring(with: range)
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        pasteboard.clearContents()
        guard pasteboard.setString(value, forType: .string) else {
            NSSound.beep()
            return false
        }
        feedback?.cancel()
        feedback = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.feedback = nil
            self.needsDisplay = true
        }
        needsDisplay = true
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let selectedRange {
            NSColor.controlAccentColor.withAlphaComponent(0.32).setFill()
            if boxes.isEmpty { imageRect.fill(using: .sourceOver) }
            for box in boxes where NSIntersectionRange(selectedRange, box.range).length > 0 {
                box.rect.fill(using: .sourceOver)
            }
        }
        guard feedback != nil else { return }
        let label = NSAttributedString(string: L("Copied"), attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ])
        let size = label.size()
        let center = statusCenter ?? CGPoint(x: imageRect.midX, y: imageRect.midY)
        let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        let badge = CGRect(origin: origin, size: size).insetBy(dx: -11, dy: -5)
        NSColor.black.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: badge, xRadius: badge.height / 2, yRadius: badge.height / 2).fill()
        label.draw(at: origin)
    }
}
