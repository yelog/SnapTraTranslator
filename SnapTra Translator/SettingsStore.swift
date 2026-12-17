import AppKit
import Combine
import Foundation

// MARK: - Sentence Translation Source

struct SentenceTranslationSource: Identifiable, Codable, Equatable {
    let id: UUID
    let type: SourceType
    var isEnabled: Bool

    enum SourceType: String, Codable {
        case native     // macOS Translation
        case google
        case bing
        case youdao
        case openAI = "openai"
        case anthropic
        case gemini
        case deepSeek = "deepseek"
        case zhipu
        case ollama
        case omlx
        case magpie
    }

    var displayName: String {
        type.displayName
    }

    var subtitle: String {
        type.subtitle
    }

    var isNative: Bool {
        type == .native
    }
}

enum SentenceTranslationServiceSelection {
    static func isNativeTranslationEnabled(in sources: [SentenceTranslationSource]) -> Bool {
        sources.contains { $0.type == .native && $0.isEnabled }
    }

    static func enabledThirdPartyServices(in sources: [SentenceTranslationSource]) -> [SentenceTranslationSource] {
        sources.filter { $0.isEnabled && !$0.isNative }
    }
}

struct LLMProviderConfiguration: Identifiable, Codable, Equatable {
    let provider: SentenceTranslationSource.SourceType
    var model: String
    var baseURL: String
    var zhipuRegion: ZhipuAPIRegion?

    var id: String {
        provider.rawValue
    }

    init(
        provider: SentenceTranslationSource.SourceType,
        model: String? = nil,
        baseURL: String? = nil,
        zhipuRegion: ZhipuAPIRegion? = nil
    ) {
        self.provider = provider
        let resolvedZhipuRegion = provider == .zhipu
            ? (zhipuRegion ?? ZhipuAPIRegion.region(for: baseURL) ?? .domestic)
            : nil
        self.model = model ?? provider.defaultLLMModel
        self.baseURL = baseURL ?? provider.defaultLLMBaseURL(region: resolvedZhipuRegion)
        self.zhipuRegion = resolvedZhipuRegion
    }

    static func defaultConfiguration(
        for provider: SentenceTranslationSource.SourceType
    ) -> LLMProviderConfiguration {
        LLMProviderConfiguration(provider: provider)
    }
}

// MARK: - Image Translation Source

enum ImageTranslationProvider: String, CaseIterable, Codable, Identifiable {
    case baidu
    case local

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .baidu:
            return L("Baidu")
        case .local:
            return L("Local image rendering")
        }
    }

    var subtitle: String {
        switch self {
        case .baidu:
            return L("Baidu image translation")
        case .local:
            return L("Recognizes text and draws the translation on this Mac.")
        }
    }

    var defaultEndpoint: String {
        switch self {
        case .baidu:
            return "https://fanyi-api.baidu.com/ait/api/picture/translate"
        case .local:
            return ""
        }
    }
}

struct ImageTranslationSource: Codable, Equatable {
    var provider: ImageTranslationProvider
    var isEnabled: Bool

    static let `default` = ImageTranslationSource(provider: .baidu, isEnabled: false)
}

struct ImageTranslationProviderConfiguration: Identifiable, Codable, Equatable {
    let provider: ImageTranslationProvider
    var appID: String
    var endpoint: String

    var id: String {
        provider.rawValue
    }

    init(
        provider: ImageTranslationProvider,
        appID: String = "",
        endpoint: String? = nil
    ) {
        self.provider = provider
        self.appID = appID
        self.endpoint = endpoint ?? provider.defaultEndpoint
    }

    static func defaultConfiguration(
        for provider: ImageTranslationProvider
    ) -> ImageTranslationProviderConfiguration {
        ImageTranslationProviderConfiguration(provider: provider)
    }
}

enum ZhipuAPIRegion: String, CaseIterable, Codable, Equatable {
    case domestic
    case international

    var displayName: String {
        switch self {
        case .domestic:
            return String(localized: "China")
        case .international:
            return String(localized: "Global")
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .domestic:
            return "https://open.bigmodel.cn/api/paas/v4"
        case .international:
            return "https://api.z.ai/api/paas/v4"
        }
    }

    static func region(for baseURL: String?) -> ZhipuAPIRegion? {
        guard let baseURL else { return nil }

        let normalizedURL = baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if normalizedURL.contains("api.z.ai") {
            return .international
        }
        if normalizedURL.contains("open.bigmodel.cn") {
            return .domestic
        }
        return nil
    }
}

extension SentenceTranslationSource.SourceType {
    static let llmProviderTypes: [Self] = [
        .openAI,
        .anthropic,
        .gemini,
        .deepSeek,
        .zhipu,
        .ollama,
        .omlx,
        .magpie,
    ]

    var displayName: String {
        switch self {
        case .native:
            return L("Native Translation")
        case .google:
            return L("Google Translate")
        case .bing:
            return L("Bing Translate")
        case .youdao:
            return L("Youdao Translate")
        case .openAI:
            return "OpenAI"
        case .anthropic:
            return "Anthropic"
        case .gemini:
            return "Gemini"
        case .deepSeek:
            return "DeepSeek"
        case .zhipu:
            return L("Zhipu")
        case .ollama:
            return "Ollama"
        case .omlx:
            return "oMLX"
        case .magpie:
            return "Magpie"
        }
    }

    var subtitle: String {
        switch self {
        case .native:
            return String(localized: "System Translation")
        case .google:
            return String(localized: "Google web translation")
        case .bing:
            return String(localized: "Bing web translation")
        case .youdao:
            return String(localized: "Youdao web translation")
        case .openAI:
            return String(localized: "OpenAI API translation")
        case .anthropic:
            return String(localized: "Claude API translation")
        case .gemini:
            return String(localized: "Gemini API translation")
        case .deepSeek:
            return String(localized: "DeepSeek API translation")
        case .zhipu:
            return String(localized: "Zhipu API translation")
        case .ollama:
            return String(localized: "Local Ollama translation")
        case .omlx:
            return String(localized: "Local oMLX translation")
        case .magpie:
            return L("Magpie may forward text to external providers.")
        }
    }

