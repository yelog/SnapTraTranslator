import Foundation

extension ServiceTranslationResult {
    var hasFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    var readableText: String? {
        guard case .ready(let text) = state,
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
    }
}

extension ParagraphOverlayContent {
    var canRequestComparison: Bool {
        !isExpandingContext && !isEditingContext && !isManualTextEntry && pendingImage == nil
            && sourceLanguageIdentifier != nil && selectedTargetLanguageIdentifier != nil
            && !(originalText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func unrequestedSources(in available: [SentenceTranslationSource]) -> [SentenceTranslationSource] {
        guard canRequestComparison else { return [] }
        let requested = Set(requestedResults.map(\.sourceType))
        return available.filter { $0.isEnabled && !requested.contains($0.type) }
    }

    var nativeResult: ServiceTranslationResult {
        ServiceTranslationResult(
            sourceType: .native,
            modelName: nil,
            state: translationState,
            isComplete: !isRetranslating && !translationState.isLoading
        )
    }

    var requestedResults: [ServiceTranslationResult] {
        showsNativeTranslation ? [nativeResult] + serviceResults : serviceResults
    }

    private func completedText(for source: SentenceTranslationSource.SourceType) -> String? {
        return requestedResults.first { $0.sourceType == source && $0.isComplete }?.readableText
    }

    func replacementText(for source: SentenceTranslationSource.SourceType) -> String? {
        guard !isManualInputFallback else { return nil }
        return completedText(for: source)
    }

    mutating func selectPrimaryTranslation(_ type: SentenceTranslationSource.SourceType) {
        guard requestedResults.contains(where: { $0.sourceType == type && $0.readableText != nil }) else { return }
        primarySourceType = type
    }

    mutating func applyTranslationResult(
        _ state: TranslationResultState,
        from type: SentenceTranslationSource.SourceType,
        isComplete: Bool,
        duration: TimeInterval? = nil
    ) {
        if type == .native {
            guard showsNativeTranslation, isComplete, !nativeResult.isComplete else { return }
            translationState = state
            isRetranslating = false
        } else {
            guard let index = serviceResults.firstIndex(where: { $0.sourceType == type }),
                  !serviceResults[index].isComplete else { return }
            serviceResults[index].state = state
            serviceResults[index].isComplete = isComplete
            serviceResults[index].duration = duration
        }

        // Lock to the first readable stream. A failed stream may yield to another result.
        if primarySourceType == nil || primarySourceType == type {
            let results = requestedResults
            if results.first(where: { $0.sourceType == type })?.readableText != nil {
                primarySourceType = type
            } else {
                primarySourceType = results.first { $0.readableText != nil }?.sourceType
            }
        }
    }

    mutating func applyInPlaceResult(
        _ state: TranslationResultState,
        from type: SentenceTranslationSource.SourceType,
        isComplete: Bool,
        duration: TimeInterval? = nil
    ) -> TranslationResultState {
        if let primarySourceType, let text = completedText(for: primarySourceType) {
            return .ready(text)
        }
        guard isComplete else { return .loading }
        let terminalState: TranslationResultState
        if case .ready(let text) = state, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            terminalState = .failed(L("No translation result"))
        } else {
            terminalState = state
        }
        applyTranslationResult(terminalState, from: type, isComplete: true, duration: duration)
        if let primarySourceType, let text = completedText(for: primarySourceType) {
            return .ready(text)
        }
        return requestedResults.allSatisfy(\.isComplete) ? terminalState : .loading
    }
}
