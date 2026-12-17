import XCTest
@testable import SnapTra_Translator

@MainActor
final class LookupLanguagePairTests: XCTestCase {
    func testFixedLanguagePairPreservesIdentifiers() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "ja")

        XCTAssertEqual(pair.sourceIdentifier, "en")
        XCTAssertEqual(pair.targetIdentifier, "ja")
    }

    func testSameLanguageDetection() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "en")
        XCTAssertTrue(pair.isSameLanguage)
    }

    func testDifferentLanguageDetection() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        XCTAssertFalse(pair.isSameLanguage)
    }
}

@MainActor
final class SettingsStoreMigrationTests: XCTestCase {
    private var isolatedSuiteName: String?
    private let testKeys: [String] = [
        AppSettingKey.playPronunciation,
        AppSettingKey.playWordPronunciation,
        AppSettingKey.playSentencePronunciation,
        AppSettingKey.copyWord,
        AppSettingKey.copySentence,
        AppSettingKey.launchAtLogin,
        AppSettingKey.showMenuBarIcon,
        AppSettingKey.menuBarIconStyle,
        AppSettingKey.showDockIcon,
        AppSettingKey.singleKey,
        AppSettingKey.sourceLanguage,
        AppSettingKey.targetLanguage,
        AppSettingKey.bidirectionalTranslationEnabled,
        AppSettingKey.debugShowOcrRegion,
        AppSettingKey.continuousTranslation,
        AppSettingKey.keepWordOverlayAfterTap,
        AppSettingKey.wordTTSProvider,
        AppSettingKey.sentenceTTSProvider,
        AppSettingKey.appLanguage,
        AppSettingKey.englishAccent,
        AppSettingKey.legacySentenceTranslationEnabled,
        AppSettingKey.ocrSentenceTranslationEnabled,
        AppSettingKey.doubleTapSentenceTranslationMode,
        AppSettingKey.selectedTextTranslationEnabled,
        AppSettingKey.hideOriginalTextInSentenceOverlay,
        AppSettingKey.showsAllSentenceTranslations,
        AppSettingKey.requestsSentenceTranslationsInParallel,
        AppSettingKey.sentenceTranslationPresentationMode,
        AppSettingKey.imageTranslationSource,
        AppSettingKey.imageTranslationSourceEnabled,
        AppSettingKey.localImageTranslationEngine,
        AppSettingKey.autoCheckUpdates,
        AppSettingKey.updateChannel,
        AppSettingKey.debugShowChannelSelector,
        AppSettingKey.learningEnabled,
        AppSettingKey.learningMaxRecords,
        AppSettingKey.learningCleanupDays,
        AppSettingKey.learningAutoCleanup,
        "dictionarySources",
        "sentenceTranslationSources",
        "llmProviderConfigurations",
        "imageTranslationProviderConfigurations",
    ]

    private func makeDefaults(testName: String = #function) -> UserDefaults {
        let suiteName = "SettingsStoreMigrationTests.\(testName)"
        isolatedSuiteName = suiteName
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        reset(defaults)
        return defaults
    }

    override func tearDown() {
        // The test target is app-hosted, so .standard is the real app domain.
        if let isolatedSuiteName,
           let defaults = UserDefaults(suiteName: isolatedSuiteName) {
            defaults.removePersistentDomain(forName: isolatedSuiteName)
        }
        isolatedSuiteName = nil
        super.tearDown()
    }

    private func reset(_ defaults: UserDefaults) {
        for key in testKeys {
            defaults.removeObject(forKey: key)
        }
    }

    func testSentencePopupPreferencesPersistAndReturnToAutomaticSize() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertNil(settings.sentencePopupSize)
        XCTAssertEqual(settings.sentencePopupFontSize, 15.5)

        let size = SentencePopupSize(width: 520, maxHeight: 260)
        settings.sentencePopupSize = size
        settings.sentencePopupFontSize = 18
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(restored.sentencePopupSize, size)
        XCTAssertEqual(restored.sentencePopupFontSize, 18)