    var isLLMProvider: Bool {
        Self.llmProviderTypes.contains(self)
    }

    /// LLM providers can interpret the original OCR line layout as structural
    /// evidence. Other providers have no instruction channel, so they keep the
    /// app's pre-merged structured text.
    func translationInput(structuredText: String, linePreservingText: String) -> String {
        isLLMProvider ? linePreservingText : structuredText
    }

    var requiresAPIKey: Bool {
        switch self {
        case .openAI, .anthropic, .gemini, .deepSeek, .zhipu:
            return true
        case .native, .google, .bing, .youdao, .ollama, .omlx, .magpie:
            return false
        }
    }

    var acceptsOptionalAPIKey: Bool {
        switch self {
        case .ollama, .omlx, .magpie:
            return true
        case .native, .google, .bing, .youdao, .openAI, .anthropic, .gemini, .deepSeek, .zhipu:
            return false
        }
    }

    var defaultLLMModel: String {
        switch self {
        case .openAI:
            return "gpt-4.1-mini"
        case .anthropic:
            return "claude-haiku-4-5"
        case .gemini:
            return "gemini-3.5-flash"
        case .deepSeek:
            return "deepseek-v4-flash"
        case .zhipu:
            return "glm-4.7-flash"
        case .ollama:
            return "gpt-oss:20b"
        case .omlx:
            return "qwen3.5"
        case .magpie:
            // Only the user's gateway knows which models and routing groups are available.
            return ""
        case .native, .google, .bing, .youdao:
            return ""
        }
    }

    var defaultLLMBaseURL: String {
        defaultLLMBaseURL(region: nil)
    }

