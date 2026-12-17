import AppKit
import SwiftUI

private final class InPlaceTranslationPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

struct InPlaceTranslationContent: Equatable {
    var originalText: String
    var translationState: InPlaceTranslationState
    var sourceRect: CGRect
    var sourceLineRects: [CGRect]
    var bodyFontSize: CGFloat
    var style: InPlaceTranslationStyle
}

enum InPlaceTranslationState: Equatable {
    case loading
    case ready(String)
    case failed(String)
}

enum InPlaceTranslationPresentationPolicy {
    static func shouldShowWindow(
        for state: InPlaceTranslationState,
        selectionMode: DoubleTapSentenceTranslationMode?
    ) -> Bool {
        switch state {
        case .loading:
            return selectionMode == .manualRegion
        case .ready, .failed:
            return true
        }
    }
}

struct InPlaceTranslationStyle: Equatable {
    var backgroundColor: NSColor
    var foregroundColor: NSColor
    var borderColor: NSColor
}

enum InPlaceTranslationStyleResolver {
    private static let defaultStyle = InPlaceTranslationStyle(
        backgroundColor: .windowBackgroundColor,
        foregroundColor: .labelColor,
        borderColor: NSColor(calibratedWhite: 0.68, alpha: 1)
    )

    static func resolve(
        captureImage: CGImage?,
        captureRect: CGRect,
        sourceRect: CGRect,
        sourceLineRects: [CGRect]
    ) -> InPlaceTranslationStyle {
        guard let image = captureImage,
              captureRect.width > 0, captureRect.height > 0 else {
            return defaultStyle
        }

        let normalizedX = (sourceRect.minX - captureRect.minX) / captureRect.width
        let normalizedY = (sourceRect.minY - captureRect.minY) / captureRect.height
        let normalizedW = sourceRect.width / captureRect.width
        let normalizedH = sourceRect.height / captureRect.height

        let pixelX = Int(normalizedX * CGFloat(image.width))
        let pixelY = Int(normalizedY * CGFloat(image.height))
        let pixelW = max(1, Int(normalizedW * CGFloat(image.width)))
        let pixelH = max(1, Int(normalizedH * CGFloat(image.height)))

        let clampedX = max(0, min(pixelX, image.width - 1))
        let clampedY = max(0, min(pixelY, image.height - 1))
        let clampedW = max(1, min(pixelW, image.width - clampedX))
        let clampedH = max(1, min(pixelH, image.height - clampedY))

        guard let averageColor = Self.averageColor(
            in: CGRect(x: clampedX, y: clampedY, width: clampedW, height: clampedH),
            image: image
        ) else {
            return defaultStyle
        }

        let luminance = Self.relativeLuminance(for: averageColor)
        let foregroundColor: NSColor = luminance > 0.5
            ? NSColor(calibratedWhite: 0.08, alpha: 1)
            : NSColor(calibratedWhite: 0.96, alpha: 1)

        let backgroundColor: NSColor = luminance > 0.5
            ? NSColor(calibratedWhite: 0.98, alpha: 1)
            : NSColor(calibratedWhite: 0.08, alpha: 1)
        let borderColor: NSColor = luminance > 0.5
            ? NSColor(calibratedWhite: 0.68, alpha: 1)
            : NSColor(calibratedWhite: 0.34, alpha: 1)

        return InPlaceTranslationStyle(
            backgroundColor: backgroundColor,
            foregroundColor: foregroundColor,
            borderColor: borderColor
        )
    }

    private static func averageColor(in pixelRect: CGRect, image: CGImage) -> NSColor? {
        let sampleW = min(16, Int(pixelRect.width))
        let sampleH = min(16, Int(pixelRect.height))
        guard sampleW > 0, sampleH > 0 else { return nil }

        guard let context = CGContext(
            data: nil,
            width: sampleW,
            height: sampleH,
            bitsPerComponent: 8,
            bytesPerRow: sampleW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: sampleW, height: sampleH))

        guard let data = context.data else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: sampleW * sampleH * 4)

        var totalR: Double = 0
        var totalG: Double = 0
        var totalB: Double = 0
        let count = Double(sampleW * sampleH)

        for row in 0..<sampleH {
            for col in 0..<sampleW {
                let offset = (row * sampleW + col) * 4
                totalR += Double(pixels[offset]) / 255.0
                totalG += Double(pixels[offset + 1]) / 255.0
                totalB += Double(pixels[offset + 2]) / 255.0
            }
        }

        return NSColor(
            calibratedRed: CGFloat(totalR / count),
            green: CGFloat(totalG / count),
            blue: CGFloat(totalB / count),
            alpha: 1
        )
    }

    private static func relativeLuminance(for color: NSColor) -> CGFloat {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
    }
}

struct InPlaceTranslationTextFrame: Equatable {
    var origin: CGPoint
    var size: CGSize
}

struct InPlaceTranslationLayoutResult: Equatable {
    let fontSize: CGFloat
    let padding: CGFloat
    let cornerRadius: CGFloat
    let textFrame: InPlaceTranslationTextFrame
}

enum InPlaceTranslationLayout {
    static func resolve(
        sourceRect: CGRect,
        preferredFontSize: CGFloat,
        translatedText: String
    ) -> InPlaceTranslationLayoutResult {
        resolve(
            sourceRect: sourceRect,
            sourceLineRects: [],
            preferredFontSize: preferredFontSize,
            translatedText: translatedText
        )
    }