        restored.sentencePopupSize = nil
        XCTAssertNil(SettingsStore(defaults: defaults, loginItemStatus: false).sentencePopupSize)
    }

    func testSentenceComparisonDefaultsToExpandedAndRestoresTheLastChoice() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertTrue(settings.showsAllSentenceTranslations)

        settings.showsAllSentenceTranslations = false
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertFalse(restored.showsAllSentenceTranslations)

        restored.showsAllSentenceTranslations = true
        XCTAssertTrue(SettingsStore(defaults: defaults, loginItemStatus: false).showsAllSentenceTranslations)
    }

    func testAppleTranslationStrategyDefaultsToFastAndRemembersQualityPreference() {
        let defaults = makeDefaults()
        defaults.set("unknown", forKey: AppSettingKey.appleTranslationStrategy)
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(settings.appleTranslationStrategy, .fast)
        settings.appleTranslationStrategy = .qualityPreferred
        XCTAssertEqual(SettingsStore(defaults: defaults, loginItemStatus: false).appleTranslationStrategy, .qualityPreferred)
    }

    func testDefaultDictionarySources() {
        let sources = SettingsStore.defaultDictionarySources(ecdictInstalled: false)

        XCTAssertEqual(
            sources.map(\.type),
            [.system, .ecdict, .youdao, .google, .freeDictionaryAPI]
        )
        XCTAssertTrue(sources.contains { $0.type == .system && $0.isEnabled })
        XCTAssertFalse(sources.contains { $0.type == .youdao && $0.isEnabled })
        XCTAssertFalse(sources.contains { $0.type == .google && $0.isEnabled })
        XCTAssertFalse(sources.contains { $0.type == .freeDictionaryAPI && $0.isEnabled })
    }

    func testMigrationPreservesSources() {
        let existing: [DictionarySource] = [
            DictionarySource(id: UUID(), name: "System Dictionary", type: .system, isEnabled: true),
            DictionarySource(id: UUID(), name: "Advanced Dictionary", type: .ecdict, isEnabled: false),
        ]
        let migrated = SettingsStore.migrateDictionarySources(existing)

        XCTAssertEqual(
            migrated.map(\.type),
            [.system, .ecdict, .youdao, .google, .freeDictionaryAPI]
        )
        XCTAssertTrue(migrated[0].isEnabled)
        XCTAssertFalse(migrated[1].isEnabled)
        XCTAssertFalse(migrated[2].isEnabled)
        XCTAssertFalse(migrated[3].isEnabled)
        XCTAssertFalse(migrated[4].isEnabled)
    }

    func testSentenceTranslationSourceMigrationAppendsLLMProvidersDisabled() {
        let existing: [SentenceTranslationSource] = [
            SentenceTranslationSource(id: UUID(), type: .native, isEnabled: true),
            SentenceTranslationSource(id: UUID(), type: .google, isEnabled: true),
            SentenceTranslationSource(id: UUID(), type: .youdao, isEnabled: false),
        ]

        let migrated = SettingsStore.migrateSentenceTranslationSources(existing)

        XCTAssertEqual(Array(migrated.prefix(existing.count)), existing)
        XCTAssertEqual(migrated.filter { $0.type == .magpie }.map(\.isEnabled), [false])
        XCTAssertEqual(SettingsStore.migrateSentenceTranslationSources(migrated), migrated)
        XCTAssertEqual(
            migrated.filter { $0.type.isLLMProvider }.map(\.type),
            SentenceTranslationSource.SourceType.llmProviderTypes
        )
        XCTAssertTrue(migrated.filter { $0.type.isLLMProvider }.allSatisfy { !$0.isEnabled })
    }

    func testNewUsersOnlyRequestTheFirstEnabledSourceAfterAddingServicesAndRelaunching() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertFalse(settings.requestsSentenceTranslationsInParallel)
        XCTAssertEqual(settings.initialSentenceTranslationSources.count, 1)
        settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .google, isEnabled: false),
            .init(id: UUID(), type: .bing, isEnabled: true),
            .init(id: UUID(), type: .native, isEnabled: true),
        ]
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertFalse(restored.requestsSentenceTranslationsInParallel)
        XCTAssertEqual(restored.initialSentenceTranslationSources.map(\.type), [.bing])
        restored.showsAllSentenceTranslations.toggle()
        XCTAssertEqual(restored.initialSentenceTranslationSources.map(\.type), [.bing])
        restored.requestsSentenceTranslationsInParallel = true
        XCTAssertEqual(restored.initialSentenceTranslationSources.map(\.type), [.bing, .native])
    }

    func testExistingParallelSetupIsPreservedUntilTheUserExplicitlyChangesIt() throws {
        let defaults = makeDefaults()
        let sources: [SentenceTranslationSource] = [
            .init(id: UUID(), type: .native, isEnabled: true),
            .init(id: UUID(), type: .youdao, isEnabled: true),
        ]
        defaults.set(try JSONEncoder().encode(sources), forKey: "sentenceTranslationSources")
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertTrue(settings.requestsSentenceTranslationsInParallel)
        XCTAssertEqual(settings.initialSentenceTranslationSources, sources)
        settings.requestsSentenceTranslationsInParallel = false
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(restored.initialSentenceTranslationSources.map(\.type), [.native])
    }

    func testServicesAddedByMigrationDoNotEnableParallelRequests() throws {
        let defaults = makeDefaults()
        let saved = [SentenceTranslationSource(id: UUID(), type: .bing, isEnabled: true)]
        defaults.set(try JSONEncoder().encode(saved), forKey: "sentenceTranslationSources")
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertFalse(settings.requestsSentenceTranslationsInParallel)
        XCTAssertEqual(settings.initialSentenceTranslationSources, saved)
    }

    func testLocalModeFiltersInitialRequestsAndComparisonChoicesEvenInParallel() {
        let settings = SettingsStore(defaults: makeDefaults(), loginItemStatus: false)
        settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .bing, isEnabled: true),
            .init(id: UUID(), type: .native, isEnabled: true),
            .init(id: UUID(), type: .ollama, isEnabled: true),
            .init(id: UUID(), type: .magpie, isEnabled: true),
        ]
        let content = ParagraphOverlayContent(
            originalText: "Please charge the battery.",
            translationState: .loading,
            sourceLanguageIdentifier: "en",
            selectedTargetLanguageIdentifier: "zh-Hans"
        )
        XCTAssertEqual(
            content.unrequestedSources(in: settings.availableSentenceSources).map(\.type),
            [.bing, .ollama, .magpie]
        )
        settings.localQueriesOnly = true
        for parallel in [false, true] {
            settings.requestsSentenceTranslationsInParallel = parallel
            XCTAssertEqual(settings.initialSentenceTranslationSources.map(\.type), [.native])
            XCTAssertTrue(content.unrequestedSources(in: settings.availableSentenceSources).isEmpty)
        }
        settings.sentenceTranslationSources[1].isEnabled = false
        XCTAssertTrue(settings.initialSentenceTranslationSources.isEmpty)
        settings.localQueriesOnly = false
        XCTAssertEqual(settings.availableSentenceSources.filter(\.isEnabled).map(\.type), [.bing, .ollama, .magpie])
    }

    func testZhipuProviderNameUsesLocalizedEnglishDisplayName() {
        let localizationManager = LocalizationManager.shared
        localizationManager.setLanguage(.english)
        defer { localizationManager.setLanguage(.system) }

        XCTAssertEqual(SentenceTranslationSource.SourceType.zhipu.displayName, "Zhipu")
    }

    func testDefaultLLMProviderConfigurations() {
        let configurations = SettingsStore.defaultLLMProviderConfigurations()

        XCTAssertEqual(
            configurations.map(\.provider),
            SentenceTranslationSource.SourceType.llmProviderTypes
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .openAI }?.baseURL,
            "https://api.openai.com/v1"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .anthropic }?.model,
            "claude-haiku-4-5"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .gemini }?.model,
            "gemini-3.5-flash"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .deepSeek }?.model,
            "deepseek-v4-flash"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .zhipu }?.model,
            "glm-4.7-flash"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .zhipu }?.baseURL,
            "https://open.bigmodel.cn/api/paas/v4"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .zhipu }?.zhipuRegion,
            .domestic
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .ollama }?.baseURL,
            "http://localhost:11434/v1"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .omlx }?.baseURL,
            "http://localhost:8000/v1"
        )
    }

    func testLLMProviderConfigurationMigrationPreservesCustomValuesAndFillsMissingProviders() {
        let existing = [
            LLMProviderConfiguration(
                provider: .openAI,
                model: "custom-model",
                baseURL: "https://proxy.example/v1"
            ),
        ]

        let migrated = SettingsStore.migrateLLMProviderConfigurations(existing)

        XCTAssertEqual(
            migrated.map(\.provider),
            SentenceTranslationSource.SourceType.llmProviderTypes
        )
        XCTAssertEqual(migrated.first { $0.provider == .openAI }?.model, "custom-model")
        XCTAssertEqual(migrated.first { $0.provider == .openAI }?.baseURL, "https://proxy.example/v1")
        XCTAssertEqual(migrated.first { $0.provider == .gemini }?.baseURL, "https://generativelanguage.googleapis.com/v1beta")
        XCTAssertEqual(migrated.first { $0.provider == .zhipu }?.model, "glm-4.7-flash")
        XCTAssertEqual(migrated.first { $0.provider == .zhipu }?.baseURL, "https://open.bigmodel.cn/api/paas/v4")
        XCTAssertEqual(migrated.first { $0.provider == .zhipu }?.zhipuRegion, .domestic)
        XCTAssertEqual(migrated.first { $0.provider == .magpie }?.baseURL, "http://127.0.0.1:3425/v1")
        XCTAssertEqual(migrated.first { $0.provider == .magpie }?.model, "")
    }

    func testModelCanBeClearedAndReplacedManuallyForEveryProvider() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        for provider in SentenceTranslationSource.SourceType.llmProviderTypes {
            let baseURL = "https://proxy.example/\(provider.rawValue)/v1"
            settings.updateLLMProviderConfiguration(for: provider, model: "picked", baseURL: baseURL)
            settings.updateLLMProviderConfiguration(for: provider, model: "", baseURL: baseURL)
            XCTAssertEqual(settings.llmProviderConfiguration(for: provider).model, "")
            settings.updateLLMProviderConfiguration(for: provider, model: "custom/\(provider.rawValue)", baseURL: baseURL)
        }

        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        for provider in SentenceTranslationSource.SourceType.llmProviderTypes {
            let configuration = restored.llmProviderConfiguration(for: provider)
            XCTAssertEqual(configuration.model, "custom/\(provider.rawValue)")
            XCTAssertEqual(configuration.baseURL, "https://proxy.example/\(provider.rawValue)/v1")
        }
    }

    func testMagpieDefaultsToDisabledWithAnOptionalAPIKeyAndNoPreselectedModel() throws {
        let settings = SettingsStore(defaults: makeDefaults(), loginItemStatus: false)
        let magpie = try XCTUnwrap(settings.sentenceTranslationSources.first { $0.type == .magpie })

        XCTAssertFalse(magpie.isEnabled)
        XCTAssertEqual(magpie.displayName, "Magpie")
        XCTAssertTrue(magpie.type.isLLMProvider)
        XCTAssertFalse(magpie.type.requiresAPIKey)
        XCTAssertTrue(magpie.type.acceptsOptionalAPIKey)
        let configuration = try XCTUnwrap(settings.llmProviderConfigurations.first { $0.provider == .magpie })
        XCTAssertEqual(configuration.baseURL, "http://127.0.0.1:3425/v1")
        XCTAssertEqual(configuration.model, "")
    }

    func testMagpieRestoresSourcePriorityAndCustomGatewaySettings() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        let sources: [SentenceTranslationSource] = [
            .init(id: UUID(), type: .magpie, isEnabled: true),
            .init(id: UUID(), type: .google, isEnabled: false),
            .init(id: UUID(), type: .native, isEnabled: true),
        ]
        settings.sentenceTranslationSources = sources
        settings.updateLLMProviderConfiguration(
            for: .magpie,
            model: "custom-model",
            baseURL: "https://gateway.example/custom/v1"
        )

        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(Array(restored.sentenceTranslationSources.prefix(sources.count)), sources)
        XCTAssertEqual(restored.initialSentenceTranslationSources.map(\.type), [.magpie])
        XCTAssertEqual(restored.llmProviderConfiguration(for: .magpie).model, "custom-model")
        XCTAssertEqual(restored.llmProviderConfiguration(for: .magpie).baseURL, "https://gateway.example/custom/v1")
        XCTAssertEqual(restored.sentenceDestination(.magpie), "Magpie · gateway.example")

        restored.resetLLMProviderConfiguration(for: .magpie)
        XCTAssertEqual(restored.llmProviderConfiguration(for: .magpie), .defaultConfiguration(for: .magpie))
    }

    func testZhipuConfigurationInfersInternationalRegionFromBaseURL() {
        let existing = [
            LLMProviderConfiguration(
                provider: .zhipu,
                model: "glm-custom",
                baseURL: "https://api.z.ai/api/paas/v4"
            ),
        ]

        let migrated = SettingsStore.migrateLLMProviderConfigurations(existing)
        let zhipu = migrated.first { $0.provider == .zhipu }

        XCTAssertEqual(zhipu?.model, "glm-custom")
        XCTAssertEqual(zhipu?.baseURL, "https://api.z.ai/api/paas/v4")
        XCTAssertEqual(zhipu?.zhipuRegion, .international)
    }

    func testLegacySentenceTranslationSettingMigratesToOcrSentenceToggle() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: AppSettingKey.legacySentenceTranslationEnabled)

        let settings = SettingsStore.loadSentenceTranslationSettings(defaults: defaults)

        XCTAssertFalse(settings.ocrSentenceTranslationEnabled)
        XCTAssertEqual(
            defaults.object(forKey: AppSettingKey.ocrSentenceTranslationEnabled) as? Bool,
            false
        )
    }

    func testSelectedTextTranslationDefaultsToEnabled() {
        let defaults = makeDefaults()

        let settings = SettingsStore.loadSentenceTranslationSettings(defaults: defaults)

        XCTAssertTrue(settings.selectedTextTranslationEnabled)
    }

    func testDoubleTapSentenceTranslationModeDefaultsToManualRegion() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.doubleTapSentenceTranslationMode, .manualRegion)
        XCTAssertEqual(
            defaults.string(forKey: AppSettingKey.doubleTapSentenceTranslationMode),
            DoubleTapSentenceTranslationMode.manualRegion.rawValue
        )
    }

    func testLoadsPersistedDoubleTapSentenceTranslationMode() {
        let defaults = makeDefaults()
        defaults.set(
            DoubleTapSentenceTranslationMode.manualRegion.rawValue,
            forKey: AppSettingKey.doubleTapSentenceTranslationMode
        )

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.doubleTapSentenceTranslationMode, .manualRegion)
    }

    func testDoubleTapSentenceTranslationModeUsesCompactEnglishLabels() {
        let localizationManager = LocalizationManager.shared
        localizationManager.setLanguage(.english)
        defer { localizationManager.setLanguage(.system) }

        XCTAssertEqual(DoubleTapSentenceTranslationMode.cursorParagraph.displayName, "Under Cursor")
        XCTAssertEqual(DoubleTapSentenceTranslationMode.manualRegion.displayName, "Manual Selection")
    }

    func testTranslationRangeSubtitleExplainsDoubleTapSentenceScope() {
        let localizationManager = LocalizationManager.shared
        defer { localizationManager.setLanguage(.system) }

        localizationManager.setLanguage(.english)
        XCTAssertEqual(L("Used for double-tap sentence translation"), "Used for double-tap sentence translation")

        localizationManager.setLanguage(.chineseSimplified)
        XCTAssertEqual(L("Used for double-tap sentence translation"), "用于双击句子翻译")
    }

    func testBidirectionalTranslationDefaultsToEnabled() {
        let defaults = makeDefaults()

        let isEnabled = SettingsStore.loadBidirectionalTranslationEnabled(defaults: defaults)

        XCTAssertTrue(isEnabled)
    }

    func testLearningDefaultsToEnabled() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertTrue(settings.learningEnabled)
        XCTAssertEqual(
            defaults.object(forKey: AppSettingKey.learningEnabled) as? Bool,
            true
        )
    }

    func testLoadsPersistedLearningEnabledSetting() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: AppSettingKey.learningEnabled)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertFalse(settings.learningEnabled)
    }

    func testMenuBarIconStyleDefaultsToAuto() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.menuBarIconStyle, .auto)
        XCTAssertEqual(defaults.string(forKey: AppSettingKey.menuBarIconStyle), MenuBarIconStyle.auto.rawValue)
    }

    func testLoadsPersistedMenuBarIconStyle() {
        let defaults = makeDefaults()
        defaults.set(MenuBarIconStyle.black.rawValue, forKey: AppSettingKey.menuBarIconStyle)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.menuBarIconStyle, .black)
    }

    func testLoadsPersistedBidirectionalTranslationSetting() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: AppSettingKey.bidirectionalTranslationEnabled)

        let isEnabled = SettingsStore.loadBidirectionalTranslationEnabled(defaults: defaults)
        XCTAssertTrue(isEnabled)
    }

    func testHideOriginalTextInSentenceOverlayDefaultsToEnabled() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertTrue(settings.hideOriginalTextInSentenceOverlay)
        XCTAssertEqual(
            defaults.object(forKey: AppSettingKey.hideOriginalTextInSentenceOverlay) as? Bool,
            true
        )
    }

    func testLoadsPersistedHideOriginalTextInSentenceOverlaySetting() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: AppSettingKey.hideOriginalTextInSentenceOverlay)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertTrue(settings.hideOriginalTextInSentenceOverlay)
    }

    func testSentenceTranslationPresentationModeDefaultsToOverlayPanel() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.sentenceTranslationPresentationMode, .overlayPanel)
        XCTAssertEqual(
            defaults.string(forKey: AppSettingKey.sentenceTranslationPresentationMode),
            SentenceTranslationPresentationMode.overlayPanel.rawValue
        )
    }

    func testLoadsPersistedSentenceTranslationPresentationMode() {
        let defaults = makeDefaults()
        defaults.set(
            SentenceTranslationPresentationMode.inPlace.rawValue,
            forKey: AppSettingKey.sentenceTranslationPresentationMode
        )

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.sentenceTranslationPresentationMode, .inPlace)
    }

    func testSentenceTranslationPresentationModeIncludesImageTranslation() {
        let localizationManager = LocalizationManager.shared
        localizationManager.setLanguage(.english)
        defer { localizationManager.setLanguage(.system) }

        XCTAssertTrue(SentenceTranslationPresentationMode.allCases.contains(.imageTranslation))
        XCTAssertEqual(SentenceTranslationPresentationMode.imageTranslation.displayName, "Image Translation")
    }

    func testTemporaryDisplayIsDistinctFromWritingToSelection() {
        let localizationManager = LocalizationManager.shared
        defer { localizationManager.setLanguage(.system) }

        localizationManager.setLanguage(.english)
        XCTAssertEqual(SentenceTranslationPresentationMode.inPlace.displayName, "In place (document unchanged)")
        XCTAssertEqual(L("Replace Original"), "Replace Selection with Translation (Beta)")

        localizationManager.setLanguage(.chineseSimplified)
        XCTAssertEqual(SentenceTranslationPresentationMode.inPlace.displayName, "原位显示（不改文档）")
        XCTAssertEqual(L("Replace Original"), "用译文替换选区（Beta）")
    }

    func testImageTranslationSourceDefaultsToDisabledBaidu() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.imageTranslationSource.provider, .baidu)
        XCTAssertFalse(settings.imageTranslationSource.isEnabled)
        XCTAssertEqual(settings.localImageTranslationEngine, .native)
        XCTAssertEqual(
            defaults.string(forKey: AppSettingKey.imageTranslationSource),
            ImageTranslationProvider.baidu.rawValue
        )
    }

    func testLocalImageEnginePersistsWithoutReplacingBaiduSettings() throws {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.updateImageTranslationProviderConfiguration(
            for: .baidu, appID: "existing", endpoint: "https://proxy.example/picture"
        )
        let original = settings.imageTranslationProviderConfiguration(for: .baidu)
        settings.updateImageTranslationSource(provider: .local, isEnabled: true)
        settings.localImageTranslationEngine = .omlx

        let data = try XCTUnwrap(defaults.data(forKey: "imageTranslationProviderConfigurations"))
        let saved = try JSONDecoder().decode([ImageTranslationProviderConfiguration].self, from: data)
        XCTAssertEqual(saved, [original])

        let reloaded = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(reloaded.imageTranslationSource, ImageTranslationSource(provider: .local, isEnabled: true))
        XCTAssertEqual(reloaded.localImageTranslationEngine, .omlx)
        XCTAssertEqual(reloaded.imageTranslationProviderConfiguration(for: .baidu), original)
    }

    func testLocalImageSelectionSharesServiceOrderButIgnoresSentenceRequestMode() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .bing, isEnabled: true),
            .init(id: UUID(), type: .omlx, isEnabled: false),
            .init(id: UUID(), type: .magpie, isEnabled: true),
            .init(id: UUID(), type: .youdao, isEnabled: true),
        ]
        settings.updateLLMProviderConfiguration(for: .magpie, model: "omlx/Hy-MT3", baseURL: "http://127.0.0.1:3425/v1")
        settings.localImageTranslationEngine = .magpie
        for parallel in [false, true] {
            settings.requestsSentenceTranslationsInParallel = parallel
            XCTAssertEqual(settings.availableLocalImageEngines, [.bing, .magpie, .youdao])
            XCTAssertEqual(settings.initialSentenceTranslationSources.map(\.type), parallel ? [.bing, .magpie, .youdao] : [.bing])
            XCTAssertEqual(settings.localImageTextService?.provider, .magpie)
            XCTAssertEqual(settings.localImageTextService?.configuration?.model, "omlx/Hy-MT3")
        }

        settings.sentenceTranslationSources.swapAt(0, 3)
        XCTAssertEqual(settings.availableLocalImageEngines, [.youdao, .magpie, .bing])
        settings.sentenceTranslationSources[2].isEnabled = false
        XCTAssertEqual(settings.availableLocalImageEngines, [.youdao, .bing])
        XCTAssertNil(settings.localImageTextService)

        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(restored.localImageTranslationEngine, .magpie)
        XCTAssertNil(restored.localImageTextService)
        restored.sentenceTranslationSources[2].isEnabled = true
        XCTAssertEqual(restored.localImageTextService?.configuration, restored.llmProviderConfiguration(for: .magpie))
        restored.updateLLMProviderConfiguration(for: .magpie, model: "group", baseURL: "https://gateway.example/v1")
        XCTAssertEqual(restored.localImageTextService?.configuration?.model, "group")
        XCTAssertEqual(restored.localImageTextService?.configuration?.baseURL, "https://gateway.example/v1")
    }

    func testLocalImageWebServicesAndAppleRequireExplicitEnablement() {
        let settings = SettingsStore(defaults: makeDefaults(), loginItemStatus: false)
        for engine in [SentenceTranslationSource.SourceType.google, .bing, .youdao] {
            settings.sentenceTranslationSources = [.init(id: UUID(), type: engine, isEnabled: true)]
            settings.localImageTranslationEngine = engine
            XCTAssertEqual(settings.localImageTextService?.provider, engine)
            XCTAssertNil(settings.localImageTextService?.configuration)
            settings.localQueriesOnly = true
            XCTAssertTrue(settings.availableLocalImageEngines.isEmpty)
            XCTAssertNil(settings.localImageTextService)
            settings.localQueriesOnly = false
        }

        settings.localQueriesOnly = true
        settings.sentenceTranslationSources.append(.init(id: UUID(), type: .native, isEnabled: true))
        XCTAssertNil(settings.localImageTextService)
        settings.localImageTranslationEngine = .native
        if #available(macOS 15.0, *) {
            XCTAssertEqual(settings.availableLocalImageEngines, [.native])
            XCTAssertEqual(settings.localImageTextService?.provider, .native)
            XCTAssertNil(settings.localImageTextService?.configuration)
        } else {
            XCTAssertTrue(settings.availableLocalImageEngines.isEmpty)
            XCTAssertNil(settings.localImageTextService)
        }
        settings.sentenceTranslationSources[1].isEnabled = false
        XCTAssertTrue(settings.availableLocalImageEngines.isEmpty)
        XCTAssertNil(settings.localImageTextService)
    }

    func testLocalImageEngineOnlyUsesEnabledModelsAndRespectsOnDeviceMode() throws {
        let settings = SettingsStore(defaults: makeDefaults(), loginItemStatus: false)
        settings.updateImageTranslationSource(provider: .local, isEnabled: true)
        for engine in SentenceTranslationSource.SourceType.llmProviderTypes {
            let index = try XCTUnwrap(settings.sentenceTranslationSources.firstIndex { $0.type == engine })
            settings.localImageTranslationEngine = engine
            XCTAssertNil(settings.localImageTextService)
            settings.sentenceTranslationSources[index].isEnabled = true
            settings.updateLLMProviderConfiguration(for: engine, model: " ", baseURL: "https://gateway.example/v1")
            XCTAssertNil(settings.localImageTextService)
            settings.updateLLMProviderConfiguration(for: engine, model: "Hy-MT3", baseURL: "file:///tmp/model")
            XCTAssertNil(settings.localImageTextService)
            settings.updateLLMProviderConfiguration(for: engine, model: "Hy-MT3", baseURL: "https://gateway.example/v1")
            XCTAssertEqual(settings.localImageTextService?.configuration, settings.llmProviderConfiguration(for: engine))
            settings.localQueriesOnly = true
            XCTAssertNil(settings.localImageTextService)
            XCTAssertEqual(settings.localImageTranslationEngine, engine)
            settings.localQueriesOnly = false
            settings.sentenceTranslationSources[index].isEnabled = false
            XCTAssertNil(settings.localImageTextService)
        }
    }

    func testUnknownLocalImageEngineFallsBackToApple() {
        let defaults = makeDefaults()
        defaults.set("removed-engine", forKey: AppSettingKey.localImageTranslationEngine)
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(settings.localImageTranslationEngine, .native)
        XCTAssertEqual(defaults.string(forKey: AppSettingKey.localImageTranslationEngine), "native")
    }

    func testDefaultImageTranslationProviderConfigurations() {
        let configurations = SettingsStore.defaultImageTranslationProviderConfigurations()

        XCTAssertEqual(configurations.map(\.provider), ImageTranslationProvider.allCases)
        XCTAssertEqual(
            configurations.first { $0.provider == .baidu }?.endpoint,
            "https://fanyi-api.baidu.com/ait/api/picture/translate"
        )
    }

    func testImageTranslationProviderConfigurationMigrationPreservesCustomEndpoint() {
        let existing = [
            ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "custom-appid",
                endpoint: "https://proxy.example/picture"
            ),
        ]

        let migrated = SettingsStore.migrateImageTranslationProviderConfigurations(existing)

        XCTAssertEqual(migrated.map(\.provider), ImageTranslationProvider.allCases)
        XCTAssertEqual(migrated.first { $0.provider == .baidu }?.appID, "custom-appid")
        XCTAssertEqual(migrated.first { $0.provider == .baidu }?.endpoint, "https://proxy.example/picture")
    }

    func testImageTranslationProviderConfigurationMigrationUpgradesDeprecatedBaiduEndpoint() {
        let existing = [
            ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "existing-appid",
                endpoint: "https://fanyi-api.baidu.com/api/trans/sdk/picture"
            ),
        ]

        let migrated = SettingsStore.migrateImageTranslationProviderConfigurations(existing)

        XCTAssertEqual(migrated.first { $0.provider == .baidu }?.appID, "existing-appid")
        XCTAssertEqual(
            migrated.first { $0.provider == .baidu }?.endpoint,
            "https://fanyi-api.baidu.com/ait/api/picture/translate"
        )
    }

    func testKeepWordOverlayAfterTapDefaultsToEnabled() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertTrue(settings.keepWordOverlayAfterTap)
        XCTAssertEqual(
            defaults.object(forKey: AppSettingKey.keepWordOverlayAfterTap) as? Bool,
            true
        )
    }

    func testLoadsPersistedKeepWordOverlayAfterTapSetting() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: AppSettingKey.keepWordOverlayAfterTap)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertTrue(settings.keepWordOverlayAfterTap)
    }

    func testTestDefaultsUseIsolatedSuite() {
        let defaults = makeDefaults()

        XCTAssertFalse(defaults === UserDefaults.standard)
        XCTAssertTrue(isolatedSuiteName?.hasPrefix("SettingsStoreMigrationTests.") == true)
    }

    func testSettingsPersistAcrossStoreInstances() {
        let defaults = makeDefaults()
        let first = SettingsStore(defaults: defaults, loginItemStatus: false)

        first.singleKey = .rightOption
        first.sourceLanguage = "ja"
        first.targetLanguage = "ko"
        first.learningEnabled = false

        var sources = first.dictionarySources
        if let systemSourceIndex = sources.firstIndex(where: { $0.type == .system }) {
            sources[systemSourceIndex].isEnabled = false
            first.dictionarySources = sources
        }

        let second = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(second.singleKey, .rightOption)
        XCTAssertEqual(second.sourceLanguage, "ja")
        XCTAssertEqual(second.targetLanguage, "ko")
        XCTAssertFalse(second.learningEnabled)
        XCTAssertEqual(
            second.dictionarySources.first(where: { $0.type == .system })?.isEnabled,
            false
        )
    }

    func testIsolatedStoreDoesNotWriteToStandardDefaults() {
        let standard = UserDefaults.standard
        let standardSingleKey = standard.string(forKey: AppSettingKey.singleKey)
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        settings.singleKey = .rightOption

        XCTAssertEqual(standard.string(forKey: AppSettingKey.singleKey), standardSingleKey)
    }
}

