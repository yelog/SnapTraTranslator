import AppKit
import SwiftUI

struct InPlaceImageTranslationContent: Equatable {
    var state: InPlaceImageTranslationState
    var sourceRect: CGRect
}

enum InPlaceImageTranslationState: Equatable {
    case loading
    case awaitingConfirmation
    case ready(Data)
    case text(String, colors: LocalImageRenderer.TextColors? = nil)
    case failed(String)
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
            case .ready(let data):
                if let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: rect.width, height: rect.height)
                        .clipped()
                        .position(x: rect.midX, y: rect.midY)
                } else {
                    failure(L("Image translation failed"))
                }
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

@MainActor
final class InPlaceImageTranslationWindowController: NSWindowController {
    private let hostingView: NSHostingView<AnyView>
    private var sourceRect: CGRect?

    init() {
        hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.ignoresMouseEvents = true
        panel.isMovableByWindowBackground = false
        super.init(window: panel)
        CaptureExclusionRegistry.shared.register(panel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(content: InPlaceImageTranslationContent) {
        guard let window else { return }
        let rect = content.sourceRect
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) }
        let showsError = if case .failed = content.state { true } else { false }
        let layout = ImageTranslationOverlayLayout(
            sourceRect: rect, screenFrame: screen?.frame ?? rect, visibleFrame: screen?.visibleFrame ?? rect,
            showsError: showsError
        )
        sourceRect = rect
        hostingView.rootView = AnyView(InPlaceImageTranslationView(state: content.state, layout: layout))
        window.setFrame(layout.panelFrame, display: true)
        window.orderFrontRegardless()
    }

    func hide() {
        sourceRect = nil
        hostingView.rootView = AnyView(EmptyView())
        window?.orderOut(nil)
    }

    var visibleFrame: CGRect? {
        guard let window, window.isVisible else { return nil }
        // Extra transparent space around the status must not intercept outside clicks.
        return sourceRect
    }
}
