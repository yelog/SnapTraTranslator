import Foundation

extension SettingsStore {
    // Keep the user's configured sources intact. Even a loopback model endpoint
    // may forward a request, so this mode only uses built-in/offline services.
    var availableSentenceSources: [SentenceTranslationSource] {
        localQueriesOnly ? sentenceTranslationSources.filter(\.isNative) : sentenceTranslationSources
    }

    var availableDictionarySources: [DictionarySource] {
        localQueriesOnly ? dictionarySources.filter { !$0.type.isOnline } : dictionarySources
    }

    func speechProvider(for kind: OverlayPronunciationKind) -> TTSProvider {
        if localQueriesOnly { return .apple }
        return kind == .word ? wordTTSProvider : sentenceTTSProvider
    }

    func sentenceDestination(_ type: SentenceTranslationSource.SourceType) -> String {
        if type == .native { return L("On this Mac") }
        guard type.isLLMProvider else { return type.displayName }
        return Self.endpointLabel(llmProviderConfiguration(for: type).baseURL, provider: type.displayName)
    }

    static func endpointLabel(_ address: String, provider: String) -> String {
        // Do not expose credentials, tokens or path components from custom URLs.
        guard let host = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines))?.host,
              !host.isEmpty else { return provider }
        return "\(provider) · \(host)"
    }
}

extension ImageTranslationProviderConfiguration {
    var destination: String {
        SettingsStore.endpointLabel(endpoint, provider: provider.displayName)
    }
}

/// Keep the selected service and its destination fixed from recognition to rendering.
struct LocalImageTextService: Equatable {
    let provider: SentenceTranslationSource.SourceType
    let configuration: LLMProviderConfiguration?

    // Magpie receives text automatically, but is still blocked by localQueriesOnly.
    var requiresTextConfirmation: Bool {
        provider != .native && provider != .magpie
    }

    var destination: String {
        guard let configuration else { return provider.displayName }
        return SettingsStore.endpointLabel(configuration.baseURL, provider: provider.displayName)
    }
}

struct PendingImageTranslation: Equatable {
    enum Payload: Equatable {
        case image(Data, ImageTranslationProviderConfiguration)
        case text(LocalImageTranslation, LocalImageTextService)
    }

    let id: UUID
    let rect: CGRect
    let languages: LookupLanguagePair
    let payload: Payload

    func canSend(using settings: SettingsStore, lookupID: UUID?) -> Bool {
        guard lookupID == id, !settings.localQueriesOnly,
              settings.sentenceTranslationPresentationMode == .imageTranslation,
              settings.imageTranslationSource.isEnabled else { return false }
        switch payload {
        case .image(_, let configuration):
            return settings.imageTranslationSource.provider == .baidu && configuration.provider == .baidu
                && settings.imageTranslationProviderConfiguration(for: .baidu) == configuration
        case .text(_, let service):
            return settings.imageTranslationSource.provider == .local && service.requiresTextConfirmation
                && settings.localImageTextService == service
        }
    }
}
