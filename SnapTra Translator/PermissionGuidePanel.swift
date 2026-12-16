#if DIRECT_DISTRIBUTION || DEBUG
import SwiftUI
import AppKit

@MainActor
final class PermissionGuidePanel: NSPanel {
    private let cards: [(view: NSView, size: CGSize)]

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(destination: PermissionGuideDestination, close: @escaping () -> Void) {
        // A narrower card can fit beside Settings on small laptop displays.
        cards = [404, 270].map { width in
            let view = GuideHostingView(rootView: PermissionGuideCard(destination: destination, close: close, width: width))
            return (view, view.fittingSize)
        }
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovable = false
        animationBehavior = .none
        CaptureExclusionRegistry.shared.register(self)
    }

    override func close() {
        CaptureExclusionRegistry.shared.unregister(self)
        super.close()
    }

    func follow(_ settingsFrame: CGRect, visibleFrames: [CGRect]) {
        for (card, size) in cards {
            guard let frame = PermissionGuideLayout.frame(
                for: settingsFrame, panelSize: size, visibleFrames: visibleFrames
            ) else { continue }
            if contentView !== card { contentView = card }
            if self.frame != frame { setFrame(frame, display: true) }
            if !isVisible { orderFrontRegardless() }
            return
        }
        if isVisible { orderOut(nil) }
    }
}

private final class GuideHostingView: NSHostingView<PermissionGuideCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct PermissionGuideCard: View {
    let destination: PermissionGuideDestination
    let close: () -> Void
    let width: CGFloat

    var body: some View {
        HStack(spacing: 12) {
            VStack(spacing: 1) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: PermissionDragSource.iconSize, height: PermissionDragSource.iconSize)
                    .accessibilityHidden(true)
                if destination != .appSelection {
                    Text(L("Drag to add"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .overlay {
                if destination != .appSelection { PermissionDragIcon() }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? L("SnapTra Translator"))
                    .font(.headline)
                Text(destination.instructions)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Close"))
            .help(L("Close"))
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(12)
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator, lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }
}

private struct PermissionDragIcon: NSViewRepresentable {
    func makeNSView(context: Context) -> PermissionDragSource {
        let view = PermissionDragSource()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.image)
        view.setAccessibilityLabel(L("SnapTra Translator"))
        view.setAccessibilityHelp(L("Drag to add"))
        return view
    }

    func updateNSView(_ nsView: PermissionDragSource, context: Context) {}
}

final class PermissionDragSource: NSView, NSDraggingSource {
    static let iconSize: CGFloat = 52
    private var mouseDownPoint: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func shouldDelayWindowOrdering(for event: NSEvent) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        NSApp.preventWindowOrdering()
        mouseDownPoint = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) >= 3 else { return }
        mouseDownPoint = nil
        let size = Self.iconSize
        let frame = CGRect(x: bounds.midX - size / 2, y: bounds.maxY - size, width: size, height: size)
        let item = Self.draggingItem(image: NSApp.applicationIconImage, frame: frame)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    static func draggingItem(image: NSImage, frame: CGRect) -> NSDraggingItem {
        // Settings needs the running .app's file URL. The image is only the preview.
        let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
        item.setDraggingFrame(frame, contents: image)
        return item
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        window?.ignoresMouseEvents = true
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // Accepting a drop is not a TCC grant. Leave that decision to the permission check.
        window?.ignoresMouseEvents = false
    }
}
#endif
