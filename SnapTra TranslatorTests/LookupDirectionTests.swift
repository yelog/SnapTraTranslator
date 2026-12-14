import class Translation.TranslationSession
import XCTest
@testable import SnapTra_Translator

final class OCRTokenClassifierTests: XCTestCase {
    func testClassifiesEnglishToken() {
        let result = OCRTokenClassifier.classify("hello")
        XCTAssertEqual(result, .english)
    }

    func testClassifiesChineseToken() {
        let result = OCRTokenClassifier.classify("你好")
        XCTAssertEqual(result, .chinese)
    }

    func testClassifiesNumericTokenAsUnknown() {
        let result = OCRTokenClassifier.classify("2026")
        XCTAssertEqual(result, .unknown)
    }

    func testClassifiesMixedToken() {
        let result = OCRTokenClassifier.classify("hello你好")
        XCTAssertEqual(result, .mixed)
    }

    func testDirectionalPairSwitchesSourceWhenTargetingOriginalSource() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = pair.directionalPair(targeting: "en")

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testDirectionalPairKeepsDirectionWhenTargetingOriginalTarget() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = pair.directionalPair(targeting: "zh-Hans")

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverKeepsConfiguredDirectionWhenDisabled() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "你好",
            bidirectionalEnabled: false
        )

        XCTAssertEqual(result, pair)
    }

    func testLookupIsSkippedForTargetLanguageWhenBidirectionalDisabled() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.shouldLookup(
            configuredPair: pair,
            observedText: "你好",
            bidirectionalEnabled: false
        )

        XCTAssertFalse(result)
    }

    func testLookupContinuesForSourceLanguageWhenBidirectionalDisabled() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.shouldLookup(
            configuredPair: pair,
            observedText: "hello",
            bidirectionalEnabled: false
        )

        XCTAssertTrue(result)
    }

    func testLookupContinuesForTargetLanguageWhenBidirectionalEnabled() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.shouldLookup(
            configuredPair: pair,
            observedText: "你好",
            bidirectionalEnabled: true
        )

        XCTAssertTrue(result)
    }

    func testBidirectionalResolverUsesForwardDirectionForSourceText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "hello",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverReversesDirectionForTargetText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "你好",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverFallsBackForMixedText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "ab你好",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverReversesDirectionForChineseDominantMixedText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "虽然我也承认 Kimi 2.6 不错，但这句主要是中文。",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverReversesDirectionForEnglishDominantMixedText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "This feature supports 中文 labels in the sidebar",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair.reversed())
    }

    func testBidirectionalResolverIgnoresMentionAndURLNoise() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "@sailfishcc1 这是中文 https://example.com/post/123",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverReversesDirectionForChineseSentenceWithEnglishTerms() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "还没正式开始用。 后面想尝试下 vibe coding。 好奇大家是直接使用 codex 桌面客户端还是使用 codex cli 进行编程的啊",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverReversesDirectionForChinesePostWithEnglishTermsAndBareDomain() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        let text = """
        #新人报道# 我用AI，给Java AgentScope 写了个指标 Starter，一行代码接入，带客户端，欢迎给给意见
        gitee.com
        """

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: text,
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair.reversed())
    }

    func testBidirectionalResolverFallsBackForUnsupportedPair() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "ja")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "hello",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testManualImageTranslationDirectionReversesForTargetLanguageText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            recognizedText: "这是手动框选出来的中文图片区域",
            configuredPair: pair,
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testManualImageTranslationDirectionFallsBackWhenOCRTextIsEmpty() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            recognizedText: "",
            configuredPair: pair,
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    // MARK: - Russian ↔ Chinese Bidirectional Tests

    func testBidirectionalResolverReversesRussianChineseForChineseText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "物品",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ru")
        )
    }

    func testBidirectionalResolverKeepsRussianChineseForCyrillicText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "привет",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverReversesChineseRussianForCyrillicText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ru")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "привет",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")
        )
    }

    func testRouteTargetsConfiguredTargetForThirdLanguage() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.route(configured: pair, identifiedSource: "fr")

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "zh-Hans")
        )
    }

    func testRouteReversesSameScriptTargetLanguage() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr")

        let result = LookupLanguagePairResolver.route(configured: pair, identifiedSource: "fr")

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "en")
        )
    }

    func testRouteTargetsNonChineseConfiguredTargetForThirdLanguage() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")

        let result = LookupLanguagePairResolver.route(configured: pair, identifiedSource: "ja")

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "en")
        )
    }

    func testRoutePreservesConfiguredIdentifierOnLanguageMatch() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en-US", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.route(configured: pair, identifiedSource: "en")

        XCTAssertEqual(result, pair)
    }

    func testRouteDistinguishesChineseVariants() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.route(configured: pair, identifiedSource: "zh-Hant")

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hant", targetIdentifier: "zh-Hans")
        )
    }

    func testRouteKeepsConfiguredPairWhenLanguageIsUnknown() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        XCTAssertEqual(LookupLanguagePairResolver.route(configured: pair, identifiedSource: nil), pair)
        XCTAssertEqual(LookupLanguagePairResolver.route(configured: pair, identifiedSource: "und"), pair)
    }

    // MARK: - Detected Source Language Tests

    func testResolverUsesDetectedThirdLanguageWithoutRelyingOnScriptDifference() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "La bibliothèque ferme à dix-huit heures.",
            bidirectionalEnabled: true,
            hypotheses: { _ in [.init(languageIdentifier: "fr", confidence: 1)] }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "en")
        )
    }

    func testResolverTargetsConfiguredTargetForDetectedThirdLanguage() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "Die Bibliothek ist heute geschlossen.",
            bidirectionalEnabled: true,
            hypotheses: { _ in [.init(languageIdentifier: "de", confidence: 1)] }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "de", targetIdentifier: "zh-Hans")
        )
    }

    func testResolverFallsBackToConfiguredSourceForAmbiguousShortWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "Gift",
            bidirectionalEnabled: true,
            hypotheses: { _ in
                [
                    .init(languageIdentifier: "sv", confidence: 0.328),
                    .init(languageIdentifier: "en", confidence: 0.116),
                ]
            }
        )

        XCTAssertEqual(result, pair)
    }

    func testIsolatedASCIIWordUsesTheConfiguredLatinSideWithoutRecognition() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en-US", targetIdentifier: "zh-Hans")
        for configured in [pair, pair.reversed()] {
            for word in ["corner", "Convex", "“corner”", "long-term", "corner 42 @reader"] {
                let result = LookupLanguagePairResolver.resolve(
                    configuredPair: configured,
                    observedText: word,
                    bidirectionalEnabled: true,
                    hypotheses: { _ in
                        XCTFail("No model result should override the only configured Latin language")
                        return [.init(languageIdentifier: "fr", confidence: 1)]
                    }
                )
                XCTAssertEqual(result, pair, word)
            }
        }
    }

    func testWeakLatinLabelsKeepTheConfiguredDirectionForWordAndSentenceLookup() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        for (word, line) in [("corner", "corner vertices"), ("Convex", "Convex Check")] {
            for observed in [word, line] {
                let result = LookupLanguagePairResolver.resolve(
                    configuredPair: pair,
                    observedText: observed,
                    contextText: observed == word ? line : nil,
                    bidirectionalEnabled: true,
                    hypotheses: { text in
                        [.init(languageIdentifier: "fr", confidence: text == line ? 0.64 : 0.99)]
                    }
                )
                XCTAssertEqual(result, pair, observed)
            }
        }
    }

    func testLatinTextRequiresTwoWordsEightLettersAndStrongEvidenceForThirdLanguage() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        let french = LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "zh-Hans")
        for (text, confidence, expected) in [
            ("bon jour", 1.0, pair),
            ("bonjour 1", 1.0, pair),
            ("bonjour !", 1.0, pair),
            ("bonjour ! @someone", 1.0, pair),
            ("mon amour", 0.94, pair),
            ("mon amour", 0.95, french),
        ] {
            for observed in ["amour", text] {
                let result = LookupLanguagePairResolver.resolve(
                    configuredPair: pair,
                    observedText: observed,
                    contextText: observed == text ? nil : text,
                    bidirectionalEnabled: true,
                    hypotheses: { _ in [.init(languageIdentifier: "fr", confidence: confidence)] }
                )
                XCTAssertEqual(result, expected, text)
            }
        }
    }

    func testDistinctiveLatinWordNeedsStrongEvidenceToLeaveThePair() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        let french = LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "zh-Hans")
        for word in ["café", "cafe\u{301}"] {
            for (confidence, expected) in [(0.79, pair), (0.8, french)] {
                let result = LookupLanguagePairResolver.resolve(
                    configuredPair: pair,
                    observedText: word,
                    bidirectionalEnabled: true,
                    hypotheses: { _ in [.init(languageIdentifier: "fr", confidence: confidence)] }
                )
                XCTAssertEqual(result, expected)
            }
        }
    }

    func testLatinContextAndReadingCardHintDisambiguateLongerWords() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        let french = LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "zh-Hans")
        let line = "La maison est au bord de la mer."
        for useHint in [true, false] {
            let result = LookupLanguagePairResolver.resolve(
                configuredPair: pair,
                observedText: "maison",
                contextText: useHint ? nil : line,
                languageHint: useHint ? "fr" : nil,
                bidirectionalEnabled: true,
                hypotheses: { text in
                    [.init(languageIdentifier: text == line ? "fr" : "en", confidence: 1)]
                }
            )
            XCTAssertEqual(result, french)
        }
    }

    func testTwoConfiguredLatinLanguagesAllowReversalButRejectASpuriousThirdLanguage() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr-CA")
        for (language, expected) in [("fr", pair.reversed()), ("it", pair)] {
            let result = LookupLanguagePairResolver.resolve(
                configuredPair: pair,
                observedText: "bonjour",
                bidirectionalEnabled: true,
                hypotheses: { _ in [.init(languageIdentifier: language, confidence: 0.9)] }
            )
            XCTAssertEqual(result, expected)
        }
    }

    func testLatinWordStillUsesDetectedLanguageWhenNeitherSideIsLatin() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")
        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "corner",
            bidirectionalEnabled: true,
            hypotheses: { _ in [.init(languageIdentifier: "en", confidence: 0.71)] }
        )
        XCTAssertEqual(result, .fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans"))
    }

    func testResolverUsesContextForConfusableShortWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "pain",
            contextText: "La douleur est une sensation désagréable.",
            bidirectionalEnabled: true,
            hypotheses: { text in
                if text.contains("douleur") {
                    return [.init(languageIdentifier: "fr", confidence: 1)]
                }
                return [
                    .init(languageIdentifier: "en", confidence: 0.804),
                    .init(languageIdentifier: "fr", confidence: 0.023),
                ]
            }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "zh-Hans")
        )
    }

    func testResolverDoesNotApplyLatinContextToAHanWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "中文",
            contextText: "This line is mostly English with one Chinese word.",
            bidirectionalEnabled: true,
            hypotheses: { text in
                if text.contains("English") {
                    return [.init(languageIdentifier: "en", confidence: 1)]
                }
                return [
                    .init(languageIdentifier: "zh-Hans", confidence: 0.47),
                    .init(languageIdentifier: "zh-Hant", confidence: 0.379),
                    .init(languageIdentifier: "ja", confidence: 0.151),
                ]
            }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testResolverIdentifiesKanaAsJapaneseWithoutHypotheses() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "こんにちは",
            bidirectionalEnabled: true,
            hypotheses: { _ in [] }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")
        )
    }

    func testResolverUsesKanaContextForHanWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "図書館",
            contextText: "図書館は静かです。",
            bidirectionalEnabled: true,
            hypotheses: { text in
                if text.contains("静か") {
                    return [.init(languageIdentifier: "ja", confidence: 1)]
                }
                return [.init(languageIdentifier: "ja", confidence: 1)]
            }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")
        )
    }

    func testResolverPrefersConfiguredChineseVariantForSharedCharacters() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "你好",
            bidirectionalEnabled: true,
            hypotheses: { _ in
                [
                    .init(languageIdentifier: "zh-Hant", confidence: 0.804),
                    .init(languageIdentifier: "zh-Hans", confidence: 0.196),
                ]
            }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testResolverAcceptsClearTraditionalChinese() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "這間圖書館今天沒有開放。",
            bidirectionalEnabled: true,
            hypotheses: { _ in
                [
                    .init(languageIdentifier: "zh-Hant", confidence: 1),
                    .init(languageIdentifier: "zh-Hans", confidence: 0),
                ]
            }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hant", targetIdentifier: "zh-Hans")
        )
    }

    func testResolverDoesNotClaimJapaneseForAmbiguousHanOnlyWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "東京",
            bidirectionalEnabled: true,
            hypotheses: { _ in
                [
                    .init(languageIdentifier: "ja", confidence: 0.907),
                    .init(languageIdentifier: "zh-Hant", confidence: 0.093),
                ]
            }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testResolverIdentifiesClearJapaneseHanWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "図書館",
            bidirectionalEnabled: true,
            hypotheses: { _ in [.init(languageIdentifier: "ja", confidence: 1)] }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")
        )
    }

    func testResolverUsesConfiguredCyrillicLanguageForAmbiguousWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "библиотека",
            bidirectionalEnabled: true,
            hypotheses: { _ in
                [
                    .init(languageIdentifier: "bg", confidence: 0.823),
                    .init(languageIdentifier: "ru", confidence: 0.142),
                ]
            }
        )

        XCTAssertEqual(result, pair)
    }

    func testResolverHonorsScriptCompatibleHintForConfusableWord() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "pain",
            languageHint: "fr",
            bidirectionalEnabled: true,
            hypotheses: { _ in
                [
                    .init(languageIdentifier: "en", confidence: 0.804),
                    .init(languageIdentifier: "fi", confidence: 0.073),
                ]
            }
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "fr", targetIdentifier: "zh-Hans")
        )
    }

    func testResolverRejectsHintFromAnotherScript() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "plain",
            languageHint: "zh-Hans",
            bidirectionalEnabled: true,
            hypotheses: { _ in [] }
        )

        XCTAssertEqual(result, pair)
    }

    func testResolverFiltersNoiseBeforeIdentification() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        var observedSamples: [String] = []

        _ = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "@reader 查看 https://example.com 第 2026 页",
            bidirectionalEnabled: true,
            hypotheses: { text in
                observedSamples.append(text)
                return [.init(languageIdentifier: "zh-Hans", confidence: 1)]
            }
        )

        XCTAssertFalse(observedSamples.contains { $0.contains("example.com") })
        XCTAssertFalse(observedSamples.contains { $0.contains("@reader") })
    }

    // MARK: - Script Family Detection Tests

    func testScriptFamilyForEnglish() {
        XCTAssertEqual(LookupLanguagePairResolver.scriptFamily(for: "en"), "Latn")
    }

    func testScriptFamilyForRussian() {
        XCTAssertEqual(LookupLanguagePairResolver.scriptFamily(for: "ru"), "Cyrl")
    }

    func testScriptFamilyForChineseSimplified() {
        XCTAssertEqual(LookupLanguagePairResolver.scriptFamily(for: "zh-Hans"), "Hans")
    }

    func testScriptFamilyForChineseTraditional() {
        XCTAssertEqual(LookupLanguagePairResolver.scriptFamily(for: "zh-Hant"), "Hant")
    }

    func testScriptFamilyForJapanese() {
        XCTAssertEqual(LookupLanguagePairResolver.scriptFamily(for: "ja"), "Jpan")
    }

    func testScriptFamilyForKorean() {
        XCTAssertEqual(LookupLanguagePairResolver.scriptFamily(for: "ko"), "Kore")
    }

    func testObservedScriptFamilyForChinese() {
        XCTAssertEqual(LookupLanguagePairResolver.observedScriptFamily(for: "物品"), "Hans")
    }

    func testObservedScriptFamilyForCyrillic() {
        XCTAssertEqual(LookupLanguagePairResolver.observedScriptFamily(for: "привет"), "Cyrl")
    }

    func testObservedScriptFamilyForLatin() {
        XCTAssertEqual(LookupLanguagePairResolver.observedScriptFamily(for: "hello"), "Latn")
    }

    func testObservedScriptFamilyIgnoresBareDomainAdjacentToChineseText() {
        XCTAssertEqual(LookupLanguagePairResolver.observedScriptFamily(for: "访问gitee.com/path"), "Hans")
    }

    func testObservedScriptFamilyIgnoresPunctuationAndNumbers() {
        XCTAssertNil(LookupLanguagePairResolver.observedScriptFamily(for: "[_] ^ ~ 123/456 ١٢٣。"))
    }

    // MARK: - Japanese ↔ Chinese Bidirectional Tests

    func testBidirectionalResolverReversesJapaneseChineseForChineseText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "物品",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ja")
        )
    }

    func testBidirectionalResolverKeepsJapaneseChineseForKanaText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "こんにちは",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    // MARK: - Korean ↔ Chinese Bidirectional Tests

    func testBidirectionalResolverReversesKoreanChineseForChineseText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ko", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "物品",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ko")
        )
    }

    func testBidirectionalResolverKeepsKoreanChineseForHangulText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ko", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "안녕하세요",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }
}