final class DoubleTapSentenceTranslationPolicyTests: XCTestCase {
    func testDisabledToggleWinsOverMode() {
        let action = DoubleTapSentenceTranslationPolicy.resolve(
            isEnabled: false,
            mode: .manualRegion
        )

        XCTAssertEqual(action, .disabled)
    }

    func testCursorParagraphModeStartsAutomaticOCR() {
        let action = DoubleTapSentenceTranslationPolicy.resolve(
            isEnabled: true,
            mode: .cursorParagraph
        )

        XCTAssertEqual(action, .automaticOCR)
    }

    func testManualRegionModeStartsRegionSelection() {
        let action = DoubleTapSentenceTranslationPolicy.resolve(
            isEnabled: true,
            mode: .manualRegion
        )

        XCTAssertEqual(action, .manualRegionSelection)
    }
}

final class ParagraphRegionLoadingOverlayPolicyTests: XCTestCase {
    func testImageTranslationDoesNotShowParagraphLoadingOverlayAfterManualRegionSelection() {
        XCTAssertTrue(
            ParagraphRegionLoadingOverlayPolicy.shouldShowLoadingOverlay(
                presentationMode: .overlayPanel
            )
        )
        XCTAssertFalse(
            ParagraphRegionLoadingOverlayPolicy.shouldShowLoadingOverlay(
                presentationMode: .inPlace
            )
        )
        XCTAssertFalse(
            ParagraphRegionLoadingOverlayPolicy.shouldShowLoadingOverlay(
                presentationMode: .imageTranslation
            )
        )
    }
}

