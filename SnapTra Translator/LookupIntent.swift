import CoreGraphics
import Foundation

nonisolated enum SinglePressLookupIntent: Equatable, Sendable {
    case ocrWord
    case selectedTextSentence(SelectedTextSnapshot)
}

nonisolated enum SinglePressLookupRouter {
    private static let selectionHitSlop: CGFloat = 8
    private static let maximumSelectionBoundsArea: CGFloat = 180_000
    private static let maximumSelectionBoundsHeight: CGFloat = 320

    static func resolveAccessibility(
        mouseLocation: CGPoint,
        probeResult: SelectedTextProbeResult
    ) -> SinglePressLookupResolution {
        guard case .focusedWindow(let snapshot) = probeResult else {
            return SinglePressLookupResolution(intent: .ocrWord, shouldTryClipboardFallback: false)
        }
        let rejection = selectedTextRejectionReason(mouseLocation: mouseLocation, selectionSnapshot: snapshot)
        if let snapshot, rejection == nil {
            return SinglePressLookupResolution(intent: .selectedTextSentence(snapshot), shouldTryClipboardFallback: false)
        }
        return SinglePressLookupResolution(
            intent: .ocrWord,
            shouldTryClipboardFallback: ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection(rejection)
        )
    }

    static func resolve(
        mouseLocation: CGPoint,
        isSelectedTextTranslationSupported: Bool,
        isSelectedTextTranslationEnabled: Bool,
        hasAccessibilityPermission: Bool,
        selectionSnapshot: SelectedTextSnapshot?
    ) -> SinglePressLookupIntent {
        guard isSelectedTextTranslationSupported,
              isSelectedTextTranslationEnabled,
              hasAccessibilityPermission,
              let selectionSnapshot else {
            return .ocrWord
        }

        guard selectedTextRejectionReason(
            mouseLocation: mouseLocation,
            selectionSnapshot: selectionSnapshot
        ) == nil else {
            return .ocrWord
        }

        return .selectedTextSentence(selectionSnapshot)
    }

    static func selectedTextRejectionReason(
        mouseLocation: CGPoint,
        selectionSnapshot: SelectedTextSnapshot?
    ) -> String? {
        guard let selectionSnapshot else {
            return "missingSnapshot"
        }

        guard isMeaningfulSelectedText(selectionSnapshot.text) else {
            return "nonMeaningfulText"
        }

        guard selectionSnapshot.source != .clipboard else {
            return nil
        }

        let range = selectionSnapshot.selectedRange
        let hasRange = SelectedTextProbePolicy.isKnown(range)
        if hasRange, let pointerRange = selectionSnapshot.pointerRange,
           SelectedTextProbePolicy.isKnown(pointerRange) {
            return NSIntersectionRange(range, pointerRange).length > 0 ? nil : "mouseOutsideSelection"
        }

        // Some apps expose a valid selection but no usable position. Preserve
        // selection translation in this case only after the window check.
        guard let bounds = selectionSnapshot.bounds else {
            return hasRange ? nil : "missingBounds"
        }

        guard isTrustedSelectionBounds(bounds) else {
            return hasRange ? nil : "untrustedBounds"
        }

        let hitRect = bounds.insetBy(dx: -selectionHitSlop, dy: -selectionHitSlop)
        guard hitRect.contains(mouseLocation) else {
            return "mouseOutsideSelection"
        }

        return nil
    }

    private static func isMeaningfulSelectedText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        return trimmed.unicodeScalars.contains { scalar in
            guard !CharacterSet.controlCharacters.contains(scalar) else {
                return false
            }

            switch scalar.value {
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF, 0xFFFC:
                return false
            default:
                return true
            }
        }
    }

    private static func isTrustedSelectionBounds(_ bounds: CGRect) -> Bool {
        guard !bounds.isNull,
              !bounds.isEmpty,
              bounds.origin.x.isFinite,
              bounds.origin.y.isFinite,
              bounds.width.isFinite,
              bounds.height.isFinite,
              bounds.width > 0,
              bounds.height > 0 else {
            return false
        }

        guard bounds.height <= maximumSelectionBoundsHeight else {
            return false
        }

        return bounds.width * bounds.height <= maximumSelectionBoundsArea
    }
}