final class OverlayPrimaryTranslationStateTests: XCTestCase {
    func testDictionaryUpdateKeepsPrimaryTranslationLoadingWhileNativeTranslationPending() {
        let sections = [
            OverlayDictionarySection(
                sourceType: .system,
                state: .ready(Self.dictionaryEntry(translation: "管理者"))
            ),
        ]

        let state = AppModel.primaryTranslationStateAfterDictionaryUpdate(
            currentState: .loading,
            dictionarySections: sections
        )

        XCTAssertEqual(state, .loading)
    }

    func testFailedPrimaryTranslationUsesDictionaryFallback() {
        let sections = [
            OverlayDictionarySection(
                sourceType: .system,
                state: .ready(Self.dictionaryEntry(translation: "管理者"))
            ),
        ]

        let state = AppModel.primaryTranslationStateAfterPrimaryTranslationUpdate(
            incomingState: .failed("Translation failed"),
            currentState: .loading,
            dictionarySections: sections
        )

        XCTAssertEqual(state, .ready("管理者", isFallback: true))
    }

    func testReadyPrimaryTranslationReplacesDictionaryFallback() {
        let sections = [
            OverlayDictionarySection(
                sourceType: .system,
                state: .ready(Self.dictionaryEntry(translation: "管理者"))
            ),
        ]

        let state = AppModel.primaryTranslationStateAfterPrimaryTranslationUpdate(
            incomingState: .ready("管理员", isFallback: false),
            currentState: .ready("管理者", isFallback: true),
            dictionarySections: sections
        )

        XCTAssertEqual(state, .ready("管理员", isFallback: false))
    }

