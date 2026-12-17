import SwiftUI
import AppKit
import Combine

struct InPlaceImageTranslationContent: Equatable {
    var state: InPlaceImageTranslationState
    var sourceRect: CGRect
}

enum InPlaceImageTranslationState: Equatable {
    case loading
    case awaitingConfirmation
    case ready(NSImage, text: ImageTranslationText)
    case text(String, colors: LocalImageRenderer.TextColors? = nil)
    case failed(String)

    static func rendered(_ data: Data, text: ImageTranslationText) -> Self {
        guard let image = NSImage(data: data), image.isValid else { return .failed(L("Image translation failed")) }
        return .ready(image, text: text)
    }
}

struct InPlaceImageTranslationView: View {
    let state: InPlaceImageTranslationState
    let layout: ImageTranslationOverlayLayout

    var body: some View {
        let rect = layout.imageRect
        ZStack(alignment: .topLeading) {
            switch state {
            case .loading:
                InPlaceImageTranslationLoadingView(layout: layout)
            case .awaitingConfirmation:
                Color.clear
            case .ready(let image, _):
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: rect.width, height: rect.height)
                    .clipped()
                    .position(x: rect.midX, y: rect.midY)
            case .text(let text, let colors):
                // If no block fits, reflow the validated text in the selection.
                Text(verbatim: text)
                    .font(.system(size: min(16, max(10, rect.height * 0.72))))
                    .allowsTightening(true)
                    .minimumScaleFactor(0.5)
                    .padding(min(6, min(rect.width, rect.height) * 0.08))
                    .frame(width: rect.width, height: rect.height, alignment: .leading)
                    .foregroundStyle(colors.map { Color(cgColor: $0.foreground) } ?? Color.primary)
                    .background(colors.map { Color(cgColor: $0.background) } ?? Color(nsColor: .windowBackgroundColor))
                    .clipped()
                    .position(x: rect.midX, y: rect.midY)
            case .failed(let message):
                failure(message)
            }
            if state != .loading {
                ImageTranslationFrame(layout: layout, isLoading: false, elapsed: 0)
            }
        }
        .frame(width: layout.panelFrame.width, height: layout.panelFrame.height)
    }

    private func failure(_ message: String) -> some View {
        let center = layout.statusCenter ?? CGPoint(x: layout.imageRect.midX, y: layout.imageRect.midY)
        return Label(message, systemImage: "exclamationmark.circle")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(3)
            .minimumScaleFactor(0.85)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(red: 0.10, green: 0.14, blue: 0.20), in: RoundedRectangle(cornerRadius: 10))
            .frame(width: min(layout.panelFrame.width, 400))
            .position(center)
    }
}

private struct InPlaceImageTranslationLoadingView: View {
    let layout: ImageTranslationOverlayLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            ImageTranslationFrame(
                layout: layout, isLoading: true, elapsed: max(0, timeline.date.timeIntervalSince(started)),
                reduceMotion: reduceMotion
            )
        }
    }
}

private struct InPlaceImageTranslationDragOutlineView: View {
    let layout: ImageTranslationOverlayLayout
    let usesLoadingStyle: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if usesLoadingStyle {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
                ImageTranslationFrame(
                    layout: layout,
                    isLoading: true,
                    elapsed: timeline.date.timeIntervalSinceReferenceDate,
                    reduceMotion: reduceMotion,
                    showsStatus: false
                )
            }
        } else {
            ImageTranslationFrame(
                layout: layout,
                isLoading: false,
                elapsed: 0,
                showsStatus: false
            )
        }
    }
}