final class SentenceTranslationServiceSelectionTests: XCTestCase {
    func testNativeTranslationFollowsNativeSourceToggle() {
        let sources = [
            SentenceTranslationSource(id: UUID(), type: .native, isEnabled: false),
            SentenceTranslationSource(id: UUID(), type: .google, isEnabled: true),
        ]

        XCTAssertFalse(SentenceTranslationServiceSelection.isNativeTranslationEnabled(in: sources))
        XCTAssertEqual(
            SentenceTranslationServiceSelection.enabledThirdPartyServices(in: sources).map(\.type),
            [.google]
        )
    }

    func testNativeTranslationIsEnabledOnlyByEnabledNativeSource() {
        let sources = [
            SentenceTranslationSource(id: UUID(), type: .native, isEnabled: true),
            SentenceTranslationSource(id: UUID(), type: .google, isEnabled: false),
        ]

        XCTAssertTrue(SentenceTranslationServiceSelection.isNativeTranslationEnabled(in: sources))
        XCTAssertTrue(SentenceTranslationServiceSelection.enabledThirdPartyServices(in: sources).isEmpty)
    }

    func testParagraphOverlayContentCanHideNativeTranslationSection() {
        let content = ParagraphOverlayContent(
            originalText: "Hello",
            translationState: .loading,
            showsNativeTranslation: false
        )

        XCTAssertFalse(content.showsNativeTranslation)
    }
}