    func testFinalLearningDefinitionUsesStableDictionarySectionOrder() {
        let content = OverlayContent(
            word: "administrator",
            phonetic: nil,
            primaryTranslationState: .ready("管理员", isFallback: false),
            usesCompactPrimaryTranslationStyle: false,
            dictionarySections: [
                OverlayDictionarySection(
                    sourceType: .google,
                    state: .ready(Self.dictionaryEntry(translation: "管理人员"))
                ),
                OverlayDictionarySection(
                    sourceType: .system,
                    state: .ready(Self.dictionaryEntry(translation: "行政人员"))
                ),
            ],
            sourceLanguageIdentifier: "en"
        )

        XCTAssertEqual(
            AppModel.learningDefinitionText(from: content),
            "管理员\nn.. 管理人员\nn.. 行政人员"
        )
    }

    func testFinalLearningDefinitionDeduplicatesRepeatedResults() {
        let content = OverlayContent(
            word: "administrator",
            phonetic: nil,
            primaryTranslationState: .ready("管理员", isFallback: false),
            usesCompactPrimaryTranslationStyle: false,
            dictionarySections: [
                OverlayDictionarySection(
                    sourceType: .system,
                    state: .ready(Self.dictionaryEntry(translation: "管理员"))
                ),
                OverlayDictionarySection(
                    sourceType: .google,
                    state: .ready(Self.dictionaryEntry(translation: "管理员"))
                ),
            ],
            sourceLanguageIdentifier: "en"
        )

        XCTAssertEqual(AppModel.learningDefinitionText(from: content), "管理员\nn.. 管理员")
    }