private final class ImageTranslationPanel: NSPanel {
    override var canBecomeKey: Bool { !ignoresMouseEvents }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class InPlaceImageTranslationWindowController: NSWindowController {
    private struct RegionInteraction {
        let handle: ImageTranslationRegionHandle
        let startRect: CGRect
        let startPoint: CGPoint
        let screenFrame: CGRect
        let visibleFrame: CGRect
        var restoreContent: InPlaceImageTranslationContent
        var currentRect: CGRect
        var hasStartedDrag: Bool
        let usesLoadingStyle: Bool
    }

    private let hostingView: NSHostingView<AnyView>
    private let pasteboard: NSPasteboard
    private var copyView: ImageTranslationCopyView?
    private var sourceRect: CGRect?
    private var currentContent: InPlaceImageTranslationContent?
    private var interaction: RegionInteraction?
    private var hoveredHandle: ImageTranslationRegionHandle?
    private var handlePanels: [ImageTranslationRegionHandle: ImageTranslationRegionHandlePanel] = [:]
    private var handleViews: [ImageTranslationRegionHandle: ImageTranslationRegionHandleView] = [:]
    private var contentRevision: UInt64 = 0
    private var cancellables = Set<AnyCancellable>()

    var onRegionInteractionBegan: (@MainActor () -> Void)?
    var onRegionInteractionEnded: (@MainActor (CGRect?) -> Void)?
    var isDraggingRegion: Bool { interaction?.hasStartedDrag == true }
    var isTrackingMenu: Bool { copyView?.isTrackingMenu == true }
    var hasFocusedSelection: Bool { copyView?.focusedSelection != nil }

    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        let panel = ImageTranslationPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hostingView.sizingOptions = []
        panel.contentView?.addSubview(hostingView)
        panel.acceptsMouseMovedEvents = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.ignoresMouseEvents = true
        panel.isMovableByWindowBackground = false
        super.init(window: panel)
        configureHandlePanels()
        CaptureExclusionRegistry.shared.register(panel)
        NotificationCenter.default.publisher(for: NSApplication.willResignActiveNotification)
            .sink { [weak self] _ in
                _ = self?.cancelActiveRegionInteraction()
            }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(content: InPlaceImageTranslationContent) {
        guard window != nil else { return }
        if let active = interaction {
            if content.sourceRect == active.startRect {
                var updated = active
                updated.restoreContent = content
                interaction = updated
                if active.hasStartedDrag {
                    currentContent = content
                    return
                }
            } else {
                let wasDragging = active.hasStartedDrag
                clearInteractionState()
                if wasDragging {
                    onRegionInteractionEnded?(nil)
                }
            }
        }

        if currentContent?.sourceRect != content.sourceRect {
            hoveredHandle = nil
        }
        currentContent = content
        contentRevision &+= 1
        render(content: content)
    }

    func hide() {
        clearInteractionState()
        currentContent = nil
        hideHandlePanels()
        removeCopyView()
        sourceRect = nil
        hostingView.rootView = AnyView(EmptyView())
        window?.orderOut(nil)
    }

    func handleWindow(for handle: ImageTranslationRegionHandle) -> NSWindow? {
        handlePanels[handle]
    }

    private func configureHandlePanels() {
        for handle in ImageTranslationRegionHandle.displayOrder {
            let panel = ImageTranslationRegionHandlePanel(
                contentRect: .zero,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.ignoresMouseEvents = true
            panel.isMovableByWindowBackground = false
            panel.becomesKeyOnlyIfNeeded = true
            panel.hidesOnDeactivate = false
            panel.acceptsMouseMovedEvents = true

            let view = ImageTranslationRegionHandleView(handle: handle)
            view.onHoverChanged = { [weak self] hovering in
                self?.handleHoverChanged(handle, hovering: hovering)
            }
            view.onPressed = { [weak self] point in
                self?.handlePressed(handle, at: point)
            }
            view.onDragged = { [weak self] point in
                self?.handleDragged(handle, at: point)
            }
            view.onReleased = { [weak self] point in
                self?.handleReleased(handle, at: point)
            }
            panel.contentView = view
            handlePanels[handle] = panel
            handleViews[handle] = view
            CaptureExclusionRegistry.shared.register(panel)
        }
    }

    private func render(content: InPlaceImageTranslationContent) {
        guard let window else { return }
        removeCopyView()
        let rect = content.sourceRect
        let context = screenContext(for: rect)
        let showsError = if case .failed = content.state { true } else { false }
        let layout = ImageTranslationOverlayLayout(
            sourceRect: rect,
            screenFrame: context.screenFrame,
            visibleFrame: context.visibleFrame,
            showsError: showsError
        )
        sourceRect = rect
        hostingView.rootView = AnyView(InPlaceImageTranslationView(state: content.state, layout: layout))
        window.setFrame(layout.panelFrame, display: false)
        hostingView.frame = CGRect(origin: .zero, size: layout.panelFrame.size)
        if let view = ImageTranslationCopyView(state: content.state, layout: layout, pasteboard: pasteboard) {
            window.contentView?.addSubview(view)
            copyView = view
            window.ignoresMouseEvents = false
        }
        window.orderFrontRegardless()
        updateHandleWindows(for: rect, screenFrame: context.screenFrame, isVisible: true)
        updateHandleAppearance()
    }

    private func screenContext(for rect: CGRect) -> (screenFrame: CGRect, visibleFrame: CGRect) {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.first { $0.frame.intersects(rect) }
        return (screen?.frame ?? rect, screen?.visibleFrame ?? rect)
    }

    private func updateHandleWindows(
        for rect: CGRect,
        screenFrame: CGRect,
        isVisible: Bool,
        onlyHandle: ImageTranslationRegionHandle? = nil
    ) {
        let frames = ImageTranslationRegionGeometry.handleFrames(in: rect, screenFrame: screenFrame)
        for handle in ImageTranslationRegionHandle.displayOrder {
            guard let panel = handlePanels[handle], let view = handleViews[handle] else { continue }
            let shouldShow = isVisible && (onlyHandle == nil || onlyHandle == handle)
            guard shouldShow, let frame = frames[handle], !frame.isEmpty else {
                panel.ignoresMouseEvents = true
                panel.orderOut(nil)
                continue
            }
            panel.setFrame(frame, display: false)
            view.frame = CGRect(origin: .zero, size: frame.size)
            panel.ignoresMouseEvents = false
            panel.orderFrontRegardless()
            CaptureExclusionRegistry.shared.register(panel)
            view.needsDisplay = true
        }
    }

    private func hideHandlePanels() {
        for panel in handlePanels.values {
            panel.ignoresMouseEvents = true
            panel.orderOut(nil)
        }
    }

    private func updateHandleAppearance() {
        let isDragging = interaction?.hasStartedDrag == true
        let activeHandle = interaction?.handle
        let isExpanded = hoveredHandle != nil || isDragging
        for (handle, view) in handleViews {
            view.isExpanded = isExpanded
            view.isHighlighted = hoveredHandle == handle || activeHandle == handle
            view.isActive = isDragging && activeHandle == handle
        }
    }

    private func handleHoverChanged(_ handle: ImageTranslationRegionHandle, hovering: Bool) {
        guard interaction?.hasStartedDrag != true else { return }
        if hovering {
            hoveredHandle = handle
        } else if hoveredHandle == handle {
            hoveredHandle = nil
        }
        updateHandleAppearance()
    }

    private func handlePressed(_ handle: ImageTranslationRegionHandle, at point: CGPoint) {
        guard interaction == nil, let content = currentContent else { return }
        let context = screenContext(for: content.sourceRect)
        interaction = RegionInteraction(
            handle: handle,
            startRect: content.sourceRect,
            startPoint: point,
            screenFrame: context.screenFrame,
            visibleFrame: context.visibleFrame,
            restoreContent: content,
            currentRect: content.sourceRect,
            hasStartedDrag: false,
            usesLoadingStyle: content.state == .loading
        )
        hoveredHandle = handle
        updateHandleAppearance()
    }

    private func handleDragged(_ handle: ImageTranslationRegionHandle, at point: CGPoint) {
        guard var active = interaction, active.handle == handle else { return }
        let delta = CGSize(width: point.x - active.startPoint.x, height: point.y - active.startPoint.y)
        let startedDrag = !active.hasStartedDrag
        if startedDrag {
            guard ImageTranslationRegionGeometry.dragHasStarted(delta) else { return }
            active.hasStartedDrag = true
        }
        let nextRect = ImageTranslationRegionGeometry.resizedRect(
            from: active.startRect,
            handle: handle,
            screenDelta: delta,
            screenFrame: active.screenFrame
        )
        guard startedDrag || ImageTranslationRegionGeometry.rectsDiffer(nextRect, active.currentRect, tolerance: 0.01) else {
            return
        }
        active.currentRect = nextRect
        interaction = active
        hoveredHandle = handle
        if startedDrag {
            beginDragVisuals()
        } else {
            updateDragVisuals()
        }
    }

    private func handleReleased(_ handle: ImageTranslationRegionHandle, at point: CGPoint) {
        guard var active = interaction, active.handle == handle else { return }
        let delta = CGSize(width: point.x - active.startPoint.x, height: point.y - active.startPoint.y)
        if !active.hasStartedDrag {
            guard ImageTranslationRegionGeometry.dragHasStarted(delta) else {
                interaction = nil
                updateHandleAppearance()
                return
            }
            active.hasStartedDrag = true
            active.currentRect = ImageTranslationRegionGeometry.resizedRect(
                from: active.startRect,
                handle: handle,
                screenDelta: delta,
                screenFrame: active.screenFrame
            )
            interaction = active
            beginDragVisuals()
            updateDragVisuals()
        } else {
            active.currentRect = ImageTranslationRegionGeometry.resizedRect(
                from: active.startRect,
                handle: handle,
                screenDelta: delta,
                screenFrame: active.screenFrame
            )
            interaction = active
        }

        guard let finished = interaction, finished.hasStartedDrag else { return }
        if !ImageTranslationRegionGeometry.rectsDiffer(finished.currentRect, finished.startRect) {
            cancelActiveRegionInteraction()
            return
        }

        let revision = contentRevision
        let finalRect = finished.currentRect
        clearInteractionState()
        updateDragMainWindow(
            for: finalRect,
            screenFrame: finished.screenFrame,
            visibleFrame: finished.visibleFrame,
            usesLoadingStyle: finished.usesLoadingStyle
        )
        hideHandlePanels()
        onRegionInteractionEnded?(finalRect)
        if contentRevision == revision {
            currentContent = finished.restoreContent
            render(content: finished.restoreContent)
        }
    }

    private func beginDragVisuals() {
        guard let active = interaction, active.hasStartedDrag else { return }
        removeCopyView()
        hoveredHandle = active.handle
        updateHandleAppearance()
        updateDragMainWindow(
            for: active.currentRect,
            screenFrame: active.screenFrame,
            visibleFrame: active.visibleFrame,
            usesLoadingStyle: active.usesLoadingStyle
        )
        updateHandleWindows(
            for: active.currentRect,
            screenFrame: active.screenFrame,
            isVisible: true,
            onlyHandle: active.handle
        )
        onRegionInteractionBegan?()
    }

    private func updateDragVisuals() {
        guard let active = interaction, active.hasStartedDrag else { return }
        updateDragMainWindow(
            for: active.currentRect,
            screenFrame: active.screenFrame,
            visibleFrame: active.visibleFrame,
            usesLoadingStyle: active.usesLoadingStyle
        )
        updateHandleWindows(
            for: active.currentRect,
            screenFrame: active.screenFrame,
            isVisible: true,
            onlyHandle: active.handle
        )
    }

    private func updateDragMainWindow(
        for rect: CGRect,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        usesLoadingStyle: Bool
    ) {
        guard let window else { return }
        let layout = ImageTranslationOverlayLayout(
            sourceRect: rect,
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            showsError: false,
            reservesStatus: false
        )
        hostingView.rootView = AnyView(
            InPlaceImageTranslationDragOutlineView(layout: layout, usesLoadingStyle: usesLoadingStyle)
        )
        window.setFrame(layout.panelFrame, display: true)
        hostingView.frame = CGRect(origin: .zero, size: layout.panelFrame.size)
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
    }

    @discardableResult
    func cancelActiveRegionInteraction() -> Bool {
        cancelActiveRegionInteraction(notify: true)
    }

    @discardableResult
    private func cancelActiveRegionInteraction(notify: Bool) -> Bool {
        guard let active = interaction else { return false }
        clearInteractionState()
        guard active.hasStartedDrag else { return true }
        currentContent = active.restoreContent
        render(content: active.restoreContent)
        if notify {
            onRegionInteractionEnded?(nil)
        }
        return true
    }

    private func removeCopyView() {
        if window?.isKeyWindow == true { window?.orderOut(nil) }
        window?.ignoresMouseEvents = true
        copyView?.removeFromSuperview()
        copyView = nil
    }

    private func clearInteractionState() {
        interaction = nil
        hoveredHandle = nil
        for view in handleViews.values {
            view.resetPressState()
        }
        updateHandleAppearance()
    }

    var interactiveFrame: CGRect? {
        guard let window, window.isVisible, let sourceRect else { return nil }
        let screenFrame = screenContext(for: sourceRect).screenFrame
        let frames = ImageTranslationRegionGeometry.handleFrames(
            in: sourceRect,
            screenFrame: screenFrame
        ).values
        return frames.reduce(sourceRect) { $0.union($1) }
    }

    var visibleFrame: CGRect? {
        guard let window, window.isVisible else { return nil }
        // Extra transparent space around the status must not intercept outside clicks.
        return sourceRect
    }
}