@MainActor
final class SelectedTextLookupRoutingTests: XCTestCase {
    func testInsideSelectionRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testAccessibilitySnapshotWithoutBoundsButKnownRangeRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: nil,
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testAccessibilitySnapshotWithoutBoundsAndUnknownRangeFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: NSNotFound, length: 11),
            bounds: nil,
            sourceAppIdentifier: "com.example.Unknown"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testMouseOutsideBoundsWithKnownRangeFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testPointerCharacterTakesPrecedenceOverSelectionRectangle() {
        func rejection(for pointerRange: NSRange, at point: CGPoint) -> String? {
            let snapshot = SelectedTextSnapshot(
                text: "Hello world",
                selectedRange: NSRange(location: 5, length: 11),
                bounds: CGRect(x: 100, y: 100, width: 120, height: 48),
                sourceAppIdentifier: "com.apple.Safari",
                pointerRange: pointerRange
            )
            return SinglePressLookupRouter.selectedTextRejectionReason(
                mouseLocation: point,
                selectionSnapshot: snapshot
            )
        }

        // Unselected text on a wrapped line can still be inside the bounding rectangle.
        let inside = CGPoint(x: 140, y: 110)
        XCTAssertEqual(rejection(for: NSRange(location: 4, length: 1), at: inside), "mouseOutsideSelection")
        XCTAssertEqual(rejection(for: NSRange(location: 16, length: 1), at: inside), "mouseOutsideSelection")
        XCTAssertNil(rejection(for: NSRange(location: 5, length: 1), at: .zero))
        XCTAssertNil(rejection(for: NSRange(location: 15, length: 1), at: .zero))
        XCTAssertNil(rejection(for: NSRange(location: 4, length: 2), at: .zero))
    }

    func testSelectionBoundsAllowEightPointsOfEdgeTolerance() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let near = SinglePressLookupRouter.resolveAccessibility(
            mouseLocation: CGPoint(x: 92, y: 110),
            probeResult: .focusedWindow(snapshot)
        )
        let outside = SinglePressLookupRouter.resolveAccessibility(
            mouseLocation: CGPoint(x: 91, y: 110),
            probeResult: .focusedWindow(snapshot)
        )

        XCTAssertEqual(near.intent, .selectedTextSentence(snapshot))
        XCTAssertEqual(outside.intent, .ocrWord)
        XCTAssertFalse(outside.shouldTryClipboardFallback)
    }

    func testOversizedSelectionBoundsWithKnownRangeRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 1400, height: 700),
            sourceAppIdentifier: "com.microsoft.teams2"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testClipboardSnapshotWithoutBoundsRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: NSNotFound, length: 11),
            bounds: nil,
            sourceAppIdentifier: "com.tencent.xinWeChat",
            source: .clipboard
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testClipboardFallbackRequiresPasteboardChange() {
        XCTAssertFalse(
            ClipboardFallbackPolicy.shouldReadCopiedText(
                originalChangeCount: 12,
                currentChangeCount: 12
            )
        )
        XCTAssertTrue(
            ClipboardFallbackPolicy.shouldReadCopiedText(
                originalChangeCount: 12,
                currentChangeCount: 13
            )
        )
    }

    func testClipboardFallbackOnlyRecoversMissingOrUnreliableSelectionData() {
        XCTAssertTrue(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("missingSnapshot"))
        XCTAssertTrue(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("missingBounds"))
        XCTAssertTrue(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("untrustedBounds"))
        XCTAssertFalse(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("mouseOutsideSelection"))
        XCTAssertFalse(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("nonMeaningfulText"))
    }

    func testInvisibleSelectedTextFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "\u{200B}\u{FFFC}",
            selectedRange: NSRange(location: 0, length: 2),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.microsoft.teams2"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testMissingAccessibilityFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: false,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testDisabledSelectedTextFeatureFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationSupported: true,
            isSelectedTextTranslationEnabled: false,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testUnsupportedSelectedTextCapabilityFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationSupported: false,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }
}