    private static func dictionaryEntry(translation: String) -> DictionaryEntry {
        DictionaryEntry(
            word: "Administrator",
            phonetic: nil,
            definitions: [
                DictionaryEntry.Definition(
                    partOfSpeech: "n.",
                    field: nil,
                    meaning: "a person responsible for running a business",
                    translation: translation,
                    examples: []
                ),
            ],
            source: .systemDictionary,
            synonyms: []
        )
    }
}

@MainActor
final class LearningLookupPersistenceCoordinatorTests: XCTestCase {
    func testMultipleResultArrivalsProduceOneFinalDefinitionCommit() async {
        let recorder = LearningPersistenceRecorder()

        await LearningLookupPersistenceCoordinator.run(
            recordLookup: {
                recorder.recordLookupCount += 1
            },
            awaitResults: {
                recorder.currentCommit = LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员"
                )
                XCTAssertTrue(recorder.definitionCommits.isEmpty)
                await Task.yield()

                recorder.currentCommit = LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员\nn. 管理人员"
                )
                XCTAssertTrue(recorder.definitionCommits.isEmpty)
                await Task.yield()

                recorder.currentCommit = LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员\nn. 管理人员\nn. 行政人员"
                )
                XCTAssertTrue(recorder.definitionCommits.isEmpty)
            },
            isCurrent: { true },
            makeFinalCommit: { recorder.currentCommit },
            updateDefinition: { recorder.definitionCommits.append($0) }
        )

        XCTAssertEqual(recorder.recordLookupCount, 1)
        XCTAssertEqual(
            recorder.definitionCommits,
            [
                LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员\nn. 管理人员\nn. 行政人员"
                ),
            ]
        )
    }

    func testSupersededLookupKeepsLookupCountButSkipsPartialDefinition() async {
        let recordStarted = LearningRecordGate()
        let allowRecordCompletion = LearningRecordGate()
        let recorder = LearningPersistenceRecorder()
        let task = Task { @MainActor in
            await LearningLookupPersistenceCoordinator.run(
                recordLookup: {
                    await recordStarted.open()
                    await allowRecordCompletion.wait()
                    recorder.recordLookupCount += 1
                },
                awaitResults: {
                    recorder.currentCommit = LearningDefinitionCommit(
                        word: "administrator",
                        definitionText: "partial"
                    )
                },
                isCurrent: { recorder.isCurrent },
                makeFinalCommit: { recorder.currentCommit },
                updateDefinition: { recorder.definitionCommits.append($0) }
            )
        }

        await recordStarted.wait()
        recorder.isCurrent = false
        task.cancel()
        await allowRecordCompletion.open()
        await task.value

        XCTAssertEqual(recorder.recordLookupCount, 1)
        XCTAssertTrue(recorder.definitionCommits.isEmpty)
    }
}

