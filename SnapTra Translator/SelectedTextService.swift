import AppKit
import ApplicationServices
import Dispatch
import Foundation

nonisolated enum SelectedTextSnapshotSource: Equatable, Sendable {
    case accessibility
    case clipboard
}

nonisolated struct SelectedTextSnapshot: Equatable, Sendable {
    let text: String
    let rawText: String
    let selectedRange: NSRange
    let pointerRange: NSRange?
    let bounds: CGRect?
    let sourceAppIdentifier: String?
    let sourceProcessIdentifier: pid_t?
    let source: SelectedTextSnapshotSource
    var replacementContextID: UUID?

    init(
        text: String,
        selectedRange: NSRange,
        bounds: CGRect?,
        sourceAppIdentifier: String?,
        source: SelectedTextSnapshotSource = .accessibility,
        rawText: String? = nil,
        sourceProcessIdentifier: pid_t? = nil,
        pointerRange: NSRange? = nil
    ) {
        self.text = text
        self.rawText = rawText ?? text
        self.selectedRange = selectedRange
        self.pointerRange = pointerRange
        self.bounds = bounds
        self.sourceAppIdentifier = sourceAppIdentifier
        self.sourceProcessIdentifier = sourceProcessIdentifier
        self.source = source
    }
}

nonisolated enum ClipboardFallbackPolicy {
    static func shouldReadCopiedText(
        originalChangeCount: Int,
        currentChangeCount: Int
    ) -> Bool {
        currentChangeCount != originalChangeCount
    }

    static func shouldTryAfterAccessibilityRejection(_ reason: String?) -> Bool {
        switch reason {
        case "missingSnapshot", "missingBounds", "untrustedBounds":
            return true
        default:
            return false
        }
    }
}

@MainActor
enum ClipboardSelectionOperationGate {
    private static var isActive = false

    static func acquire() -> Bool {
        guard !isActive else { return false }
        isActive = true
        return true
    }

    static func release() {
        isActive = false
    }
}