final class LearningExportServiceTests: XCTestCase {
    private struct StubRecord: LearningExportRecord {
        var exportWord: String
        var exportSourceLanguageIdentifier: String?
        var exportDefinitionText: String?
        var exportLookupCount: Int
        var exportReviewStage: Int
        var exportIsMastered: Bool
    }

    func testExportRowCanBeBuiltFromRecord() {
        let record = StubRecord(
            exportWord: "apple",
            exportSourceLanguageIdentifier: "en",
            exportDefinitionText: "n. 苹果",
            exportLookupCount: 4,
            exportReviewStage: 2,
            exportIsMastered: false
        )

        let row = LearningExportRow(record: record)

        XCTAssertEqual(row.word, "apple")
        XCTAssertEqual(row.sourceLanguageName, "English")
        XCTAssertEqual(row.definitionText, "n. 苹果")
        XCTAssertEqual(row.lookupCount, 4)
        XCTAssertEqual(row.reviewStage, 2)
        XCTAssertFalse(row.isMastered)
    }

    func testAnkiTSVExportEscapesTabsAndNewlines() {
        let rows = [
            LearningExportRow(
                word: "hello",
                sourceLanguageName: "English",
                definitionText: "int. 你好\nused as a greeting\twith tab",
                lookupCount: 3,
                reviewStage: 1,
                isMastered: false
            ),
        ]

        let output = LearningExportService.export(rows: rows, format: .ankiTSV)

        XCTAssertEqual(
            output,
            "Word\tLanguage\tDefinition\tLookup Count\tReview Stage\tMastered\nhello\tEnglish\tint. 你好<br>used as a greeting with tab\t3\t1\tfalse\n"
        )
    }