    static func resolve(
        sourceRect: CGRect,
        sourceLineRects: [CGRect],
        preferredFontSize: CGFloat,
        translatedText: String
    ) -> InPlaceTranslationLayoutResult {
        let width = max(sourceRect.width, 1)
        let height = max(sourceRect.height, 1)
        let area = max(width * height, 1)
        let padding: CGFloat = height < 32 ? 4 : 8
        let cornerRadius: CGFloat = height < 32 ? 4 : 7

        let lengthPenalty: CGFloat
        if translatedText.count > 120 {
            lengthPenalty = 0.78
        } else if translatedText.count > 60 {
            lengthPenalty = 0.88
        } else {
            lengthPenalty = 1
        }

        let sizeByHeight = max(10, min(preferredFontSize, height * 0.48))
        let sizeByArea = area < 8_000 ? min(sizeByHeight, 13) : sizeByHeight
        let fontSize = max(10, min(22, sizeByArea * lengthPenalty))

        let lineInset = max(2, min(6, height * 0.06))
        let localLines = sourceLineRects
            .map { CGRect(x: $0.minX - sourceRect.minX, y: $0.minY - sourceRect.minY, width: $0.width, height: $0.height) }
            .filter { $0.width > 1 && $0.height > 1 }
        let anchor = localLines.sorted { $0.minY < $1.minY }.first

        let maxTextWidth = max(20, width - 2 * lineInset)
        let maxTextHeight = max(16, height - 2 * lineInset)
        let clampedX = max(lineInset, min((anchor?.minX ?? 0) + lineInset, width - lineInset - maxTextWidth / 2))
        let clampedY = max(lineInset, min((anchor?.minY ?? 0) + lineInset, height - lineInset - maxTextHeight / 2))
        let textWidth = max(20, width - clampedX - lineInset)
        let textHeight = max(16, height - clampedY - lineInset)

        return InPlaceTranslationLayoutResult(
            fontSize: fontSize,
            padding: padding,
            cornerRadius: cornerRadius,
            textFrame: InPlaceTranslationTextFrame(
                origin: CGPoint(x: clampedX, y: clampedY),
                size: CGSize(width: textWidth, height: textHeight)
            )
        )
    }
}

struct InPlaceTranslationView: View {
    let content: InPlaceTranslationContent

    private var displayText: String {
        switch content.translationState {
        case .loading:
            return L("Translating")
        case .ready(let text):
            return text
        case .failed(let message):
            return L(message)
        }
    }

    private var layout: InPlaceTranslationLayoutResult {
        InPlaceTranslationLayout.resolve(
            sourceRect: content.sourceRect,
            sourceLineRects: content.sourceLineRects,
            preferredFontSize: content.bodyFontSize,
            translatedText: displayText
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                .fill(Color(nsColor: content.style.backgroundColor))
                .overlay(
                    RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: content.style.borderColor).opacity(0.55), lineWidth: 0.75)
                )
                .shadow(color: .black.opacity(0.10), radius: 2, x: 0, y: 1)

            InPlaceSelectableTextView(
                text: displayText,
                font: .systemFont(ofSize: layout.fontSize, weight: .semibold),
                textColor: content.style.foregroundColor
            )
            .frame(
                width: layout.textFrame.size.width,
                height: layout.textFrame.size.height,
                alignment: .topLeading
            )
            .position(
                x: layout.textFrame.origin.x + layout.textFrame.size.width / 2,
                y: layout.textFrame.origin.y + layout.textFrame.size.height / 2
            )
        }
    }
}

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

private struct InPlaceTranslationProgressView: View {
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .padding(2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .accessibilityLabel(Text("Translating"))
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

// MARK: - Selectable Text View

private struct InPlaceSelectableTextView: NSViewRepresentable {
    let text: String
    let font: NSFont
    let textColor: NSColor

    func makeNSView(context: Context) -> NSTextView {
        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.focusRingType = .none
        textView.textContainerInset = .zero
        textView.autoresizingMask = [.width, .height]
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.lineBreakMode = .byWordWrapping
        applyContent(textView)
        return textView
    }

    func updateNSView(_ textView: NSTextView, context: Context) {
        applyContent(textView)
    }

    private func applyContent(_ textView: NSTextView) {
        textView.textStorage?.setAttributedString(
            NSAttributedString(
                string: text,
                attributes: [.font: font, .foregroundColor: textColor]
            )
        )
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

@MainActor
final class InPlaceTranslationWindowController: NSWindowController {
    private let hostingView: NSHostingView<AnyView>

    init() {
        hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        let panel = InPlaceTranslationPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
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

    func show(content: InPlaceTranslationContent, selectionMode: DoubleTapSentenceTranslationMode?) {
        guard let window else { return }
        guard InPlaceTranslationPresentationPolicy.shouldShowWindow(
            for: content.translationState,
            selectionMode: selectionMode
        ) else {
            hide()
            return
        }

        if content.translationState == .loading {
            hostingView.rootView = AnyView(InPlaceTranslationProgressView())
        } else {
            hostingView.rootView = AnyView(InPlaceTranslationView(content: content))
        }
        window.setFrame(content.sourceRect, display: true)
        window.orderFrontRegardless()
        if case .ready = content.translationState {
            setInteractive(true)
        } else {
            setInteractive(false)
        }
    }

    func hide() {
        setInteractive(false)
        hostingView.rootView = AnyView(EmptyView())
        window?.orderOut(nil)
    }

    func setInteractive(_ interactive: Bool) {
        guard let window else { return }
        window.ignoresMouseEvents = !interactive
        if interactive {
            window.makeKey()
        }
    }

    var visibleFrame: CGRect? {
        guard let window, window.isVisible else { return nil }
        return window.frame
    }
}

@MainActor
final class InPlaceImageTranslationWindowController: NSWindowController {
    private let hostingView: NSHostingView<AnyView>
    private var sourceRect: CGRect?

    init() {
        hostingView = NSHostingView(rootView: AnyView(EmptyView()))
        let panel = InPlaceTranslationPanel(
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