@MainActor
private final class LearningPersistenceRecorder {
    var recordLookupCount = 0
    var isCurrent = true
    var currentCommit: LearningDefinitionCommit?
    var definitionCommits: [LearningDefinitionCommit] = []
}

private actor LearningRecordGate {
    private var isOpen = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}

final class OverlayDictionarySectionDisplayTests: XCTestCase {
    func testChineseSourceHidesEmptySystemDictionarySection() {
        let content = OverlayContent(
            word: "权限",
            phonetic: nil,
            primaryTranslationState: .ready("permission", isFallback: false),
            usesCompactPrimaryTranslationStyle: true,
            dictionarySections: [
                OverlayDictionarySection(sourceType: .system, state: .empty),
            ],
            sourceLanguageIdentifier: "zh-Hans"
        )

        XCTAssertTrue(content.visibleDictionarySections.isEmpty)
    }

    func testChineseSourceKeepsReadySystemDictionarySection() {
        let content = OverlayContent(
            word: "权限",
            phonetic: nil,
            primaryTranslationState: .ready("permission", isFallback: false),
            usesCompactPrimaryTranslationStyle: true,
            dictionarySections: [
                OverlayDictionarySection(
                    sourceType: .system,
                    state: .ready(Self.dictionaryEntry(translation: "permission"))
                ),
            ],
            sourceLanguageIdentifier: "zh-Hans"
        )

        XCTAssertEqual(content.visibleDictionarySections.count, 1)
    }