    func testPlainTextExportWritesOneWordPerLine() {
        let rows = [
            LearningExportRow(
                word: "apple",
                sourceLanguageName: "English",
                definitionText: "n. apple",
                lookupCount: 3,
                reviewStage: 1,
                isMastered: false
            ),
            LearningExportRow(
                word: "banana",
                sourceLanguageName: "English",
                definitionText: "n. banana",
                lookupCount: 1,
                reviewStage: 0,
                isMastered: false
            ),
        ]

        let output = LearningExportService.export(rows: rows, format: .plainText)

        XCTAssertEqual(output, "apple\nbanana\n")
    }

    func testCSVExportQuotesCommaQuoteAndNewline() {
        let rows = [
            LearningExportRow(
                word: "quote",
                sourceLanguageName: "English",
                definitionText: "say, \"hello\"\nagain",
                lookupCount: 2,
                reviewStage: 0,
                isMastered: true
            ),
        ]

        let output = LearningExportService.export(rows: rows, format: .csv)

        XCTAssertEqual(
            output,
            "Word,Language,Definition,Lookup Count,Review Stage,Mastered\nquote,English,\"say, \"\"hello\"\"\nagain\",2,0,true\n"
        )
    }
}

final class OnlineDictionaryServiceTests: XCTestCase {
    func testGoogleResponseErrorDetectsBlockedHtmlPage() {
        let html = #"""
        <html>
        <body>
        Our systems have detected unusual traffic from your computer network.
        Please try your request again later.
        </body>
        </html>
        """#

        let error = OnlineDictionaryService.googleResponseError(
            data: Data(html.utf8),
            mimeType: "text/html"
        )

        XCTAssertEqual(error, .blockedByGoogle)
    }

    func testGoogleResponseErrorIgnoresJsonPayload() {
        let data = Data(
            #"""
            {
              "sentences": [{ "trans": "host" }]
            }
            """#.utf8
        )

        let error = OnlineDictionaryService.googleResponseError(
            data: data,
            mimeType: "application/json"
        )

        XCTAssertNil(error)
    }

    func testGoogleResponseParsesGroupedDefinitions() {
        let data = Data(
            #"""
            {
              "sentences": [{ "trans": "苹果", "orig": "apple" }],
              "dict": [
                {
                  "pos": "noun",
                  "terms": ["苹果", "苹"]
                }
              ],
              "definitions": [
                {
                  "pos": "noun",
                  "entry": [
                    {
                      "gloss": "the round fruit of a tree",
                      "definition_id": "def-1"
                    }
                  ]
                }
              ],
              "examples": {
                "example": [
                  {
                    "text": "an <b>apple</b> pie",
                    "definition_id": "def-1"
                  }
                ]
              }
            }
            """#.utf8
        )

        let entry = OnlineDictionaryService.parseGoogleResponse(data, word: "apple")

        XCTAssertEqual(entry?.source, .googleTranslate)
        XCTAssertEqual(entry?.definitions.count, 1)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "noun")
        XCTAssertEqual(entry?.definitions.first?.translation, "苹果；苹")
        XCTAssertEqual(entry?.definitions.first?.examples, ["an apple pie"])
        XCTAssertTrue(entry?.isPretranslated == true)
    }

    func testFreeDictionaryResponseParsesEnglishDefinitions() {
        let data = Data(
            #"""
            [
              {
                "word": "hello",
                "phonetics": [
                  { "text": "/həˈloʊ/" }
                ],
                "meanings": [
                  {
                    "partOfSpeech": "interjection",
                    "synonyms": ["greeting"],
                    "definitions": [
                      {
                        "definition": "A greeting.",
                        "example": "Hello, world!",
                        "synonyms": ["hi"]
                      }
                    ]
                  }
                ]
              }
            ]
            """#.utf8
        )

        let entry = OnlineDictionaryService.parseFreeDictionaryResponse(data, word: "hello")

        XCTAssertEqual(entry?.source, .freeDictionaryAPI)
        XCTAssertEqual(entry?.phonetic, "/həˈloʊ/")
        XCTAssertEqual(entry?.definitions.count, 1)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "interjection")
        XCTAssertEqual(entry?.definitions.first?.meaning, "A greeting.")
        XCTAssertNil(entry?.definitions.first?.translation)
        XCTAssertEqual(entry?.definitions.first?.examples, ["Hello, world!"])
        XCTAssertEqual(entry?.synonyms, ["greeting", "hi"])
        XCTAssertFalse(entry?.isPretranslated ?? true)
    }

    func testYoudaoHTMLParsesChineseGlossesAndPhonetics() {
        let html = #"""
        <div id="ec" class="trans-container ec ">
            <h2>
                <div>
                    <span>英<span class="phonetic">[wɜːd]</span></span>
                    <span>美<span class="phonetic">[wɜːrd]</span></span>
                </div>
            </h2>
            <ul>
                <li>n. 字，词，单词</li>
                <li>v. 措辞，用词</li>
            </ul>
        </div>
        """#

        let entry = OnlineDictionaryService.parseYoudaoHTML(html, word: "word")

        XCTAssertEqual(entry?.source, .youdaoDictionary)
        XCTAssertEqual(entry?.phonetic, "英 [wɜːd] 美 [wɜːrd]")
        XCTAssertEqual(entry?.definitions.count, 2)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "n")
        XCTAssertEqual(entry?.definitions.first?.translation, "字，词，单词")
        XCTAssertEqual(entry?.definitions.last?.partOfSpeech, "v")
        XCTAssertEqual(entry?.definitions.last?.translation, "措辞，用词")
        XCTAssertTrue(entry?.isPretranslated == true)
    }

    func testYoudaoHTMLParsesBracketedChinesePartOfSpeech() {
        let html = #"""
        <div id="ec" class="trans-container ec ">
            <ul>
                <li>【名】(Even)（美、挪）埃旺（人名）</li>
            </ul>
        </div>
        """#

        let entry = OnlineDictionaryService.parseYoudaoHTML(html, word: "even")

        XCTAssertEqual(entry?.definitions.count, 1)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "n")
        XCTAssertEqual(entry?.definitions.first?.translation, "(Even)（美、挪）埃旺（人名）")
    }
}

final class DictionaryLookupSupportTests: XCTestCase {
    func testSystemDictionarySupportsChineseToEnglishReverseLookup() {
        XCTAssertTrue(
            DictionarySource.SourceType.system.supportsLookup(
                sourceIdentifier: "zh-Hans",
                targetIdentifier: "en"
            )
        )
    }

    func testGoogleSupportsChineseToEnglishReverseLookup() {
        XCTAssertTrue(
            DictionarySource.SourceType.google.supportsLookup(
                sourceIdentifier: "zh-Hans",
                targetIdentifier: "en"
            )
        )
    }

    func testEnglishOnlySourcesDoNotSupportChineseToEnglishReverseLookup() {
        XCTAssertFalse(
            DictionarySource.SourceType.ecdict.supportsLookup(
                sourceIdentifier: "zh-Hans",
                targetIdentifier: "en"
            )
        )
        XCTAssertFalse(
            DictionarySource.SourceType.freeDictionaryAPI.supportsLookup(
                sourceIdentifier: "zh-Hans",
                targetIdentifier: "en"
            )
        )
        XCTAssertFalse(
            DictionarySource.SourceType.youdao.supportsLookup(
                sourceIdentifier: "zh-Hans",
                targetIdentifier: "en"
            )
        )
    }
}

final class DictionaryServiceSystemParserTests: XCTestCase {
    func testChineseHeadwordUsesGeneralSystemDictionaryParserDuringReverseLookup() {
        let html = #"""
        <span class="posg">名词</span>
        ① experience 体验
        """#

        let entry = DictionaryService.parseSystemDictionaryHTML(
            html,
            word: "体验",
            sourceLanguage: "zh-Hans",
            targetLanguage: "en"
        )

        XCTAssertEqual(entry.definitions.count, 1)
        XCTAssertEqual(entry.definitions.first?.partOfSpeech, "n.")
        XCTAssertEqual(entry.definitions.first?.meaning, "experience")
        XCTAssertEqual(entry.definitions.first?.translation, "体验")
    }

    func testChineseSystemDictionaryPlainTextStripsHeadwordPinyinAndPartOfSpeech() {
        let html = "服务器 fúwùqì 名 电子计算机网络中为用户提供服务的专用设备。可分为访问、文件、数据库、通信等不同功能的服务器。"

        let entry = DictionaryService.parseSystemDictionaryHTML(
            html,
            word: "服务器",
            sourceLanguage: "zh-Hans",
            targetLanguage: "en"
        )

        XCTAssertEqual(entry.definitions.count, 1)
        XCTAssertEqual(entry.definitions.first?.partOfSpeech, "n.")
        XCTAssertEqual(
            entry.definitions.first?.meaning,
            "电子计算机网络中为用户提供服务的专用设备。可分为访问、文件、数据库、通信等不同功能的服务器。"
        )
        XCTAssertNil(entry.definitions.first?.translation)
    }

    func testSystemDictionaryChineseTranslationStripsInlinePinyinSequences() {
        let html = "pull | BrE pʊl, AmE pʊl | A. transitive verb ① (tug) 拉 lā▸ ⑤ informal (complete successfully) 进行…得逞 jìnxíng… déchěng ‹raid, burglary›▸ ⑥ (steer) 使…转向 shǐ… zhuǎnxiàng ‹vehicle›▸ pull through 挺过来 tǐng guolai"

        let entry = DictionaryService.parseSystemDictionaryHTML(
            html,
            word: "pull",
            sourceLanguage: "en",
            targetLanguage: "zh-Hans"
        )

        XCTAssertEqual(
            entry.definitions.map(\.translation),
            ["拉", "进行…得逞", "使…转向"]
        )
    }

    func testSystemDictionaryChineseTranslationPreservesEmbeddedEnglishWords() {
        let html = "pull | BrE pʊl, AmE pʊl | A. transitive verb ① (criticize) 抨击 pēngjī ; 诋毁 dǐhuǐ pull away intransitive verb▸ ② (computer) Mac 电脑; Apple Inc. 产品"

        let entry = DictionaryService.parseSystemDictionaryHTML(
            html,
            word: "pull",
            sourceLanguage: "en",
            targetLanguage: "zh-Hans"
        )

        XCTAssertEqual(
            entry.definitions.map(\.translation),
            ["抨击; 诋毁 pull away intransitive verb", "Mac 电脑; Apple Inc. 产品"]
        )
    }
}

final class DictionaryDefinitionTranslationDecisionTests: XCTestCase {
    func testEnglishFastPathAllowsEnglishSourceDefinitions() {
        let definition = DictionaryEntry.Definition(
            partOfSpeech: "v.",
            field: nil,
            meaning: "to deploy software to a target environment",
            translation: nil,
            examples: []
        )

        let translation = AppModel.englishFastPathTranslation(
            for: definition,
            sourceLanguage: Locale.Language(identifier: "en"),
            targetLanguage: Locale.Language(identifier: "en")
        )

        XCTAssertEqual(translation, "to deploy software to a target environment")
    }

    func testEnglishFastPathRejectsChineseSourceDefinitionsContainingPinyin() {
        let definition = DictionaryEntry.Definition(
            partOfSpeech: "v.",
            field: nil,
            meaning: "配置 peizhi 动配备并设置",
            translation: nil,
            examples: []
        )

        let translation = AppModel.englishFastPathTranslation(
            for: definition,
            sourceLanguage: Locale.Language(identifier: "zh-Hans"),
            targetLanguage: Locale.Language(identifier: "en")
        )

        XCTAssertNil(translation)
    }
}