    func defaultLLMBaseURL(region: ZhipuAPIRegion?) -> String {
        switch self {
        case .openAI:
            return "https://api.openai.com/v1"
        case .anthropic:
            return "https://api.anthropic.com/v1"
        case .gemini:
            return "https://generativelanguage.googleapis.com/v1beta"
        case .deepSeek:
            return "https://api.deepseek.com"
        case .zhipu:
            return (region ?? .domestic).defaultBaseURL
        case .ollama:
            return "http://localhost:11434/v1"
        case .omlx:
            return "http://localhost:8000/v1"
        case .magpie:
            return "http://127.0.0.1:3425/v1"
        case .native, .google, .bing, .youdao:
            return ""
        }
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var playWordPronunciation: Bool {
        didSet { defaults.set(playWordPronunciation, forKey: AppSettingKey.playWordPronunciation) }
    }
    @Published var playSentencePronunciation: Bool {
        didSet { defaults.set(playSentencePronunciation, forKey: AppSettingKey.playSentencePronunciation) }
    }
    @Published var copyWord: Bool {
        didSet { defaults.set(copyWord, forKey: AppSettingKey.copyWord) }
    }
    @Published var copySentence: Bool {
        didSet { defaults.set(copySentence, forKey: AppSettingKey.copySentence) }
    }
    @Published var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: AppSettingKey.launchAtLogin) }
    }
    @Published var showMenuBarIcon: Bool {
        didSet { defaults.set(showMenuBarIcon, forKey: AppSettingKey.showMenuBarIcon) }
    }
    @Published var menuBarIconStyle: MenuBarIconStyle {
        didSet { defaults.set(menuBarIconStyle.rawValue, forKey: AppSettingKey.menuBarIconStyle) }
    }

    @Published var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: AppSettingKey.showDockIcon) }
    }
    @Published var singleKey: SingleKey {
        didSet { defaults.set(singleKey.rawValue, forKey: AppSettingKey.singleKey) }
    }
    @Published var sourceLanguage: String {
        didSet { defaults.set(sourceLanguage, forKey: AppSettingKey.sourceLanguage) }
    }
    @Published var targetLanguage: String {
        didSet { defaults.set(targetLanguage, forKey: AppSettingKey.targetLanguage) }
    }
    @Published var bidirectionalTranslationEnabled: Bool {
        didSet { defaults.set(bidirectionalTranslationEnabled, forKey: AppSettingKey.bidirectionalTranslationEnabled) }
    }
    @Published var debugShowOcrRegion: Bool {
        didSet { defaults.set(debugShowOcrRegion, forKey: AppSettingKey.debugShowOcrRegion) }
    }
    @Published var continuousTranslation: Bool {
        didSet { defaults.set(continuousTranslation, forKey: AppSettingKey.continuousTranslation) }
    }
    @Published var keepWordOverlayAfterTap: Bool {
        didSet { defaults.set(keepWordOverlayAfterTap, forKey: AppSettingKey.keepWordOverlayAfterTap) }
    }
    @Published var localQueriesOnly: Bool {
        didSet { defaults.set(localQueriesOnly, forKey: AppSettingKey.localQueriesOnly) }
    }
    @Published var dictionarySources: [DictionarySource] {
        didSet {
            saveDictionarySources()
        }
    }
    @Published var sentenceTranslationSources: [SentenceTranslationSource] {
        didSet {
            saveSentenceTranslationSources()
        }
    }
    @Published var requestsSentenceTranslationsInParallel: Bool {
        didSet {
            defaults.set(requestsSentenceTranslationsInParallel, forKey: AppSettingKey.requestsSentenceTranslationsInParallel)
        }
    }
    var initialSentenceTranslationSources: [SentenceTranslationSource] {
        let enabled = availableSentenceSources.filter(\.isEnabled)
        return requestsSentenceTranslationsInParallel ? enabled : Array(enabled.prefix(1))
    }
    @Published var llmProviderConfigurations: [LLMProviderConfiguration] {
        didSet {
            saveLLMProviderConfigurations()
        }
    }
    @Published var imageTranslationSource: ImageTranslationSource {
        didSet {
            saveImageTranslationSource()
        }
    }
    @Published var localImageTranslationEngine: SentenceTranslationSource.SourceType {
        didSet {
            defaults.set(localImageTranslationEngine.rawValue, forKey: AppSettingKey.localImageTranslationEngine)
        }
    }

    // Share the enabled list and its order, independently of the sentence request mode.
    var availableLocalImageEngines: [SentenceTranslationSource.SourceType] {
        availableSentenceSources.compactMap { source in
            guard source.isEnabled else { return nil }
            if #unavailable(macOS 15.0), source.isNative { return nil }
            return source.type
        }
    }

    // Keep the user's selection across temporary restrictions. Never redirect OCR text.
    var localImageTextService: LocalImageTextService? {
        let engine = localImageTranslationEngine
        guard availableLocalImageEngines.contains(engine) else { return nil }
        guard engine.isLLMProvider else {
            return LocalImageTextService(provider: engine, configuration: nil)
        }
        let configuration = llmProviderConfiguration(for: engine)
        guard configuration.isValidImageTranslationEndpoint,
              !configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return LocalImageTextService(provider: engine, configuration: configuration)
    }

    @Published var imageTranslationProviderConfigurations: [ImageTranslationProviderConfiguration] {
        didSet {
            saveImageTranslationProviderConfigurations()
        }
    }
    @Published var wordTTSProvider: TTSProvider {
        didSet { defaults.set(wordTTSProvider.rawValue, forKey: AppSettingKey.wordTTSProvider) }
    }
    @Published var sentenceTTSProvider: TTSProvider {
        didSet { defaults.set(sentenceTTSProvider.rawValue, forKey: AppSettingKey.sentenceTTSProvider) }
    }
    @Published var appLanguage: AppLanguage {
        didSet {
            defaults.set(appLanguage.rawValue, forKey: AppSettingKey.appLanguage)
            LocalizationManager.shared.setLanguage(appLanguage)
        }
    }
    @Published var englishAccent: EnglishAccent {
        didSet { defaults.set(englishAccent.rawValue, forKey: AppSettingKey.englishAccent) }
    }
    @Published var ocrSentenceTranslationEnabled: Bool {
        didSet { defaults.set(ocrSentenceTranslationEnabled, forKey: AppSettingKey.ocrSentenceTranslationEnabled) }
    }
    @Published var doubleTapSentenceTranslationMode: DoubleTapSentenceTranslationMode {
        didSet {
            defaults.set(
                doubleTapSentenceTranslationMode.rawValue,
                forKey: AppSettingKey.doubleTapSentenceTranslationMode
            )
        }
    }
    @Published var selectedTextTranslationEnabled: Bool {
        didSet { defaults.set(selectedTextTranslationEnabled, forKey: AppSettingKey.selectedTextTranslationEnabled) }
    }
    @Published var selectedTextClipboardFallback: Bool {
        didSet { defaults.set(selectedTextClipboardFallback, forKey: AppSettingKey.selectedTextClipboardFallback) }
    }
    @Published var hideOriginalTextInSentenceOverlay: Bool {
        didSet { defaults.set(hideOriginalTextInSentenceOverlay, forKey: AppSettingKey.hideOriginalTextInSentenceOverlay) }
    }
    @Published var showsAllSentenceTranslations: Bool {
        didSet { defaults.set(showsAllSentenceTranslations, forKey: AppSettingKey.showsAllSentenceTranslations) }
    }
    static let sentencePopupFontRange = 11.0...28.0
    @Published var sentencePopupFontSize: Double {
        didSet { defaults.set(sentencePopupFontSize, forKey: AppSettingKey.sentencePopupFontSize) }
    }
    @Published var sentencePopupSize: SentencePopupSize? {
        didSet {
            if let size = sentencePopupSize {
                defaults.set(["width": size.width, "maxHeight": size.maxHeight], forKey: AppSettingKey.sentencePopupSize)
            } else {
                defaults.removeObject(forKey: AppSettingKey.sentencePopupSize)
            }
        }
    }
    @Published var appleTranslationStrategy: AppleTranslationStrategy {
        didSet { defaults.set(appleTranslationStrategy.rawValue, forKey: AppSettingKey.appleTranslationStrategy) }
    }
    @Published var sentenceTranslationPresentationMode: SentenceTranslationPresentationMode {
        didSet {
            defaults.set(
                sentenceTranslationPresentationMode.rawValue,
                forKey: AppSettingKey.sentenceTranslationPresentationMode
            )
        }
    }
    @Published var autoCheckUpdates: Bool {
        didSet {
            defaults.set(autoCheckUpdates, forKey: AppSettingKey.autoCheckUpdates)
        }
    }
    @Published var updateChannel: UpdateChannel {
        didSet {
            defaults.set(updateChannel.rawValue, forKey: AppSettingKey.updateChannel)
            UpdateChecker.shared.updateFeedURL()
        }
    }
    
    #if DEBUG
    /// Debug mode: force show update channel selector for testing
    @Published var debugShowChannelSelector: Bool {
        didSet {
            defaults.set(debugShowChannelSelector, forKey: AppSettingKey.debugShowChannelSelector)
        }
    }
    #endif

    @Published var learningEnabled: Bool {
        didSet { defaults.set(learningEnabled, forKey: AppSettingKey.learningEnabled) }
    }
    @Published var learningMaxRecords: Int {
        didSet { defaults.set(learningMaxRecords, forKey: AppSettingKey.learningMaxRecords) }
    }
    @Published var learningCleanupDays: Int {
        didSet { defaults.set(learningCleanupDays, forKey: AppSettingKey.learningCleanupDays) }
    }
    @Published var learningAutoCleanup: Bool {
        didSet { defaults.set(learningAutoCleanup, forKey: AppSettingKey.learningAutoCleanup) }
    }

    private let defaults: UserDefaults
    private static let dictionarySourcesKey = "dictionarySources"
    private static let sentenceTranslationSourcesKey = "sentenceTranslationSources"
    private static let llmProviderConfigurationsKey = "llmProviderConfigurations"
    private static let imageTranslationProviderConfigurationsKey = "imageTranslationProviderConfigurations"

    init(defaults: UserDefaults = .standard, loginItemStatus: Bool? = nil) {
        self.defaults = defaults
        localQueriesOnly = defaults.bool(forKey: AppSettingKey.localQueriesOnly)

        // Migration: check if old playPronunciation exists but new keys don't
        let hasOldKey = defaults.object(forKey: AppSettingKey.playPronunciation) != nil
        let hasNewKeys = defaults.object(forKey: AppSettingKey.playWordPronunciation) != nil
            || defaults.object(forKey: AppSettingKey.playSentencePronunciation) != nil

        if hasOldKey && !hasNewKeys {
            // Migrate from old single toggle to two separate toggles
            let oldValue = defaults.bool(forKey: AppSettingKey.playPronunciation)
            playWordPronunciation = oldValue
            playSentencePronunciation = oldValue
        } else {
            let playWordPronunciationValue = defaults.object(forKey: AppSettingKey.playWordPronunciation) as? Bool
            let playSentencePronunciationValue = defaults.object(forKey: AppSettingKey.playSentencePronunciation) as? Bool
            playWordPronunciation = playWordPronunciationValue ?? true
            playSentencePronunciation = playSentencePronunciationValue ?? false
        }

        let copyWordValue = defaults.object(forKey: AppSettingKey.copyWord) as? Bool
        let copySentenceValue = defaults.object(forKey: AppSettingKey.copySentence) as? Bool
        copyWord = copyWordValue ?? false
        copySentence = copySentenceValue ?? false

        let launchAtLoginValue = defaults.object(forKey: AppSettingKey.launchAtLogin) as? Bool
        let loginStatus = loginItemStatus ?? LoginItemManager.isEnabled()
        let showMenuBarIconValue = defaults.object(forKey: AppSettingKey.showMenuBarIcon) as? Bool
        let menuBarIconStyleValue = defaults.string(forKey: AppSettingKey.menuBarIconStyle)
        let showDockIconValue = defaults.object(forKey: AppSettingKey.showDockIcon) as? Bool
        let singleKeyValue = defaults.string(forKey: AppSettingKey.singleKey)
        let debugShowOcrRegionValue = defaults.object(forKey: AppSettingKey.debugShowOcrRegion) as? Bool
        let continuousTranslationValue = defaults.object(forKey: AppSettingKey.continuousTranslation) as? Bool
        let keepWordOverlayAfterTapValue = defaults.object(forKey: AppSettingKey.keepWordOverlayAfterTap) as? Bool

        launchAtLogin = launchAtLoginValue ?? loginStatus
        showMenuBarIcon = showMenuBarIconValue ?? true
        menuBarIconStyle = MenuBarIconStyle(rawValue: menuBarIconStyleValue ?? "auto") ?? .auto
        showDockIcon = showDockIconValue ?? true
        singleKey = SingleKey(rawValue: singleKeyValue ?? "leftControl") ?? .leftControl
        sourceLanguage = defaults.string(forKey: AppSettingKey.sourceLanguage) ?? "en"
        let defaultTarget = Self.defaultTargetLanguage()
        targetLanguage = defaults.string(forKey: AppSettingKey.targetLanguage) ?? defaultTarget
        bidirectionalTranslationEnabled = Self.loadBidirectionalTranslationEnabled(defaults: defaults)
        debugShowOcrRegion = debugShowOcrRegionValue ?? false
        continuousTranslation = continuousTranslationValue ?? true
        keepWordOverlayAfterTap = keepWordOverlayAfterTapValue ?? true

        // Load or migrate dictionary sources
        dictionarySources = Self.loadOrMigrateDictionarySources(defaults: defaults)

        // Load sentence translation sources
        sentenceTranslationSources = Self.loadOrMigrateSentenceTranslationSources(defaults: defaults)
        requestsSentenceTranslationsInParallel = defaults.bool(forKey: AppSettingKey.requestsSentenceTranslationsInParallel)
        llmProviderConfigurations = Self.loadOrMigrateLLMProviderConfigurations(defaults: defaults)
        imageTranslationSource = Self.loadImageTranslationSource(defaults: defaults)
        let savedEngine = defaults.string(forKey: AppSettingKey.localImageTranslationEngine)
        localImageTranslationEngine = savedEngine.flatMap(SentenceTranslationSource.SourceType.init(rawValue:)) ?? .native
        imageTranslationProviderConfigurations = Self.loadOrMigrateImageTranslationProviderConfigurations(defaults: defaults)

        // Load TTS providers with migration from old single ttsProvider
        let hasOldTTSKey = defaults.object(forKey: AppSettingKey.ttsProvider) != nil
        let hasNewTTSKeys = defaults.object(forKey: AppSettingKey.wordTTSProvider) != nil
            || defaults.object(forKey: AppSettingKey.sentenceTTSProvider) != nil

        if hasOldTTSKey && !hasNewTTSKeys {
            // Migrate from old single ttsProvider to two separate providers
            var oldProvider = defaults.string(forKey: AppSettingKey.ttsProvider)
            if oldProvider == "edge" { oldProvider = "bing" }
            let provider = TTSProvider(rawValue: oldProvider ?? "apple") ?? .apple
            wordTTSProvider = provider
            sentenceTTSProvider = provider
        } else {
            var wordProviderValue = defaults.string(forKey: AppSettingKey.wordTTSProvider)
            if wordProviderValue == "edge" { wordProviderValue = "bing" }
            wordTTSProvider = TTSProvider(rawValue: wordProviderValue ?? "apple") ?? .apple

            var sentenceProviderValue = defaults.string(forKey: AppSettingKey.sentenceTTSProvider)
            if sentenceProviderValue == "edge" { sentenceProviderValue = "bing" }
            sentenceTTSProvider = TTSProvider(rawValue: sentenceProviderValue ?? "apple") ?? .apple
        }
        
        // Load app language
        let appLanguageValue = defaults.string(forKey: AppSettingKey.appLanguage)
        appLanguage = AppLanguage(rawValue: appLanguageValue ?? "system") ?? .system
        
        // Load English accent preference
        let englishAccentValue = defaults.string(forKey: AppSettingKey.englishAccent)
        englishAccent = EnglishAccent(rawValue: englishAccentValue ?? "en-US") ?? .american
        
        let sentenceTranslationSettings = Self.loadSentenceTranslationSettings(defaults: defaults)
        ocrSentenceTranslationEnabled = sentenceTranslationSettings.ocrSentenceTranslationEnabled
        let doubleTapModeValue = defaults.string(forKey: AppSettingKey.doubleTapSentenceTranslationMode)
        doubleTapSentenceTranslationMode = DoubleTapSentenceTranslationMode(
            rawValue: doubleTapModeValue ?? ""
        ) ?? .manualRegion
        selectedTextTranslationEnabled = sentenceTranslationSettings.selectedTextTranslationEnabled
        let clipboardFallbackValue = defaults.object(forKey: AppSettingKey.selectedTextClipboardFallback) as? Bool
        selectedTextClipboardFallback = clipboardFallbackValue ?? true
        let hideOriginalTextValue = defaults.object(forKey: AppSettingKey.hideOriginalTextInSentenceOverlay) as? Bool
        hideOriginalTextInSentenceOverlay = hideOriginalTextValue ?? true
        showsAllSentenceTranslations = defaults.object(forKey: AppSettingKey.showsAllSentenceTranslations) as? Bool ?? true
        let fontSize = defaults.double(forKey: AppSettingKey.sentencePopupFontSize)
        sentencePopupFontSize = Self.sentencePopupFontRange.contains(fontSize) ? fontSize : 15.5
        appleTranslationStrategy = defaults.string(forKey: AppSettingKey.appleTranslationStrategy)
            .flatMap(AppleTranslationStrategy.init(rawValue:)) ?? .fast
        if let size = defaults.dictionary(forKey: AppSettingKey.sentencePopupSize),
           let width = size["width"] as? Double, width.isFinite,
           let height = size["maxHeight"] as? Double, height.isFinite {
            sentencePopupSize = SentencePopupSize(width: width, maxHeight: height)
        }
        let sentencePresentationModeValue = defaults.string(forKey: AppSettingKey.sentenceTranslationPresentationMode)
        sentenceTranslationPresentationMode = SentenceTranslationPresentationMode(
            rawValue: sentencePresentationModeValue ?? ""
        ) ?? .overlayPanel

        // Load auto update settings
        let autoCheckUpdatesValue = defaults.object(forKey: AppSettingKey.autoCheckUpdates) as? Bool
        autoCheckUpdates = autoCheckUpdatesValue ?? true

        let updateChannelValue = defaults.string(forKey: AppSettingKey.updateChannel)
        updateChannel = UpdateChannel(rawValue: updateChannelValue ?? "stable") ?? .stable
        
        #if DEBUG
        // Load debug settings (default to false)
        let debugShowChannelSelectorValue = defaults.object(forKey: AppSettingKey.debugShowChannelSelector) as? Bool
        debugShowChannelSelector = debugShowChannelSelectorValue ?? false
        #endif

        // Load learning settings
        let learningEnabledValue = defaults.object(forKey: AppSettingKey.learningEnabled) as? Bool
        learningEnabled = learningEnabledValue ?? true

        let learningMaxRecordsValue = defaults.object(forKey: AppSettingKey.learningMaxRecords) as? Int
        learningMaxRecords = learningMaxRecordsValue ?? 5000

        let learningCleanupDaysValue = defaults.object(forKey: AppSettingKey.learningCleanupDays) as? Int
        learningCleanupDays = learningCleanupDaysValue ?? 90

        let learningAutoCleanupValue = defaults.object(forKey: AppSettingKey.learningAutoCleanup) as? Bool
        learningAutoCleanup = learningAutoCleanupValue ?? true
        
        // Persist all settings to UserDefaults since didSet is NOT called during init
        persistAllSettings()
    }
    
    private func persistAllSettings() {
        defaults.set(playWordPronunciation, forKey: AppSettingKey.playWordPronunciation)
        defaults.set(playSentencePronunciation, forKey: AppSettingKey.playSentencePronunciation)
        defaults.set(copyWord, forKey: AppSettingKey.copyWord)
        defaults.set(copySentence, forKey: AppSettingKey.copySentence)
        defaults.set(launchAtLogin, forKey: AppSettingKey.launchAtLogin)
        defaults.set(showMenuBarIcon, forKey: AppSettingKey.showMenuBarIcon)
        defaults.set(menuBarIconStyle.rawValue, forKey: AppSettingKey.menuBarIconStyle)
        defaults.set(showDockIcon, forKey: AppSettingKey.showDockIcon)
        defaults.set(singleKey.rawValue, forKey: AppSettingKey.singleKey)
        defaults.set(sourceLanguage, forKey: AppSettingKey.sourceLanguage)
        defaults.set(targetLanguage, forKey: AppSettingKey.targetLanguage)
        defaults.set(bidirectionalTranslationEnabled, forKey: AppSettingKey.bidirectionalTranslationEnabled)
        defaults.set(debugShowOcrRegion, forKey: AppSettingKey.debugShowOcrRegion)
        defaults.set(continuousTranslation, forKey: AppSettingKey.continuousTranslation)
        defaults.set(keepWordOverlayAfterTap, forKey: AppSettingKey.keepWordOverlayAfterTap)
        defaults.set(wordTTSProvider.rawValue, forKey: AppSettingKey.wordTTSProvider)
        defaults.set(sentenceTTSProvider.rawValue, forKey: AppSettingKey.sentenceTTSProvider)
        defaults.set(appLanguage.rawValue, forKey: AppSettingKey.appLanguage)
        defaults.set(englishAccent.rawValue, forKey: AppSettingKey.englishAccent)
        defaults.set(ocrSentenceTranslationEnabled, forKey: AppSettingKey.ocrSentenceTranslationEnabled)
        defaults.set(
            doubleTapSentenceTranslationMode.rawValue,
            forKey: AppSettingKey.doubleTapSentenceTranslationMode
        )
        defaults.set(selectedTextTranslationEnabled, forKey: AppSettingKey.selectedTextTranslationEnabled)
        defaults.set(selectedTextClipboardFallback, forKey: AppSettingKey.selectedTextClipboardFallback)
        defaults.set(hideOriginalTextInSentenceOverlay, forKey: AppSettingKey.hideOriginalTextInSentenceOverlay)
        defaults.set(
            sentenceTranslationPresentationMode.rawValue,
            forKey: AppSettingKey.sentenceTranslationPresentationMode
        )
        saveImageTranslationSource()
        defaults.set(localImageTranslationEngine.rawValue, forKey: AppSettingKey.localImageTranslationEngine)
        defaults.set(autoCheckUpdates, forKey: AppSettingKey.autoCheckUpdates)
        defaults.set(updateChannel.rawValue, forKey: AppSettingKey.updateChannel)
        #if DEBUG
        defaults.set(debugShowChannelSelector, forKey: AppSettingKey.debugShowChannelSelector)
        #endif
        defaults.set(learningEnabled, forKey: AppSettingKey.learningEnabled)
        defaults.set(learningMaxRecords, forKey: AppSettingKey.learningMaxRecords)
        defaults.set(learningCleanupDays, forKey: AppSettingKey.learningCleanupDays)
        defaults.set(learningAutoCleanup, forKey: AppSettingKey.learningAutoCleanup)
        saveDictionarySources()
        saveSentenceTranslationSources()
        saveLLMProviderConfigurations()
        saveImageTranslationProviderConfigurations()
    }

    private static func loadOrMigrateDictionarySources(defaults: UserDefaults) -> [DictionarySource] {
        // Try to load existing sources
        if let data = defaults.data(forKey: dictionarySourcesKey),
           let sources = try? JSONDecoder().decode([DictionarySource].self, from: data) {
            let migrated = migrateDictionarySources(sources)
            persistDictionarySources(migrated, defaults: defaults)
            return migrated
        }

        let sources = defaultDictionarySources()
        persistDictionarySources(sources, defaults: defaults)
        return sources
    }

    private func saveDictionarySources() {
        Self.persistDictionarySources(dictionarySources, defaults: defaults)
    }

    var hotkeyDisplayText: String {
        singleKey.title
    }

    private static func defaultTargetLanguage() -> String {
        let supportedLanguages: Set<String> = [
            "zh-Hans",
            "zh-Hant",
            "en",
            "ja",
            "ko",
            "fr",
            "de",
            "es",
            "it",
            "pt",
            "ru",
            "ar",
            "th",
            "vi",
        ]
        
        let preferredLanguages = Locale.preferredLanguages
        guard let firstPreferred = preferredLanguages.first else {
            return "zh-Hans"
        }
        
        let locale = Locale(identifier: firstPreferred)
        let languageCode = locale.language.languageCode?.identifier ?? ""
        
        if languageCode == "zh" {
            let script = locale.language.script?.identifier
            return script == "Hant" ? "zh-Hant" : "zh-Hans"
        }
        
        if supportedLanguages.contains(languageCode) {
            return languageCode
        }

        return "zh-Hans"
    }

    static func defaultDictionarySources(ecdictInstalled: Bool) -> [DictionarySource] {
        defaultDictionarySourceDefinitions(ecdictInstalled: ecdictInstalled).map { definition in
            makeDictionarySource(type: definition.type, isEnabled: definition.isEnabled)
        }
    }

    static func migrateDictionarySources(_ sources: [DictionarySource]) -> [DictionarySource] {
        var migrated = sources.map {
            DictionarySource(
                id: $0.id,
                name: $0.type.displayName,
                type: $0.type,
                isEnabled: $0.isEnabled
            )
        }

        let existingTypes = Set(migrated.map(\.type))
        for definition in defaultDictionarySourceDefinitions(ecdictInstalled: isECDICTInstalled)
            where !existingTypes.contains(definition.type) {
            migrated.append(
                makeDictionarySource(
                    type: definition.type,
                    isEnabled: definition.isEnabled
                )
            )
        }

        return migrated
    }

    private static func defaultDictionarySources() -> [DictionarySource] {
        defaultDictionarySources(ecdictInstalled: isECDICTInstalled)
    }

    private static func defaultDictionarySourceDefinitions(
        ecdictInstalled: Bool
    ) -> [(type: DictionarySource.SourceType, isEnabled: Bool)] {
        [
            (.system, true),
            (.ecdict, ecdictInstalled),
            (.youdao, false),
            (.google, false),
            (.freeDictionaryAPI, false),
        ]
    }

    static func loadSentenceTranslationSettings(
        defaults: UserDefaults
    ) -> (ocrSentenceTranslationEnabled: Bool, selectedTextTranslationEnabled: Bool) {
        let ocrSentenceTranslationEnabledValue = defaults.object(
            forKey: AppSettingKey.ocrSentenceTranslationEnabled
        ) as? Bool
        let legacySentenceTranslationEnabledValue = defaults.object(
            forKey: AppSettingKey.legacySentenceTranslationEnabled
        ) as? Bool
        let resolvedOcrSentenceTranslationEnabled = ocrSentenceTranslationEnabledValue
            ?? legacySentenceTranslationEnabledValue
            ?? true
        let selectedTextTranslationEnabled = defaults.object(
            forKey: AppSettingKey.selectedTextTranslationEnabled
        ) as? Bool ?? true

        if ocrSentenceTranslationEnabledValue == nil {
            defaults.set(
                resolvedOcrSentenceTranslationEnabled,
                forKey: AppSettingKey.ocrSentenceTranslationEnabled
            )
        }

        return (
            ocrSentenceTranslationEnabled: resolvedOcrSentenceTranslationEnabled,
            selectedTextTranslationEnabled: selectedTextTranslationEnabled
        )
    }

    static func loadBidirectionalTranslationEnabled(defaults: UserDefaults) -> Bool {
        defaults.object(forKey: AppSettingKey.bidirectionalTranslationEnabled) as? Bool ?? true
    }

    private static func makeDictionarySource(
        type: DictionarySource.SourceType,
        isEnabled: Bool
    ) -> DictionarySource {
        DictionarySource(
            id: UUID(),
            name: type.displayName,
            type: type,
            isEnabled: isEnabled
        )
    }

    private static func persistDictionarySources(
        _ sources: [DictionarySource],
        defaults: UserDefaults
    ) {
        if let data = try? JSONEncoder().encode(sources) {
            defaults.set(data, forKey: dictionarySourcesKey)
        }
    }

    private static var isECDICTInstalled: Bool {
        FileManager.default.fileExists(atPath: OfflineDictionaryService.databaseURL.path)
    }

    // MARK: - Sentence Translation Sources

    private func saveSentenceTranslationSources() {
        Self.persistSentenceTranslationSources(sentenceTranslationSources, defaults: defaults)
    }

    private func saveLLMProviderConfigurations() {
        Self.persistLLMProviderConfigurations(llmProviderConfigurations, defaults: defaults)
    }

    private func saveImageTranslationSource() {
        defaults.set(imageTranslationSource.provider.rawValue, forKey: AppSettingKey.imageTranslationSource)
        defaults.set(imageTranslationSource.isEnabled, forKey: AppSettingKey.imageTranslationSourceEnabled)
    }

    private func saveImageTranslationProviderConfigurations() {
        Self.persistImageTranslationProviderConfigurations(imageTranslationProviderConfigurations, defaults: defaults)
    }

    private static func loadOrMigrateSentenceTranslationSources(defaults: UserDefaults) -> [SentenceTranslationSource] {
        let saved = defaults.data(forKey: sentenceTranslationSourcesKey).flatMap {
            try? JSONDecoder().decode([SentenceTranslationSource].self, from: $0)
        }

        // Remember the original setup once, before migration adds defaults or the user enables more services.
        let parallelKey = AppSettingKey.requestsSentenceTranslationsInParallel
        if defaults.object(forKey: parallelKey) == nil {
            let previouslyEnabled = Set((saved ?? []).filter(\.isEnabled).map(\.type))
            defaults.set(previouslyEnabled.count > 1, forKey: parallelKey)
        }

        let sources = saved.map(migrateSentenceTranslationSources) ?? defaultSentenceTranslationSources()
        persistSentenceTranslationSources(sources, defaults: defaults)
        return sources
    }

    static func migrateSentenceTranslationSources(
        _ sources: [SentenceTranslationSource]
    ) -> [SentenceTranslationSource] {
        var migrated: [SentenceTranslationSource] = []
        var seenTypes = Set<SentenceTranslationSource.SourceType>()

        for source in sources where !seenTypes.contains(source.type) {
            migrated.append(source)
            seenTypes.insert(source.type)
        }

        for definition in defaultSentenceTranslationSourceDefinitions()
            where !seenTypes.contains(definition.type) {
            migrated.append(
                SentenceTranslationSource(
                    id: UUID(),
                    type: definition.type,
                    isEnabled: definition.isEnabled
                )
            )
        }

        return migrated
    }

    private static func defaultSentenceTranslationSources() -> [SentenceTranslationSource] {
        defaultSentenceTranslationSourceDefinitions().map {
            SentenceTranslationSource(id: UUID(), type: $0.type, isEnabled: $0.isEnabled)
        }
    }

    private static func defaultSentenceTranslationSourceDefinitions() -> [
        (type: SentenceTranslationSource.SourceType, isEnabled: Bool)
    ] {
        let useNative: Bool
        if #available(macOS 15.0, *) {
            useNative = true
        } else {
            useNative = false
        }
        return [
            (.native, useNative),
            (.google, false),
            (.bing, false),
            (.youdao, !useNative),
        ] + SentenceTranslationSource.SourceType.llmProviderTypes.map { ($0, false) }
    }

    private static func persistSentenceTranslationSources(
        _ sources: [SentenceTranslationSource],
        defaults: UserDefaults
    ) {
        if let data = try? JSONEncoder().encode(sources) {
            defaults.set(data, forKey: sentenceTranslationSourcesKey)
        }
    }

    private static func persistLLMProviderConfigurations(
        _ configurations: [LLMProviderConfiguration],
        defaults: UserDefaults
    ) {
        if let data = try? JSONEncoder().encode(configurations) {
            defaults.set(data, forKey: llmProviderConfigurationsKey)
        }
    }

    private static func loadOrMigrateLLMProviderConfigurations(
        defaults: UserDefaults
    ) -> [LLMProviderConfiguration] {
        if let data = defaults.data(forKey: llmProviderConfigurationsKey),
           let configurations = try? JSONDecoder().decode([LLMProviderConfiguration].self, from: data) {
            let migrated = migrateLLMProviderConfigurations(configurations)
            persistLLMProviderConfigurations(migrated, defaults: defaults)
            return migrated
        }

        let configurations = defaultLLMProviderConfigurations()
        persistLLMProviderConfigurations(configurations, defaults: defaults)
        return configurations
    }

    static func migrateLLMProviderConfigurations(
        _ configurations: [LLMProviderConfiguration]
    ) -> [LLMProviderConfiguration] {
        var result: [LLMProviderConfiguration] = []
        var seenTypes = Set<SentenceTranslationSource.SourceType>()

        for provider in SentenceTranslationSource.SourceType.llmProviderTypes {
            let existing = configurations.first {
                $0.provider == provider && !seenTypes.contains($0.provider)
            }
            let configuration = existing ?? LLMProviderConfiguration.defaultConfiguration(for: provider)
            let zhipuRegion = provider == .zhipu
                ? (configuration.zhipuRegion ?? ZhipuAPIRegion.region(for: configuration.baseURL) ?? .domestic)
                : nil
            result.append(
                LLMProviderConfiguration(
                    provider: provider,
                    model: configuration.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? provider.defaultLLMModel
                        : configuration.model,
                    baseURL: configuration.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ? provider.defaultLLMBaseURL(region: zhipuRegion)
                        : configuration.baseURL,
                    zhipuRegion: zhipuRegion
                )
            )
            seenTypes.insert(provider)
        }

        return result
    }

    static func defaultLLMProviderConfigurations() -> [LLMProviderConfiguration] {
        SentenceTranslationSource.SourceType.llmProviderTypes.map {
            LLMProviderConfiguration.defaultConfiguration(for: $0)
        }
    }

    func llmProviderConfiguration(
        for provider: SentenceTranslationSource.SourceType
    ) -> LLMProviderConfiguration {
        guard provider.isLLMProvider else {
            return LLMProviderConfiguration(provider: provider)
        }

        return llmProviderConfigurations.first { $0.provider == provider }
            ?? LLMProviderConfiguration.defaultConfiguration(for: provider)
    }

    func updateLLMProviderConfiguration(
        for provider: SentenceTranslationSource.SourceType,
        model: String,
        baseURL: String,
        zhipuRegion: ZhipuAPIRegion? = nil
    ) {
        guard provider.isLLMProvider else { return }

        var configurations = llmProviderConfigurations
        let currentConfiguration = llmProviderConfiguration(for: provider)
        let resolvedZhipuRegion = provider == .zhipu
            ? (zhipuRegion ?? currentConfiguration.zhipuRegion ?? ZhipuAPIRegion.region(for: baseURL) ?? .domestic)
            : nil
        let configuration = LLMProviderConfiguration(
            provider: provider,
            model: model,
            baseURL: baseURL,
            zhipuRegion: resolvedZhipuRegion
        )

        if let index = configurations.firstIndex(where: { $0.provider == provider }) {
            configurations[index] = configuration
        } else {
            configurations.append(configuration)
        }

        // Migration fills empty fields on load. During editing, let the user clear and retype them.
        llmProviderConfigurations = configurations
    }

    func resetLLMProviderConfiguration(for provider: SentenceTranslationSource.SourceType) {
        guard provider.isLLMProvider else { return }

        updateLLMProviderConfiguration(
            for: provider,
            model: provider.defaultLLMModel,
            baseURL: provider.defaultLLMBaseURL,
            zhipuRegion: provider == .zhipu ? .domestic : nil
        )
    }

    // MARK: - Image Translation

    private static func loadImageTranslationSource(defaults: UserDefaults) -> ImageTranslationSource {
        let providerValue = defaults.string(forKey: AppSettingKey.imageTranslationSource)
        let provider = ImageTranslationProvider(rawValue: providerValue ?? "") ?? .baidu
        let isEnabled = defaults.object(forKey: AppSettingKey.imageTranslationSourceEnabled) as? Bool ?? false
        let source = ImageTranslationSource(provider: provider, isEnabled: isEnabled)
        defaults.set(source.provider.rawValue, forKey: AppSettingKey.imageTranslationSource)
        defaults.set(source.isEnabled, forKey: AppSettingKey.imageTranslationSourceEnabled)
        return source
    }

    private static func loadOrMigrateImageTranslationProviderConfigurations(
        defaults: UserDefaults
    ) -> [ImageTranslationProviderConfiguration] {
        if let data = defaults.data(forKey: imageTranslationProviderConfigurationsKey),
           let configurations = try? JSONDecoder().decode([ImageTranslationProviderConfiguration].self, from: data) {
            let migrated = migrateImageTranslationProviderConfigurations(configurations)
            persistImageTranslationProviderConfigurations(migrated, defaults: defaults)
            return migrated
        }

        let configurations = defaultImageTranslationProviderConfigurations()
        persistImageTranslationProviderConfigurations(configurations, defaults: defaults)
        return configurations
    }

    static func migrateImageTranslationProviderConfigurations(
        _ configurations: [ImageTranslationProviderConfiguration]
    ) -> [ImageTranslationProviderConfiguration] {
        var result: [ImageTranslationProviderConfiguration] = []
        var seenProviders = Set<ImageTranslationProvider>()

        for provider in ImageTranslationProvider.allCases {
            let existing = configurations.first {
                $0.provider == provider && !seenProviders.contains($0.provider)
            }
            let configuration = existing ?? ImageTranslationProviderConfiguration.defaultConfiguration(for: provider)
            result.append(
                ImageTranslationProviderConfiguration(
                    provider: provider,
                    appID: configuration.appID,
                    endpoint: Self.migratedImageTranslationEndpoint(
                        configuration.endpoint,
                        provider: provider
                    )
                )
            )
            seenProviders.insert(provider)
        }

        return result
    }

    private static func migratedImageTranslationEndpoint(
        _ endpoint: String,
        provider: ImageTranslationProvider
    ) -> String {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return provider.defaultEndpoint
        }

        switch provider {
        case .baidu where trimmed == "https://fanyi-api.baidu.com/api/trans/sdk/picture":
            return provider.defaultEndpoint
        default:
            return endpoint
        }
    }

    static func defaultImageTranslationProviderConfigurations() -> [ImageTranslationProviderConfiguration] {
        ImageTranslationProvider.allCases.map {
            ImageTranslationProviderConfiguration.defaultConfiguration(for: $0)
        }
    }

    private static func persistImageTranslationProviderConfigurations(
        _ configurations: [ImageTranslationProviderConfiguration],
        defaults: UserDefaults
    ) {
        // Local rendering has no endpoint. Keep the saved array readable by Baidu-only builds.
        if let data = try? JSONEncoder().encode(configurations.filter { $0.provider != .local }) {
            defaults.set(data, forKey: imageTranslationProviderConfigurationsKey)
        }
    }

    func imageTranslationProviderConfiguration(
        for provider: ImageTranslationProvider
    ) -> ImageTranslationProviderConfiguration {
        imageTranslationProviderConfigurations.first { $0.provider == provider }
            ?? ImageTranslationProviderConfiguration.defaultConfiguration(for: provider)
    }

    func updateImageTranslationSource(
        provider: ImageTranslationProvider,
        isEnabled: Bool
    ) {
        imageTranslationSource = ImageTranslationSource(provider: provider, isEnabled: isEnabled)
    }

    func updateImageTranslationProviderConfiguration(
        for provider: ImageTranslationProvider,
        appID: String,
        endpoint: String
    ) {
        var configurations = imageTranslationProviderConfigurations
        let configuration = ImageTranslationProviderConfiguration(
            provider: provider,
            appID: appID,
            endpoint: endpoint
        )

        if let index = configurations.firstIndex(where: { $0.provider == provider }) {
            configurations[index] = configuration
        } else {
            configurations.append(configuration)
        }

        imageTranslationProviderConfigurations = Self.migrateImageTranslationProviderConfigurations(configurations)
    }

    func resetImageTranslationProviderConfiguration(for provider: ImageTranslationProvider) {
        updateImageTranslationProviderConfiguration(
            for: provider,
            appID: "",
            endpoint: provider.defaultEndpoint
        )
        ImageTranslationCredentialStore.deleteSecret(for: provider)
    }
}
