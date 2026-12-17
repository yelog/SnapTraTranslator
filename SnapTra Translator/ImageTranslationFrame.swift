import SwiftUI

/// Reserve room for the outline and status outside the captured pixels. Only
/// the panel grows. Its image stays in the original screen coordinates.
struct ImageTranslationOverlayLayout {
    let panelFrame: CGRect
    let imageRect: CGRect
    let statusCenter: CGPoint?

    init(
        sourceRect: CGRect,
        screenFrame: CGRect,
        visibleFrame: CGRect,
        showsError: Bool = false,
        reservesStatus: Bool = true
    ) {
        var panel = sourceRect.insetBy(dx: -3, dy: -3).intersection(screenFrame)
        var center: CGPoint?
        let statusWidth: CGFloat = showsError ? min(400, visibleFrame.width) : 128
        let statusHeight: CGFloat = showsError ? 64 : 40
        if reservesStatus, visibleFrame.width >= statusWidth {
            let x = min(max(sourceRect.midX, visibleFrame.minX + statusWidth / 2), visibleFrame.maxX - statusWidth / 2)
            // AppKit counts up from the bottom of the screen.
            for y in [sourceRect.maxY + statusHeight / 2, sourceRect.minY - statusHeight / 2] {
                let room = CGRect(x: x - statusWidth / 2, y: y - statusHeight / 2, width: statusWidth, height: statusHeight)
                if visibleFrame.contains(room) {
                    center = CGPoint(x: x, y: y)
                    panel = panel.union(room)
                    break
                }
            }
        }
        let frame = panel.integral
        panelFrame = frame
        imageRect = CGRect(
            x: sourceRect.minX - frame.minX, y: frame.maxY - sourceRect.maxY,
            width: sourceRect.width, height: sourceRect.height
        )
        statusCenter = center.map { CGPoint(x: $0.x - frame.minX, y: frame.maxY - $0.y) }
    }

    /// At a display edge the outline turns inward so all four sides remain visible.
    var outlineRect: CGRect {
        imageRect.insetBy(dx: -1.5, dy: -1.5)
            .intersection(CGRect(origin: .zero, size: panelFrame.size).insetBy(dx: 1.5, dy: 1.5))
    }
}

struct ImageTranslationFrame: View {
    let layout: ImageTranslationOverlayLayout
    let isLoading: Bool
    let elapsed: TimeInterval
    var reduceMotion = false
    var showsStatus = true
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                drawOutline(in: &context)
            }
            if isLoading, showsStatus, let center = layout.statusCenter {
                Label(L("Translating"), systemImage: "character.bubble")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .padding(.horizontal, 11)
                    .frame(height: 25)
                    .background(Color(red: 0.10, green: 0.14, blue: 0.20), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.75))
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .opacity(reduceMotion ? 1 : min(1, max(0, (elapsed - 0.16) / 0.1)))
                    .position(center)
            }
        }
        .frame(width: layout.panelFrame.width, height: layout.panelFrame.height)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(L(isLoading ? "Translating" : "Selected area")))
    }

    private func drawOutline(in context: inout GraphicsContext) {
        let rect = layout.outlineRect
        guard !rect.isEmpty else { return }
        let size = min(rect.width, rect.height)
        let radius = min(7, size * 0.18)
        let path = Path(roundedRect: rect, cornerRadius: radius)
        let strong = contrast == .increased
        let blue = Color(red: 0.16, green: 0.56, blue: 1)
        // A dark keyline and light rim keep the outline legible over arbitrary pixels.
        context.stroke(path, with: .color(.black.opacity(strong ? 0.72 : 0.36)), lineWidth: 3)
        context.stroke(path, with: .color(.white.opacity(strong ? 0.92 : 0.58)), lineWidth: 2)
        context.stroke(path, with: .color(blue.opacity(isLoading || strong ? 1 : 0.76)), lineWidth: isLoading || strong ? 1.5 : 1)

        // Short continuous arcs mark the corners without suggesting drag handles.
        let length = min(17, size * 0.31)
        var corners = Path()
        for x in [rect.minX, rect.maxX] {
            for y in [rect.minY, rect.maxY] {
                corners.addRect(CGRect(x: x - length, y: y - length, width: length * 2, height: length * 2))
            }
        }
        var clipped = context
        clipped.clip(to: corners)
        clipped.stroke(path, with: .color(blue), lineWidth: isLoading ? 2.5 : 2)

        guard isLoading, !reduceMotion else { return }
        // Trace the path twice so a highlight can cross the start without jumping.
        var loop = path
        loop.addPath(path)
        let half = rect.width + rect.height - (4 - .pi) * radius
        let duration = min(2.4, max(1.15, half / 520))
        let phase = CGFloat(elapsed.truncatingRemainder(dividingBy: duration) / duration)
        let trail = min(128, half * 0.36)
        let gradient = Gradient(colors: [.white, .white.opacity(0.58), .white.opacity(0.16), .clear])
        for end in [0.5 + phase / 4, 0.75 + phase / 4] {
            let segment = loop.trimmedPath(from: end - trail / (4 * half), to: end)
            guard let tip = segment.currentPoint else { continue }
            context.stroke(
                segment, with: .radialGradient(gradient, center: tip, startRadius: 0, endRadius: trail),
                style: StrokeStyle(lineWidth: 2, lineCap: .round)
            )
        }
    }
}
