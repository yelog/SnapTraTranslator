#if DIRECT_DISTRIBUTION || DEBUG
import CoreGraphics

nonisolated enum PermissionGuideLayout {
    static func frame(for settingsFrame: CGRect, panelSize: CGSize, visibleFrames: [CGRect]) -> CGRect? {
        guard !settingsFrame.isEmpty, !settingsFrame.isInfinite,
              panelSize.width > 0, panelSize.height > 0 else { return nil }

        func overlapArea(_ screen: CGRect) -> CGFloat {
            let overlap = screen.intersection(settingsFrame)
            return overlap.width * overlap.height
        }

        // Keep the guide on a display showing Settings, preferring the largest visible portion.
        let screens = visibleFrames
            .filter { !$0.isInfinite && overlapArea($0) > 0 }
            .sorted { overlapArea($0) > overlapArea($1) }

        let gap: CGFloat = 8
        for screen in screens {
            guard panelSize.width <= screen.width, panelSize.height <= screen.height else { continue }
            let x = min(max(settingsFrame.midX - panelSize.width / 2, screen.minX), screen.maxX - panelSize.width)
            let y = min(max(settingsFrame.midY - panelSize.height / 2, screen.minY), screen.maxY - panelSize.height)
            let origins = [
                CGPoint(x: x, y: settingsFrame.minY - gap - panelSize.height),
                CGPoint(x: settingsFrame.maxX + gap, y: y),
                CGPoint(x: settingsFrame.minX - gap - panelSize.width, y: y),
                CGPoint(x: x, y: settingsFrame.maxY + gap),
            ]
            for origin in origins {
                let frame = CGRect(origin: origin, size: panelSize)
                if screen.contains(frame) { return frame }
            }
        }
        return nil
    }
}
#endif
