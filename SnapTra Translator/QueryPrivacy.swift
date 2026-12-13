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

struct PendingImageTranslation: Equatable {
    let id: UUID
    let data: Data
    let rect: CGRect
    let languages: LookupLanguagePair
    let configuration: ImageTranslationProviderConfiguration

    func canSend(using settings: SettingsStore, lookupID: UUID?) -> Bool {
        guard lookupID == id, !settings.localQueriesOnly,
              settings.sentenceTranslationPresentationMode == .imageTranslation,
              settings.imageTranslationSource.isEnabled,
              settings.imageTranslationSource.provider == configuration.provider else { return false }
        return settings.imageTranslationProviderConfiguration(for: configuration.provider) == configuration
    }
}