nonisolated final class SelectedTextService: @unchecked Sendable {
    private let probeExecutor: SelectedTextProbeExecutor
    private let diagnostics: SelectedTextDiagnostics
    private let probeObserver: @Sendable (SelectedTextProbeObservation) -> Void
    private let replacementEnabled: Bool
    private var replacementContexts: [UUID: ReplacementContext] = [:]

    private struct ReplacementContext {
        let application: AXUIElement
        let window: AXUIElement
        let element: AXUIElement
        let processIdentifier: pid_t
        let range: NSRange
        let rawText: String
    }

    init(
        probeExecutor: SelectedTextProbeExecutor = .shared,
        diagnostics: SelectedTextDiagnostics = .system,
        replacementEnabled: Bool = false,
        probeObserver: @escaping @Sendable (SelectedTextProbeObservation) -> Void = { _ in }
    ) {
        self.probeExecutor = probeExecutor
        self.diagnostics = diagnostics
        self.replacementEnabled = replacementEnabled
        self.probeObserver = probeObserver
    }

    @MainActor
    func probeSelection(request: SelectedTextProbeRequest) async -> SelectedTextProbeResult {
        guard request.hasCurrentSourceWindow else { return .unverifiedWindow }
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let result: SelectedTextProbeResult

        do {
            result = try await probeExecutor.execute(onDiscardedResult: { [self] result in
                if let contextID = result.snapshot?.replacementContextID {
                    replacementContexts.removeValue(forKey: contextID)
                }
            }) { [self] cancellation in
                axSelection(request: request, cancellation: cancellation)
            }
        } catch {
            return .unverifiedWindow
        }

        guard !Task.isCancelled, request.hasCurrentSourceWindow else {
            if let contextID = result.snapshot?.replacementContextID {
                // Cleanup must finish even when the caller was cancelled by a display change.
                await Task { [self] in await releaseReplacementContext(contextID) }.value
            }
            return .unverifiedWindow
        }

        let endedAt = DispatchTime.now().uptimeNanoseconds
        return SelectedTextProbeSoftBudget.observe(
            result,
            durationNanoseconds: endedAt >= startedAt ? endedAt - startedAt : 0,
            observer: probeObserver
        )
    }

    @MainActor
    func hoveredTextSelection(request: SelectedTextProbeRequest) async -> HoveredTextSelection? {
        guard let processIdentifier = request.frontmostApplicationProcessIdentifier,
              processIdentifier != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier,
              request.hasCurrentScreenConfiguration else { return nil }

        let selection = try? await probeExecutor.execute { [self] cancellation -> HoveredTextSelection? in
            guard let hit = focusedWindowHit(request: request, cancellation: cancellation) else {
                return nil
            }
            let hoveredElement = hit.hoveredElement
            try cancellation.checkCancellation()
            configureMessagingTimeout(for: hoveredElement, timeout: 0.1)

            let attributes = [kAXRoleAttribute, kAXValueAttribute, kAXPositionAttribute, kAXSizeAttribute] as CFArray
            var rawValues: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(hoveredElement, attributes, [], &rawValues) == .success,
                  let values = rawValues as? [AnyObject], values.count == 4,
                  values[0] as? String == kAXStaticTextRole,
                  let rawText = values[1] as? String,
                  CFGetTypeID(values[2]) == AXValueGetTypeID(),
                  CFGetTypeID(values[3]) == AXValueGetTypeID() else { return nil }
            let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.unicodeScalars.contains(where: CharacterSet.letters.contains) else {
                return nil
            }

            var position = CGPoint.zero
            var size = CGSize.zero
            guard AXValueGetValue(unsafeBitCast(values[2], to: AXValue.self), .cgPoint, &position),
                  AXValueGetValue(unsafeBitCast(values[3], to: AXValue.self), .cgSize, &size),
                  [position.x, position.y, size.width, size.height].allSatisfy(\.isFinite),
                  size.width > 0, size.height > 0 else { return nil }

            let bounds = request.normalizedScreenRect(CGRect(origin: position, size: size))
            guard bounds.contains(request.mouseLocation) else { return nil }
            try cancellation.checkCancellation()
            let paragraph = try hoveredParagraph(
                in: hoveredElement,
                rawText: rawText,
                elementBounds: bounds,
                request: request,
                cancellation: cancellation
            )
            debugLog(
                "hovered static text fallback positioned=\(paragraph != nil) lineCount=\(paragraph?.lines.count ?? 0)"
            )
            return HoveredTextSelection(text: text, bounds: bounds, paragraph: paragraph)
        }

        guard !Task.isCancelled, request.hasCurrentScreenConfiguration,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == processIdentifier else { return nil }
        return selection
    }

    private func hoveredParagraph(
        in element: AXUIElement,
        rawText: String,
        elementBounds: CGRect,
        request: SelectedTextProbeRequest,
        cancellation: SelectedTextProbeCancellation
    ) throws -> HoveredTextParagraph? {
        let utf16Count = rawText.utf16.count
        guard let pointerRange = range(at: request.accessibilityPoint, in: element),
              HoveredTextParagraphResolver.isKnown(pointerRange, utf16Count: utf16Count),
              let pointerRangeValue = rangeValue(for: pointerRange),
              let rawPointerBounds = bounds(for: pointerRangeValue, in: element),
              let pointerBounds = normalizedUsableBounds(rawPointerBounds, request: request),
              let reportedLine = lineNumber(at: pointerRange.location, in: element) else { return nil }

        try cancellation.checkCancellation()
        var lineNumbers: [Int] = []
        for candidate in [reportedLine, reportedLine + 1, reportedLine - 1]
        where candidate >= 0 && !lineNumbers.contains(candidate) {
            lineNumbers.append(candidate)
        }

        var hoveredLine: (number: Int, range: NSRange)?
        for lineNumber in lineNumbers {
            try cancellation.checkCancellation()
            guard let range = lineRange(for: lineNumber, in: element),
                  HoveredTextParagraphResolver.isKnown(range, utf16Count: utf16Count),
                  range.location <= pointerRange.location,
                  NSMaxRange(pointerRange) <= NSMaxRange(range) else { continue }
            hoveredLine = (lineNumber, range)
            break
        }
        guard let hoveredLine,
              let hoveredBounds = lineBounds(
                  for: hoveredLine.range,
                  in: element,
                  request: request
              ) else { return nil }

        let maximumNeighborLines = 4
        var lines = [HoveredTextParagraphResolver.VisualLine(
            range: hoveredLine.range,
            bounds: hoveredBounds
        )]

        var topRange = hoveredLine.range
        for offset in 1...maximumNeighborLines {
            try cancellation.checkCancellation()
            let number = hoveredLine.number - offset
            guard number >= 0,
                  let range = lineRange(for: number, in: element),
                  HoveredTextParagraphResolver.isKnown(range, utf16Count: utf16Count),
                  NSMaxRange(range) <= topRange.location,
                  HoveredTextParagraphResolver.areAdjacentLineRanges(range, topRange, in: rawText),
                  let bounds = lineBounds(for: range, in: element, request: request) else { break }
            lines.append(.init(range: range, bounds: bounds))
            topRange = range
        }

        var bottomRange = hoveredLine.range
        for offset in 1...maximumNeighborLines {
            try cancellation.checkCancellation()
            let number = hoveredLine.number + offset
            guard let range = lineRange(for: number, in: element),
                  HoveredTextParagraphResolver.isKnown(range, utf16Count: utf16Count),
                  NSMaxRange(bottomRange) <= range.location,
                  HoveredTextParagraphResolver.areAdjacentLineRanges(bottomRange, range, in: rawText),
                  let bounds = lineBounds(for: range, in: element, request: request) else { break }
            lines.append(.init(range: range, bounds: bounds))
            bottomRange = range
        }

        return HoveredTextParagraphResolver.resolvedParagraph(
            rawText: rawText,
            elementBounds: elementBounds,
            mouseLocation: request.mouseLocation,
            pointerRange: pointerRange,
            pointerBounds: pointerBounds,
            visualLines: lines
        )
    }

    private func normalizedUsableBounds(
        _ axRect: CGRect,
        request: SelectedTextProbeRequest
    ) -> CGRect? {
        guard HoveredTextParagraphResolver.isFinitePositive(axRect) else { return nil }
        let bounds = request.normalizedScreenRect(axRect)
        return HoveredTextParagraphResolver.isFinitePositive(bounds) ? bounds : nil
    }

    private func lineBounds(
        for range: NSRange,
        in element: AXUIElement,
        request: SelectedTextProbeRequest
    ) -> CGRect? {
        guard let value = rangeValue(for: range),
              let rawBounds = bounds(for: value, in: element) else { return nil }
        return normalizedUsableBounds(rawBounds, request: request)
    }

    private func rangeValue(for range: NSRange) -> AXValue? {
        var cfRange = CFRange(location: range.location, length: range.length)
        return AXValueCreate(.cfRange, &cfRange)
    }

    private func lineNumber(at characterIndex: Int, in element: AXUIElement) -> Int? {
        let parameter = NSNumber(value: characterIndex)
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXLineForIndexParameterizedAttribute as CFString,
            parameter as CFTypeRef,
            &value
        ) == .success, let value, CFGetTypeID(value) == CFNumberGetTypeID() else { return nil }

        let number = unsafeBitCast(value, to: CFNumber.self)
        var line: Int64 = 0
        guard CFNumberGetValue(number, .longLongType, &line),
              line >= 0, line <= Int64(Int.max) else { return nil }
        return Int(line)
    }

    private func lineRange(for lineNumber: Int, in element: AXUIElement) -> NSRange? {
        let parameter = NSNumber(value: lineNumber)
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXRangeForLineParameterizedAttribute as CFString,
            parameter as CFTypeRef,
            &value
        ) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }

        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range),
              range.location >= 0, range.length > 0,
              let location = Int(exactly: range.location),
              let length = Int(exactly: range.length) else { return nil }
        return NSRange(location: location, length: length)
    }

    @MainActor
    func clipboardFallbackSnapshot(request: SelectedTextProbeRequest) async -> SelectedTextSnapshot? {
        guard !Task.isCancelled, request.hasCurrentSourceWindow,
              let snapshot = await clipboardSelectionSnapshot(request: request),
              await isFocusedWindowCurrent(request) else { return nil }
        return snapshot
    }

    @MainActor
    private func isFocusedWindowCurrent(_ request: SelectedTextProbeRequest) async -> Bool {
        guard !Task.isCancelled, request.hasCurrentSourceWindow else { return false }
        let matches = try? await probeExecutor.execute { [self] cancellation in
            focusedWindowHit(request: request, cancellation: cancellation) != nil
        }
        return matches == true && !Task.isCancelled && request.hasCurrentSourceWindow
    }

    private struct WindowHit {
        let application: AXUIElement
        let window: AXUIElement
        let hoveredElement: AXUIElement
    }

    private func focusedWindowHit(
        request: SelectedTextProbeRequest,
        cancellation: SelectedTextProbeCancellation
    ) -> WindowHit? {
        guard let pid = request.frontmostApplicationProcessIdentifier,
              !cancellation.isCancelled else { return nil }
        let application = AXUIElementCreateApplication(pid)
        configureMessagingTimeout(for: application, timeout: 0.1)

        // Only a system-wide hit respects overlapping windows from other apps.
        // A browser's content may live in a helper process, so compare AX windows.
        let systemWide = AXUIElementCreateSystemWide()
        configureMessagingTimeout(for: systemWide)
        guard let hovered = element(
            at: request.accessibilityPoint,
            from: systemWide,
            source: "systemWide"
        ), !cancellation.isCancelled else { return nil }
        configureMessagingTimeout(for: hovered, timeout: 0.1)
        guard let focused = focusedWindow(from: application),
              !cancellation.isCancelled,
              belongsToWindow(hovered, window: focused) else { return nil }
        return WindowHit(application: application, window: focused, hoveredElement: hovered)
    }

    private func belongsToWindow(_ element: AXUIElement, window: AXUIElement) -> Bool {
        if CFEqual(element, window) { return true }
        guard let owner = self.window(of: element) else { return false }
        return CFEqual(owner, window)
    }

    private func axSelection(
        request: SelectedTextProbeRequest,
        cancellation: SelectedTextProbeCancellation
    ) -> SelectedTextProbeResult {
        guard let hit = focusedWindowHit(request: request, cancellation: cancellation) else {
            debugLog("selection skipped: pointer outside focused window or unknown window")
            return .unverifiedWindow
        }
        let snapshot = SelectedTextProbePolicy.snapshot(
            candidates: candidateSequence(hit: hit, request: request, cancellation: cancellation),
            sourceAppIdentifier: request.sourceAppIdentifier,
            sourceProcessIdentifier: request.frontmostApplicationProcessIdentifier,
            normalizeBounds: request.normalizedScreenRect,
            diagnostics: diagnostics,
            isCancelled: { cancellation.isCancelled },
            canCaptureReplacement: { snapshot in
                replacementEnabled && SinglePressLookupRouter.selectedTextRejectionReason(
                    mouseLocation: request.mouseLocation,
                    selectionSnapshot: snapshot
                ) == nil
            }
        )
        return .focusedWindow(snapshot)
    }

    private func candidateSequence(
        hit: WindowHit,
        request: SelectedTextProbeRequest,
        cancellation: SelectedTextProbeCancellation,
        maxDepth: Int = 8
    ) -> AnySequence<SelectedTextProbeCandidate> {
        let rootProviders: [(source: String, element: () -> AXUIElement?)] = [
            ("systemWide-hovered", { hit.hoveredElement }),
            ("frontmostApp-focusedElement", { [self] in
                guard let focused = focusedElement(from: hit.application, source: "frontmostApp"),
                      belongsToWindow(focused, window: hit.window) else { return nil }
                return focused
            }),
            ("frontmostApp-focusedWindow", { hit.window }),
        ]

        return AnySequence { [self] in
            var rootIndex = 0
            var activeElement: AXUIElement?
            var activeSource = ""
            var activeDepth = 0
            var shouldAdvanceToParent = false
            var seenElements: [AXUIElement] = []
            var candidateIndex = 0

            return AnyIterator<SelectedTextProbeCandidate> { [self] in
                while !cancellation.isCancelled {
                    if shouldAdvanceToParent, let currentElement = activeElement {
                        guard activeDepth + 1 < maxDepth, !CFEqual(currentElement, hit.window) else {
                            activeElement = nil
                            shouldAdvanceToParent = false
                            continue
                        }

                        guard !cancellation.isCancelled else { return nil }
                        guard let parentElement = parent(of: currentElement) else {
                            activeElement = nil
                            shouldAdvanceToParent = false
                            continue
                        }
                        guard !cancellation.isCancelled else { return nil }

                        activeElement = parentElement
                        activeDepth += 1
                    } else {
                        guard rootIndex < rootProviders.count else { return nil }
                        let provider = rootProviders[rootIndex]
                        rootIndex += 1

                        guard !cancellation.isCancelled else { return nil }
                        guard let rootElement = provider.element() else { continue }
                        guard !cancellation.isCancelled else { return nil }

                        activeElement = rootElement
                        activeSource = provider.source
                        activeDepth = 0
                        shouldAdvanceToParent = true
                    }

                    guard let candidateElement = activeElement else { continue }
                    guard !seenElements.contains(where: { CFEqual($0, candidateElement) }) else {
                        continue
                    }
                    seenElements.append(candidateElement)

                    let context = "candidate[\(candidateIndex)] \(activeSource)#\(activeDepth)"
                    candidateIndex += 1
                    return probeCandidate(
                        element: candidateElement,
                        request: request,
                        context: context
                    )
                }

                return nil
            }
        }
    }

    private func probeCandidate(
        element: AXUIElement,
        request: SelectedTextProbeRequest,
        context: String
    ) -> SelectedTextProbeCandidate {
        SelectedTextProbeCandidate(
            context: context,
            debugSummary: { [self] in debugSummary(of: element) },
            commitSelectionContext: { [self] range, rawText, _ in
                replacementContextID(
                    for: element,
                    range: range,
                    rawText: rawText,
                    request: request
                )
            },
            selectedText: { [self] in
                selectedText(from: element, debugContext: context)
            },
            selectedRange: { [self] in
                guard let result = selectedRange(
                    from: element,
                    debugContext: context
                ) else {
                    return nil
                }

                return SelectedTextProbeRange(
                    range: result.range,
                    string: { [self] in
                        string(
                            for: result.axValue,
                            in: element,
                            debugContext: context
                        )
                    },
                    bounds: { [self] in
                        bounds(
                            for: result.axValue,
                            in: element,
                            debugContext: context
                        )
                    }
                )
            },
            rangeAtPointer: { [self] in
                range(at: request.accessibilityPoint, in: element)
            },
            selectedTextMarkerRange: { [self] in
                guard let markerRange = selectedTextMarkerRange(
                    from: element,
                    debugContext: context
                ) else {
                    return nil
                }

                return SelectedTextProbeMarkerRange(
                    string: { [self] in
                        string(
                            forTextMarkerRange: markerRange,
                            in: element,
                            debugContext: context
                        )
                    },
                    attributedString: { [self] in
                        attributedString(
                            forTextMarkerRange: markerRange,
                            in: element,
                            debugContext: context
                        )
                    },
                    bounds: { [self] in
                        bounds(
                            forTextMarkerRange: markerRange,
                            in: element,
                            debugContext: context
                        )
                    }
                )
            }
        )
    }

    private func replacementContextID(
        for element: AXUIElement,
        range: NSRange,
        rawText: String,
        request: SelectedTextProbeRequest
    ) -> UUID? {
        guard replacementEnabled else { return nil }
        guard let processIdentifier = request.frontmostApplicationProcessIdentifier else {
            debugLog("replacement capture rejected reason=missingSourceProcess")
            return nil
        }

        let application = AXUIElementCreateApplication(processIdentifier)
        configureMessagingTimeout(for: application, timeout: 0.1)
        var elementProcessIdentifier: pid_t = 0
        guard AXUIElementGetPid(element, &elementProcessIdentifier) == .success,
              elementProcessIdentifier == processIdentifier else {
            debugLog("replacement capture rejected reason=sourceProcessMismatch")
            return nil
        }
        guard let window = window(of: element),
              let focusedWindow = focusedWindow(from: application),
              CFEqual(window, focusedWindow) else {
            debugLog("replacement capture rejected reason=windowMismatch")
            return nil
        }
        guard let focusedElement = focusedElement(from: application, source: nil) else {
            debugLog("replacement capture rejected reason=focusMismatch")
            return nil
        }

        let isSameElement = CFEqual(element, focusedElement)
        let relationship: SelectedTextReplacementPolicy.CandidateRelationship
        if isSameElement {
            relationship = .sameElement
        } else if isAncestor(focusedElement, of: element) {
            relationship = .insideFocusedElement
        } else if isAncestor(element, of: focusedElement) {
            relationship = .containsFocusedElement
        } else {
            relationship = .unrelated
        }
        var focusedProcessIdentifier: pid_t = 0
        guard AXUIElementGetPid(focusedElement, &focusedProcessIdentifier) == .success,
              focusedProcessIdentifier == processIdentifier,
              let focusedElementWindow = self.window(of: focusedElement),
              CFEqual(window, focusedElementWindow),
              SelectedTextReplacementPolicy.canBindCandidate(
                relationship: relationship
              ) else {
            debugLog("replacement capture rejected reason=focusMismatch")
            return nil
        }

        let targetElement = focusedElement
        guard let selection = selectedRange(from: targetElement) else {
            debugLog("replacement capture rejected reason=missingFocusedSelectionRange")
            return nil
        }
        let expectedRange = isSameElement && range.location != NSNotFound ? range : selection.range
        let rangeText = string(for: selection.axValue, in: targetElement)
        guard SelectedTextReplacementPolicy.selectionTextMatches(
            rawText: rawText,
            rangeText: rangeText,
            selectedText: selectedText(from: targetElement),
            currentRange: selection.range,
            expectedRange: expectedRange
        ) else {
            debugLog("replacement capture rejected reason=selectionMismatch rangeTextAvailable=\(rangeText != nil)")
            return nil
        }

        let isSecure = isSecureTextElement(targetElement)
        guard SelectedTextReplacementPolicy.canCaptureSelection(
            supportsChannel: replacementEnabled,
            isFrontmostApplication: true,
            isFocusedElement: true,
            isSameWindow: true,
            isSecure: isSecure,
            range: selection.range,
            rawText: rawText
        ) else {
            debugLog("replacement capture rejected reason=invalidSelection secure=\(isSecure)")
            return nil
        }

        let contextID = UUID()
        replacementContexts[contextID] = ReplacementContext(
            application: application,
            window: window,
            element: targetElement,
            processIdentifier: processIdentifier,
            range: selection.range,
            rawText: rawText
        )
        if replacementContexts.count > 8,
           let oldestID = replacementContexts.keys.first(where: { $0 != contextID }) {
            replacementContexts.removeValue(forKey: oldestID)
        }
        debugLog("replacement selection captured rangeTextAvailable=\(rangeText != nil)")
        return contextID
    }

    func releaseReplacementContext(_ contextID: UUID?) async {
        guard let contextID else { return }
        _ = try? await probeExecutor.execute { [self] _ in
            replacementContexts.removeValue(forKey: contextID)
            return true
        }
    }

    func releaseAllReplacementContexts() async {
        _ = try? await probeExecutor.execute { [self] _ in
            replacementContexts.removeAll(keepingCapacity: false)
            return true
        }
    }

    func validateReplacementTarget(
        contextID: UUID,
        frontmostProcessIdentifier: pid_t?
    ) async throws {
        try await probeExecutor.execute { [self] _ in
            guard let context = replacementContexts[contextID] else {
                throw SelectedTextReplacementFailure.targetUnavailable
            }
            guard frontmostProcessIdentifier == context.processIdentifier else {
                throw SelectedTextReplacementFailure.sourceChanged
            }
            guard let focusedWindow = focusedWindow(from: context.application),
                  let focusedElement = focusedElement(from: context.application, source: nil) else {
                throw SelectedTextReplacementFailure.targetUnavailable
            }
            let selection = selectedRange(from: context.element)
            let rangeText = selection.flatMap { string(for: $0.axValue, in: context.element) }
            guard SelectedTextReplacementPolicy.targetStillMatches(
                expectedProcessIdentifier: context.processIdentifier,
                currentProcessIdentifier: frontmostProcessIdentifier,
                isSameWindow: CFEqual(focusedWindow, context.window),
                isSameFocusedElement: CFEqual(focusedElement, context.element),
                currentRange: selection?.range,
                expectedRange: context.range,
                currentRawText: rangeText ?? selectedText(from: context.element),
                expectedRawText: context.rawText
            ), SelectedTextReplacementPolicy.selectionTextMatches(
                rawText: context.rawText,
                rangeText: rangeText,
                selectedText: selectedText(from: context.element),
                currentRange: selection?.range,
                expectedRange: context.range
            ) else {
                throw SelectedTextReplacementFailure.selectionChanged
            }
            guard SelectedTextReplacementPolicy.isEditableTarget(
                enabled: enabledState(of: context.element),
                isSecure: isSecureTextElement(context.element),
                selectedTextIsSettable: isAttributeSettable(kAXSelectedTextAttribute as CFString, on: context.element),
                valueIsSettable: isAttributeSettable(kAXValueAttribute as CFString, on: context.element)
            ) else {
                throw SelectedTextReplacementFailure.targetNotEditable
            }
        }
    }

    func replacementTargetMatches(
        contextID: UUID,
        frontmostProcessIdentifier: pid_t?
    ) async -> Bool {
        do {
            try await validateReplacementTarget(contextID: contextID, frontmostProcessIdentifier: frontmostProcessIdentifier)
            return true
        } catch {
            return false
        }
    }

    func replacementTextMatches(contextID: UUID, text: String) async -> Bool {
        (try? await probeExecutor.execute { [self] _ in
            guard let context = replacementContexts[contextID],
                  let window = focusedWindow(from: context.application),
                  CFEqual(window, context.window),
                  let element = focusedElement(from: context.application, source: nil),
                  CFEqual(element, context.element),
                  text.utf16.count <= Int.max - context.range.location else {
                return false
            }

            var cfRange = CFRange(
                location: context.range.location,
                length: text.utf16.count
            )
            guard let value = AXValueCreate(.cfRange, &cfRange) else { return false }
            return string(for: value, in: context.element) == text
        }) ?? false
    }

    private func window(of element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXWindowAttribute as CFString,
            &value
        )
        guard result == .success, let value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func isAncestor(_ ancestor: AXUIElement, of element: AXUIElement) -> Bool {
        var current = parent(of: element)
        for _ in 0..<8 {
            guard let candidate = current else { return false }
            if CFEqual(candidate, ancestor) { return true }
            current = parent(of: candidate)
        }
        return false
    }

    private func enabledState(of element: AXUIElement) -> Bool? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXEnabledAttribute as CFString,
            &value
        )
        if result == .attributeUnsupported || result == .noValue { return nil }
        guard result == .success, let enabled = value as? Bool else { return false }
        return enabled
    }

    private func isSecureTextElement(_ element: AXUIElement) -> Bool {
        stringAttribute(kAXSubroleAttribute as CFString, from: element) == kAXSecureTextFieldSubrole as String
    }

    private func isAttributeSettable(_ attribute: CFString, on element: AXUIElement) -> Bool {
        var isSettable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute, &isSettable) == .success
            && isSettable.boolValue
    }

    private func focusedElement(from element: AXUIElement, source: String?) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXFocusedUIElementAttribute as CFString,
            &value
        )
        guard result == .success, let value else {
            if let source {
                debugLog("\(source) AXFocusedUIElement error=\(String(describing: result))")
            }
            return nil
        }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else {
            if let source {
                debugLog("\(source) AXFocusedUIElement unexpected type")
            }
            return nil
        }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func focusedWindow(from applicationElement: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            applicationElement,
            kAXFocusedWindowAttribute as CFString,
            &value
        )
        guard result == .success, let value else {
            debugLog("frontmostApp AXFocusedWindow error=\(String(describing: result))")
            return nil
        }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else {
            debugLog("frontmostApp AXFocusedWindow unexpected type")
            return nil
        }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func element(
        at accessibilityPoint: CGPoint,
        from rootElement: AXUIElement,
        source: String
    ) -> AXUIElement? {
        var element: AXUIElement?
        let result = AXUIElementCopyElementAtPosition(
            rootElement,
            Float(accessibilityPoint.x),
            Float(accessibilityPoint.y),
            &element
        )
        guard result == .success else {
            debugLog(
                "\(source) hovered element lookup failed axPoint=\(describe(point: accessibilityPoint)) error=\(String(describing: result))"
            )
            return nil
        }
        return element
    }

    private func parent(of element: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXParentAttribute as CFString,
            &value
        )
        guard result == .success, let value else {
            return nil
        }
        guard CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeBitCast(value, to: AXUIElement.self)
    }

    private func selectedText(from element: AXUIElement, debugContext: String? = nil) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &value
        )
        guard result == .success else {
            if let debugContext {
                debugLog("\(debugContext) AXSelectedText error=\(String(describing: result))")
            }
            return nil
        }
        return value as? String
    }

    private func selectedRange(from element: AXUIElement, debugContext: String? = nil) -> (range: NSRange, axValue: AXValue)? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &value
        )
        guard result == .success, let value else {
            if let debugContext {
                debugLog("\(debugContext) AXSelectedTextRange error=\(String(describing: result))")
            }
            return nil
        }
        guard CFGetTypeID(value) == AXValueGetTypeID() else {
            if let debugContext {
                debugLog("\(debugContext) AXSelectedTextRange unexpected type")
            }
            return nil
        }

        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else {
            if let debugContext {
                debugLog("\(debugContext) AXSelectedTextRange not cfRange")
            }
            return nil
        }

        var cfRange = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &cfRange), cfRange.length > 0 else {
            if let debugContext {
                debugLog("\(debugContext) AXSelectedTextRange empty or unreadable")
            }
            return nil
        }

        return (
            NSRange(location: cfRange.location, length: cfRange.length),
            axValue
        )
    }

    private func range(at point: CGPoint, in element: AXUIElement) -> NSRange? {
        var point = point
        guard let parameter = AXValueCreate(.cgPoint, &point) else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXRangeForPositionParameterizedAttribute as CFString,
            parameter,
            &value
        ) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }

        let axValue = unsafeDowncast(value, to: AXValue.self)
        var range = CFRange()
        guard AXValueGetType(axValue) == .cfRange,
              AXValueGetValue(axValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private func selectedTextMarkerRange(from element: AXUIElement, debugContext: String? = nil) -> CFTypeRef? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextMarkerRangeAttribute as CFString,
            &value
        )
        guard result == .success, let value else {
            if let debugContext {
                debugLog("\(debugContext) AXSelectedTextMarkerRange error=\(String(describing: result))")
            }
            return nil
        }
        return value
    }

    private func bounds(for rangeValue: AXValue, in element: AXUIElement, debugContext: String? = nil) -> CGRect? {
        var value: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeValue,
            &value
        )
        guard result == .success, let value else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForRange error=\(String(describing: result))")
            }
            return nil
        }
        guard CFGetTypeID(value) == AXValueGetTypeID() else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForRange unexpected type")
            }
            return nil
        }

        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgRect else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForRange not cgRect")
            }
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForRange unreadable")
            }
            return nil
        }

        return rect
    }

    private func string(
        for rangeValue: AXValue,
        in element: AXUIElement,
        debugContext: String? = nil
    ) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForRangeParameterizedAttribute as CFString,
            rangeValue,
            &value
        )
        guard result == .success else {
            if let debugContext {
                debugLog("\(debugContext) AXStringForRange error=\(String(describing: result))")
            }
            return nil
        }
        return value as? String
    }

    private func string(
        forTextMarkerRange markerRange: CFTypeRef,
        in element: AXUIElement,
        debugContext: String? = nil
    ) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXStringForTextMarkerRangeParameterizedAttribute as CFString,
            markerRange,
            &value
        )
        guard result == .success else {
            if let debugContext {
                debugLog("\(debugContext) AXStringForTextMarkerRange error=\(String(describing: result))")
            }
            return nil
        }
        return value as? String
    }

    private func attributedString(
        forTextMarkerRange markerRange: CFTypeRef,
        in element: AXUIElement,
        debugContext: String? = nil
    ) -> NSAttributedString? {
        var value: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXAttributedStringForTextMarkerRangeParameterizedAttribute as CFString,
            markerRange,
            &value
        )
        guard result == .success else {
            if let debugContext {
                debugLog("\(debugContext) AXAttributedStringForTextMarkerRange error=\(String(describing: result))")
            }
            return nil
        }
        return value as? NSAttributedString
    }

    private func bounds(
        forTextMarkerRange markerRange: CFTypeRef,
        in element: AXUIElement,
        debugContext: String? = nil
    ) -> CGRect? {
        var value: CFTypeRef?
        let result = AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForTextMarkerRangeParameterizedAttribute as CFString,
            markerRange,
            &value
        )
        guard result == .success, let value else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForTextMarkerRange error=\(String(describing: result))")
            }
            return nil
        }
        guard CFGetTypeID(value) == AXValueGetTypeID() else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForTextMarkerRange unexpected type")
            }
            return nil
        }

        let axValue = unsafeBitCast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cgRect else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForTextMarkerRange not cgRect")
            }
            return nil
        }

        var rect = CGRect.zero
        guard AXValueGetValue(axValue, .cgRect, &rect) else {
            if let debugContext {
                debugLog("\(debugContext) AXBoundsForTextMarkerRange unreadable")
            }
            return nil
        }

        return rect
    }

    private func configureMessagingTimeout(for element: AXUIElement, timeout: Float = 1.5) {
        let result = AXUIElementSetMessagingTimeout(element, timeout)
        if result != .success {
            debugLog("set timeout failed error=\(String(describing: result)) timeout=\(timeout)")
        }
    }

    private func debugSummary(of element: AXUIElement) -> String {
        let role = stringAttribute(kAXRoleAttribute as CFString, from: element) ?? "nil"
        let subrole = stringAttribute(kAXSubroleAttribute as CFString, from: element) ?? "nil"
        let identifier = stringAttribute(kAXIdentifierAttribute as CFString, from: element) ?? "nil"
        let title = stringAttribute(kAXTitleAttribute as CFString, from: element) ?? "nil"
        let value = stringAttribute(kAXValueAttribute as CFString, from: element).map { truncate($0) } ?? "nil"
        return "role=\(role) subrole=\(subrole) identifier=\(identifier) title=\(truncate(title)) value=\(value)"
    }

    private func stringAttribute(_ attribute: CFString, from element: AXUIElement) -> String? {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, attribute, &value)
        guard result == .success else {
            return nil
        }
        return value as? String
    }

    private func describe(point: CGPoint) -> String {
        "(\(format(point.x)), \(format(point.y)))"
    }

    private func format(_ value: CGFloat) -> String {
        String(format: "%.1f", value)
    }

    private func truncate(_ text: String, limit: Int = 120) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "..."
    }

    // MARK: - Clipboard Fallback

    @MainActor
    private func clipboardSelectionSnapshot(request: SelectedTextProbeRequest) async -> SelectedTextSnapshot? {
        guard ClipboardSelectionOperationGate.acquire() else {
            debugLog("clipboard fallback: another clipboard operation is active")
            return nil
        }
        defer { ClipboardSelectionOperationGate.release() }

        let pasteboard = NSPasteboard.general

        // Save current clipboard state
        let originalChangeCount = pasteboard.changeCount
        let originalItems = savePasteboardItems(from: pasteboard)
        var ownedChangeCount = originalChangeCount
        var shouldRestorePasteboard = false
        defer {
            if shouldRestorePasteboard,
               SelectedTextReplacementPolicy.shouldRestorePasteboard(
                currentChangeCount: pasteboard.changeCount,
                ownedChangeCount: ownedChangeCount
            ) {
                restorePasteboard(items: originalItems, to: pasteboard)
            }
        }

        // Saving the pasteboard can take time. Verify the focused AX window
        // immediately before Cmd+C, even if the frontmost PID has not changed.
        guard await isFocusedWindowCurrent(request),
              pasteboard.changeCount == originalChangeCount else { return nil }
        simulateCmdC()

        // Wait for clipboard to update (up to 150ms) using async sleep to avoid blocking main thread
        for attempt in 0...15 {
            guard !Task.isCancelled else {
                debugLog("clipboard fallback: cancelled")
                return nil
            }
            let currentChangeCount = pasteboard.changeCount
            if ClipboardFallbackPolicy.shouldReadCopiedText(
                originalChangeCount: originalChangeCount,
                currentChangeCount: currentChangeCount
            ) {
                ownedChangeCount = currentChangeCount
                shouldRestorePasteboard = true
                break
            }
            guard attempt < 15 else { return nil }
            do {
                try await Task.sleep(nanoseconds: 10_000_000) // 10ms
            } catch {
                debugLog("clipboard fallback: cancelled while waiting")
                return nil
            }
        }

        guard !Task.isCancelled, request.hasCurrentSourceWindow,
              pasteboard.changeCount == ownedChangeCount else { return nil }
        // Read selected text from clipboard
        guard let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            debugLog("clipboard fallback: no text on pasteboard")
            return nil
        }

        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        let snapshot = SelectedTextSnapshot(
            text: normalizedText,
            selectedRange: NSRange(location: NSNotFound, length: normalizedText.utf16.count),
            bounds: nil,
            sourceAppIdentifier: request.sourceAppIdentifier,
            source: .clipboard,
            rawText: text,
            sourceProcessIdentifier: request.frontmostApplicationProcessIdentifier
        )

        return snapshot
    }

    private func simulateCmdC() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else {
            debugLog("clipboard fallback: failed to create event source")
            return
        }

        let keyCodeC: CGKeyCode = 0x08

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCodeC, keyDown: false) else {
            debugLog("clipboard fallback: failed to create key events")
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private struct PasteboardBackup {
        let changeCount: Int
        let items: [[NSPasteboard.PasteboardType: Data]]
    }

    private func savePasteboardItems(from pasteboard: NSPasteboard) -> PasteboardBackup {
        var items: [[NSPasteboard.PasteboardType: Data]] = []
        if let pasteboardItems = pasteboard.pasteboardItems {
            for item in pasteboardItems {
                var dict: [NSPasteboard.PasteboardType: Data] = [:]
                for type in item.types {
                    if let data = item.data(forType: type) {
                        dict[type] = data
                    }
                }
                items.append(dict)
            }
        }
        return PasteboardBackup(changeCount: pasteboard.changeCount, items: items)
    }

    private func restorePasteboard(items backup: PasteboardBackup, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let items = backup.items.map { dict in
            let item = NSPasteboardItem()
            for (type, data) in dict {
                item.setData(data, forType: type)
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
    }

    private func debugLog(_ message: @autoclosure () -> String) {
        diagnostics.log(message())
    }
}