    func testEnglishSourceKeepsEmptySystemDictionarySection() {
        let content = OverlayContent(
            word: "permission",
            phonetic: nil,
            primaryTranslationState: .ready("权限", isFallback: false),
            usesCompactPrimaryTranslationStyle: true,
            dictionarySections: [
                OverlayDictionarySection(sourceType: .system, state: .empty),
            ],
            sourceLanguageIdentifier: "en"
        )

        XCTAssertEqual(content.visibleDictionarySections.count, 1)
    }

    private static func dictionaryEntry(translation: String) -> DictionaryEntry {
        DictionaryEntry(
            word: "权限",
            phonetic: nil,
            definitions: [
                .init(
                    partOfSpeech: "",
                    field: nil,
                    meaning: translation,
                    translation: translation,
                    examples: []
                ),
            ],
            source: .systemDictionary,
            synonyms: []
        )
    }
}

@MainActor
final class TranslationBridgeCancellationTests: XCTestCase {
    private let target = Locale.Language(identifier: "en")

    func testQueuedRequestsKeepTheirOwnTranslationStrategies() async throws {
        guard #available(macOS 26.4, *) else { throw XCTSkip("Translation strategies require macOS 26.4") }
        let bridge = TranslationBridge()
        defer { bridge.cancelAllPendingRequests() }

        let word = Task { try await bridge.translate(text: "词", source: nil, target: target) }
        try await waitUntil { bridge.activeRequest != nil }
        let fastRequest = try XCTUnwrap(bridge.activeRequest)
        let batch = Task {
            try await bridge.translateBatch(texts: ["句子"], source: nil, target: target, strategy: .qualityPreferred)
        }
        try await waitUntil { !bridge.queuedRequests.isEmpty }
        let qualityRequest = try XCTUnwrap(bridge.queuedRequests.first)

        XCTAssertEqual(fastRequest.configuration.preferredStrategy, .lowLatency)
        XCTAssertEqual(qualityRequest.configuration.preferredStrategy, .highFidelity)
        XCTAssertEqual(fastRequest.strategy.makeLanguageAvailability().preferredStrategy, .lowLatency)
        XCTAssertEqual(qualityRequest.strategy.makeLanguageAvailability().preferredStrategy, .highFidelity)
        bridge.finishActiveRequest(id: fastRequest.id, result: .success(.single("word")))
        XCTAssertEqual(bridge.activeRequest?.configuration.preferredStrategy, .highFidelity)
        bridge.finishActiveRequest(id: qualityRequest.id, result: .success(.batch(["sentence"])))
        _ = try await (word.value, batch.value)
    }

    func testFastLanguagePackStatusIsIndependentOfSentenceStrategy() async throws {
        guard #available(macOS 26.4, *) else { throw XCTSkip("Translation strategies require macOS 26.4") }
        let manager = LanguagePackManager()
        let quality = await manager.checkLanguagePairQuiet(from: "en", to: "ja", strategy: .qualityPreferred)
        XCTAssertEqual(manager.getStatus(from: "en", to: "ja", strategy: .qualityPreferred), quality)
        XCTAssertNil(manager.getStatus(from: "en", to: "ja"))
        let fast = await manager.checkLanguagePairQuiet(from: "en", to: "ja")
        XCTAssertEqual(manager.getStatus(from: "en", to: "ja"), fast)
        XCTAssertEqual(manager.getStatus(from: "en", to: "ja", strategy: .qualityPreferred), quality)
    }

    func testCancellingQueuedBatchKeepsActiveSentenceAndNextWord() async throws {
        let bridge = TranslationBridge()
        defer { bridge.cancelAllPendingRequests() }
        let sentence = Task { try await bridge.translate(text: "句子", source: nil, target: target) }
        try await waitUntil { bridge.activeRequest != nil }
        let sentenceID = try XCTUnwrap(bridge.activeRequest?.id)

        let batchCancelled = expectation(description: "Queued batch returned its cancellation")
        let oldWord = Task {
            defer { batchCancelled.fulfill() }
            do {
                _ = try await bridge.translateBatch(texts: ["释义"], source: nil, target: target)
                XCTFail("Expected the queued batch to be cancelled")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
        }
        try await waitUntil { bridge.queuedRequests.count == 1 }
        let nextWord = Task { try await bridge.translate(text: "下一个", source: nil, target: target) }
        try await waitUntil { bridge.queuedRequests.count == 2 }

        oldWord.cancel()
        await fulfillment(of: [batchCancelled], timeout: 2)
        XCTAssertEqual(bridge.activeRequest?.id, sentenceID)
        XCTAssertEqual(bridge.queuedRequests.count, 1)
        bridge.finishActiveRequest(id: sentenceID, result: .success(.single("sentence")))
        let nextID = try XCTUnwrap(bridge.activeRequest?.id)
        bridge.finishActiveRequest(id: nextID, result: .success(.single("next")))
        let sentenceResult = try await sentence.value
        let nextResult = try await nextWord.value
        XCTAssertEqual(sentenceResult, "sentence")
        XCTAssertEqual(nextResult, "next")
    }

    func testCancellingActiveWordPromotesBatchAndIgnoresLateWordCompletion() async throws {
        let bridge = TranslationBridge()
        defer { bridge.cancelAllPendingRequests() }
        let oldWordCancelled = expectation(description: "Active word returned its cancellation")
        let oldWord = Task {
            defer { oldWordCancelled.fulfill() }
            do {
                _ = try await bridge.translate(text: "旧词", source: nil, target: target)
                XCTFail("Expected the active word to be cancelled")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
        }
        try await waitUntil { bridge.activeRequest != nil }
        let oldID = try XCTUnwrap(bridge.activeRequest?.id)
        let batch = Task { try await bridge.translateBatch(texts: ["一", "二"], source: nil, target: target) }
        try await waitUntil { bridge.queuedRequests.count == 1 }
        let queuedID = try XCTUnwrap(bridge.queuedRequests.first?.id)

        oldWord.cancel()
        await fulfillment(of: [oldWordCancelled], timeout: 2)
        bridge.finishActiveRequest(id: oldID, result: .success(.single("obsolete")))
        XCTAssertEqual(bridge.activeRequest?.id, queuedID)
        bridge.finishActiveRequest(id: queuedID, result: .success(.batch(["one", "two"])))
        let translations = try await batch.value
        XCTAssertEqual(translations, ["one", "two"])
        XCTAssertNil(bridge.activeRequest)
    }

    func testTimeoutReleasesRequestWithoutTranslationSession() async {
        let bridge = TranslationBridge()
        defer { bridge.cancelAllPendingRequests() }
        let timedOut = expectation(description: "Request timed out without a session")
        Task {
            defer { timedOut.fulfill() }
            do {
                _ = try await bridge.translate(text: "测试", source: nil, target: target, timeout: 0)
                XCTFail("Expected translation to time out")
            } catch {
                XCTAssertEqual(error as? TranslationError, .timeout)
            }
        }

        await fulfillment(of: [timedOut], timeout: 2)
        XCTAssertNil(bridge.activeRequest)
        XCTAssertTrue(bridge.queuedRequests.isEmpty)
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Translation request did not reach the expected queue state", file: file, line: line)
                throw CancellationError()
            }
            await Task.yield()
        }
    }
}
