import XCTest
@testable import SnapTra_Translator

final class OCRParagraphGroupingTests: XCTestCase {
    func testTokenTextsExtractsEnglishAndChineseTokensForChineseSourceLanguage() {
        let tokens = OCRService.tokenTexts(in: "HelloWorld 你好", language: "zh-Hans")

        XCTAssertEqual(tokens, ["Hello", "World", "你好"])
    }

    func testTokenTextsUsesChineseWordBoundariesForChineseSentence() {
        let sentence = "为什么很多人不相信农村老年人要养老金只有200块"
        let tokens = OCRService.tokenTexts(in: sentence, language: "zh-Hans")

        XCTAssertFalse(tokens.contains(sentence))
        XCTAssertTrue(tokens.contains("为什么"))
        XCTAssertTrue(tokens.contains("农村"))
        XCTAssertTrue(tokens.contains("老年人"))
        XCTAssertTrue(tokens.contains("养老金"))
    }

    func testTokenTextsUsesChineseWordBoundariesInMixedScriptSentence() {
        let sentence = "生产环境的 Mysql 和 Redis 都是部署在哪里的呢"
        let tokens = OCRService.tokenTexts(in: sentence, language: "zh-Hans")

        XCTAssertTrue(tokens.contains("Mysql"))
        XCTAssertTrue(tokens.contains("Redis"))
        XCTAssertTrue(tokens.contains("部署"))
    }

    func testTokenTextsUsesChineseWordBoundariesForProductFeatureLabels() {
        let labels = [
            "用户登录": ["用户", "登录"],
            "权限管理": ["权限", "管理"],
            "审计日志管理": ["审计", "日志", "管理"],
            "多数据源管理": ["多", "数据", "源", "管理"],
        ]

        for (label, expectedTokens) in labels {
            let tokens = OCRService.tokenTexts(in: label, language: "zh-Hans")

            XCTAssertFalse(tokens.contains(label), "Expected '\(label)' to be split into word tokens")
            for expectedToken in expectedTokens {
                XCTAssertTrue(
                    tokens.contains(expectedToken),
                    "Expected '\(label)' tokens \(tokens) to contain '\(expectedToken)'"
                )
            }
        }
    }

    func testTokenTextsRecoversEnglishWordSkippedByTokenizerInMixedText() {
        let tokens = OCRService.tokenTexts(in: "1.词典选择：Apple Dictionary，原词典内容：", language: "zh-Hans")

        XCTAssertTrue(tokens.contains("Apple"))
        XCTAssertTrue(tokens.contains("Dictionary"))
    }

    func testTokenTextsKeepsNonLatinLetterTokensForFixedLanguageLookups() {
        let tokens = OCRService.tokenTexts(in: "東京 test")

        XCTAssertTrue(tokens.contains("東京"))
        XCTAssertTrue(tokens.contains("test"))
    }

    func testTokenTextsKeepsAccentedLatinWordsIntact() {
        XCTAssertEqual(OCRService.tokenTexts(in: "café"), ["café"])
        XCTAssertEqual(OCRService.tokenTexts(in: "bibliothèque"), ["bibliothèque"])
        XCTAssertEqual(OCRService.tokenTexts(in: "mañana"), ["mañana"])
        XCTAssertEqual(OCRService.tokenTexts(in: "über"), ["über"])
        XCTAssertEqual(OCRService.tokenTexts(in: "cafe\u{301}"), ["cafe\u{301}"])
        XCTAssertEqual(OCRService.tokenTexts(in: "Café", language: "en"), ["Café"])
    }

    func testTokenTextsSplitsHyphenatedEnglishKeys() {
        let tokens = OCRService.tokenTexts(in: "embedding-dimension:")

        XCTAssertEqual(tokens, ["embedding", "dimension"])
    }

    func testTokenTextsSplitsCodeLikeValues() {
        XCTAssertEqual(OCRService.tokenTexts(in: "embedding-model:"), ["embedding", "model"])
        XCTAssertEqual(OCRService.tokenTexts(in: "embedding-url:"), ["embedding", "url"])
        XCTAssertEqual(OCRService.tokenTexts(in: "embeddingProvider:"), ["embedding", "Provider"])
        XCTAssertEqual(OCRService.tokenTexts(in: "qwen3-embedding:4b"), ["qwen", "embedding", "b"])
        XCTAssertEqual(OCRService.tokenTexts(in: "http://localhost:11434"), ["http", "localhost"])
    }

    func testResolvedTokenBoundingBoxPrefersValidPreciseBox() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.42, y: 0.41, width: 0.08, height: 0.07)
        let fallbackBox = CGRect(x: 0.38, y: 0.40, width: 0.12, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox
        )

        XCTAssertEqual(result, preciseBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenPreciseBoxEscapesParent() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.76, y: 0.41, width: 0.08, height: 0.07)
        let fallbackBox = CGRect(x: 0.52, y: 0.40, width: 0.12, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxKeepsCompatibleSubrangePreciseBox() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.39, y: 0.41, width: 0.20, height: 0.08)
        let fallbackBox = CGRect(x: 0.37, y: 0.40, width: 0.24, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, preciseBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxCoversParent() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = parentBox
        let fallbackBox = CGRect(x: 0.37, y: 0.40, width: 0.24, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxExtendsIntoSuffix() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let preciseBox = CGRect(x: 0.20, y: 0.40, width: 0.32, height: 0.10)
        let fallbackBox = CGRect(x: 0.20, y: 0.40, width: 0.20, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxExtendsIntoPrefix() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let preciseBox = CGRect(x: 0.20, y: 0.40, width: 0.32, height: 0.10)
        let fallbackBox = CGRect(x: 0.34, y: 0.40, width: 0.10, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxTargetsDifferentSegment() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.10, y: 0.40, width: 0.27, height: 0.10)
        let fallbackBox = CGRect(x: 0.39, y: 0.40, width: 0.27, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxKeepsPreciseBoxWhenCharacterFallbackDriftsInMixedScriptLine() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let preciseBox = CGRect(x: 0.62, y: 0.41, width: 0.08, height: 0.08)
        let fallbackBox = CGRect(x: 0.52, y: 0.40, width: 0.06, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true,
            allowsFallbackDrift: true
        )

        XCTAssertEqual(result, preciseBox)
    }

    func testSelectWordUsesPreciseMixedScriptBoxForChineseWord() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let deploymentBox = OCRService.resolvedTokenBoundingBox(
            preciseBox: CGRect(x: 0.62, y: 0.41, width: 0.08, height: 0.08),
            fallbackBox: CGRect(x: 0.52, y: 0.40, width: 0.06, height: 0.10),
            parentBox: parentBox,
            isSubrange: true,
            allowsFallbackDrift: true
        )

        let words = [
            RecognizedWord(
                text: "是",
                boundingBox: CGRect(x: 0.54, y: 0.40, width: 0.04, height: 0.10)
            ),
            RecognizedWord(
                text: "部署",
                boundingBox: deploymentBox ?? .zero
            ),
        ]

        let selected = OCRService.selectWord(
            from: words,
            normalizedPoint: CGPoint(x: 0.65, y: 0.45)
        )

        XCTAssertEqual(selected?.text, "部署")
    }

    func testSelectWordPrefersStrictHitBeforeExpandedEarlierWord() {
        let words = [
            RecognizedWord(
                text: "用不了",
                boundingBox: CGRect(x: 0.365, y: 0.40, width: 0.15, height: 0.10)
            ),
            RecognizedWord(
                text: "突然",
                boundingBox: CGRect(x: 0.52, y: 0.40, width: 0.20, height: 0.10)
            ),
        ]

        let selected = OCRService.selectWord(
            from: words,
            normalizedPoint: CGPoint(x: 0.523, y: 0.45)
        )

        XCTAssertEqual(selected?.text, "突然")
    }

    func testSelectWordFallsBackToSmallToleranceWhenCursorIsJustOutsideBox() {
        let words = [
            RecognizedWord(
                text: "突然",
                boundingBox: CGRect(x: 0.52, y: 0.40, width: 0.12, height: 0.10)
            ),
        ]

        let selected = OCRService.selectWord(
            from: words,
            normalizedPoint: CGPoint(x: 0.517, y: 0.45)
        )

        XCTAssertEqual(selected?.text, "突然")
    }

    func testSelectParagraphWithLanguageCheckFallsBackToChineseLineUnderCursor() {
        let lines = [
            RecognizedTextLine(
                text: "新物料维护",
                boundingBox: CGRect(x: 0.10, y: 0.40, width: 0.20, height: 0.08)
            ),
        ]

        let result = OCRService.selectParagraphWithLanguageCheck(
            from: [],
            lines: lines,
            normalizedPoint: CGPoint(x: 0.18, y: 0.44)
        )

        switch result {
        case .textLine(let line):
            XCTAssertEqual(line.text, "新物料维护")
        case .english, .hoveredText, .noText:
            XCTFail("Expected Chinese OCR line under cursor to be selected")
        }
    }

    func testGroupsAlignedEnglishLinesIntoSingleParagraph() {
        let lines = [
            RecognizedTextLine(
                text: "This is the first line of a paragraph.",
                boundingBox: CGRect(x: 0.10, y: 0.72, width: 0.46, height: 0.05)
            ),
            RecognizedTextLine(
                text: "This is the second line of the paragraph.",
                boundingBox: CGRect(x: 0.10, y: 0.64, width: 0.48, height: 0.05)
            ),
        ]

        let paragraphs = OCRService.groupParagraphs(from: lines)

        XCTAssertEqual(paragraphs.count, 1)
        XCTAssertEqual(
            paragraphs.first?.text,
            "This is the first line of a paragraph.\nThis is the second line of the paragraph."
        )
    }

    func testWrappedGameSentenceUsesOneTranslationInputAndKeepsOriginalOCRLines() throws {
        let lines = [
            line("Enemies have elemental weaknesses, and attacks", at: 0.72),
            line("with these elements will deal increased damage.", at: 0.66),
        ]
        let paragraph = try XCTUnwrap(OCRService.groupParagraphs(from: lines).first)
        let input = ParagraphTextStructure.fromRecognizedLines(paragraph.lines)
        let sentence = "Enemies have elemental weaknesses, and attacks with these elements will deal increased damage."

        XCTAssertEqual(paragraph.lines, lines)
        XCTAssertEqual(paragraph.text, lines.map(\.text).joined(separator: "\n"))
        XCTAssertEqual(input.translatableTexts, [sentence])
        XCTAssertEqual(input.renderedText, sentence)
        XCTAssertEqual(input.linePreservingText, lines.map(\.text).joined(separator: "\n"))

        let manualLines = OCRService.mergeHorizontallyAdjacentLineFragments(in: lines.reversed())
        XCTAssertEqual(ParagraphTextStructure.fromRecognizedLines(manualLines), input)
    }

    func testLinePreservingTextKeepsBylineAndBodyOnSeparateLinesForLLMInput() {
        let lines = [
            line("maki @makizuto · 2h", at: 0.905, width: 0.26),
            line("yessir, turning random ideas into products is peak", at: 0.834, width: 0.53),
        ]
        let structure = ParagraphTextStructure.fromRecognizedLines(lines)

        XCTAssertEqual(structure.translatableTexts, [
            "maki @makizuto · 2h yessir, turning random ideas into products is peak",
        ])
        XCTAssertEqual(
            structure.linePreservingText,
            "maki @makizuto · 2h\nyessir, turning random ideas into products is peak"
        )
    }

    func testLLMProvidersUseLinePreservingInputWhileClassicProvidersKeepStructuredText() {
        let structured = "maki @makizuto · 2h yessir"
        let linePreserving = "maki @makizuto · 2h\nyessir"

        XCTAssertEqual(
            SentenceTranslationSource.SourceType.omlx.translationInput(
                structuredText: structured,
                linePreservingText: linePreserving
            ),
            linePreserving
        )
        XCTAssertEqual(
            SentenceTranslationSource.SourceType.youdao.translationInput(
                structuredText: structured,
                linePreservingText: linePreserving
            ),
            structured
        )
        XCTAssertEqual(
            SentenceTranslationSource.SourceType.native.translationInput(
                structuredText: structured,
                linePreservingText: linePreserving
            ),
            structured
        )
    }

    func testOCRHeadingParagraphBreaksAndWrappedListsKeepTheirBoundaries() {
        let lines = [
            line("Combat tips", at: 0.90, width: 0.20),
            line("Enemies can be defeated", at: 0.84),
            line("with elemental attacks.", at: 0.78),
            line("Another paragraph begins here.", at: 0.65),
            line("1. Aim at a weak point", at: 0.59),
            line("when possible.", at: 0.53, x: 0.15),
            line("2. Recover stamina.", at: 0.47),
            line("", at: 0.41),
            line("End of tips.", at: 0.35),
        ]
        let input = ParagraphTextStructure.fromRecognizedLines(lines)

        XCTAssertEqual(input.translatableTexts, [
            "Combat tips", "Enemies can be defeated with elemental attacks.", "Another paragraph begins here.",
            "Aim at a weak point when possible.", "Recover stamina.", "End of tips.",
        ])
        XCTAssertTrue(input.renderedText.contains("1. Aim at a weak point when possible.\n2. Recover stamina.\n\n"))
        XCTAssertEqual(input.applyingTranslations(["A", "B", "C", "D", "E", "F"]), "A\nB\nC\n1. D\n2. E\n\nF")
    }

    func testOCRJoinsWrappedChineseAndJapaneseWithoutSpacesAndPreservesKoreanWordSpacing() {
        for (first, second, expected) in [
            ("敌人具有元素弱点，", "使用对应元素可以造成更多伤害。", "敌人具有元素弱点，使用对应元素可以造成更多伤害。"),
            ("この攻撃は", "とても強い。", "この攻撃はとても強い。"),
            ("이 공격은", "매우 강하다.", "이 공격은 매우 강하다."),
            ("A state-of-", "the-art tool.", "A state-of-the-art tool."),
        ] {
            let input = ParagraphTextStructure.fromRecognizedLines([line(first, at: 0.72), line(second, at: 0.66)])
            XCTAssertEqual(input.translatableTexts, [expected])
        }
    }

    func testOCRDoesNotJoinParagraphIndentsOrSideBySideText() {
        let lines = [
            line("Previous sentence.", at: 0.8),
            line("New indented paragraph.", at: 0.74, x: 0.18),
            line("Sidebar", at: 0.74, x: 0.75, width: 0.16),
        ]
        XCTAssertEqual(ParagraphTextStructure.fromRecognizedLines(lines).translatableTexts, lines.map(\.text))
    }

    func testEditingOCRTextDiscardsOCRWrappingAndRespectsUserLineBreaks() {
        let lines = [line("A wrapped", at: 0.72), line("sentence.", at: 0.66)]
        let structure = ParagraphTextStructure.fromRecognizedLines(lines)
        var content = ParagraphOverlayContent(originalText: "A wrapped\nsentence.", ocrStructure: structure, translationState: .loading)

        content.originalText = "A wrapped\nsentence."
        XCTAssertEqual(content.ocrStructure?.renderedText, "A wrapped sentence.")
        content.originalText = "First line\nMy second line"
        XCTAssertNil(content.ocrStructure)
        XCTAssertEqual(ParagraphTextStructure.fromText(content.originalText ?? "").translatableTexts, ["First line", "My second line"])
    }

    private func line(_ text: String, at y: CGFloat, x: CGFloat = 0.10, width: CGFloat = 0.48) -> RecognizedTextLine {
        RecognizedTextLine(text: text, boundingBox: CGRect(x: x, y: y, width: width, height: 0.04))
    }

    func testSelectsParagraphContainingPointerBeforeNearbyParagraph() {
        let paragraphs = [
            RecognizedParagraph(
                text: "First paragraph line one\nFirst paragraph line two",
                lines: [],
                boundingBox: CGRect(x: 0.10, y: 0.60, width: 0.40, height: 0.14)
            ),
            RecognizedParagraph(
                text: "Second paragraph line one\nSecond paragraph line two",
                lines: [],
                boundingBox: CGRect(x: 0.58, y: 0.58, width: 0.28, height: 0.12)
            ),
        ]

        let selected = OCRService.selectParagraph(
            from: paragraphs,
            normalizedPoint: CGPoint(x: 0.22, y: 0.66)
        )

        XCTAssertEqual(selected?.text, paragraphs[0].text)
    }

    func testIgnoresShortEnglishUiLabelsWhenBuildingParagraphs() {
        let lines = [
            RecognizedTextLine(
                text: "Download",
                boundingBox: CGRect(x: 0.10, y: 0.72, width: 0.12, height: 0.04)
            ),
            RecognizedTextLine(
                text: "Settings",
                boundingBox: CGRect(x: 0.10, y: 0.64, width: 0.12, height: 0.04)
            ),
        ]

        let paragraphs = OCRService.groupParagraphs(from: lines)

        XCTAssertTrue(paragraphs.isEmpty)
    }

    func testKeepsShortMultiWordHeadingWhenBuildingParagraphs() {
        let lines = [
            RecognizedTextLine(
                text: "Master Plan",
                boundingBox: CGRect(x: 0.10, y: 0.72, width: 0.18, height: 0.04)
            ),
        ]

        let paragraphs = OCRService.groupParagraphs(from: lines)

        XCTAssertEqual(paragraphs.map(\.text), ["Master Plan"])
    }

    func testParsesBulletLinesIntoListItemBlocks() {
        let lines = [
            RecognizedTextLine(
                text: "• Unlimited multi-agent parallel execution",
                boundingBox: CGRect(x: 0.10, y: 0.72, width: 0.42, height: 0.04)
            ),
            RecognizedTextLine(
                text: "• Automated orchestration from analysis to deployment",
                boundingBox: CGRect(x: 0.10, y: 0.66, width: 0.50, height: 0.04)
            ),
        ]

        let structure = ParagraphTextStructure.fromRecognizedLines(lines)

        XCTAssertEqual(
            structure.blocks,
            [
                ParagraphTextBlock(
                    kind: .listItem(marker: "•"),
                    bodyLines: ["Unlimited multi-agent parallel execution"]
                ),
                ParagraphTextBlock(
                    kind: .listItem(marker: "•"),
                    bodyLines: ["Automated orchestration from analysis to deployment"]
                ),
            ]
        )
        XCTAssertEqual(
            structure.renderedText,
            "• Unlimited multi-agent parallel execution\n• Automated orchestration from analysis to deployment"
        )
    }

    func testMergesIndentedContinuationIntoPreviousListItem() {
        let lines = [
            RecognizedTextLine(
                text: "• CLI compatibility: Claude, Gemini, Codex,",
                boundingBox: CGRect(x: 0.10, y: 0.72, width: 0.44, height: 0.04)
            ),
            RecognizedTextLine(
                text: "OpenCode, Qwen, OpenClaw",
                boundingBox: CGRect(x: 0.15, y: 0.66, width: 0.34, height: 0.04)
            ),
            RecognizedTextLine(
                text: "• Visual interface combined with command-line power",
                boundingBox: CGRect(x: 0.10, y: 0.60, width: 0.48, height: 0.04)
            ),
        ]

        let structure = ParagraphTextStructure.fromRecognizedLines(lines)

        XCTAssertEqual(
            structure.blocks,
            [
                ParagraphTextBlock(
                    kind: .listItem(marker: "•"),
                    bodyLines: [
                        "CLI compatibility: Claude, Gemini, Codex,",
                        "OpenCode, Qwen, OpenClaw",
                    ]
                ),
                ParagraphTextBlock(
                    kind: .listItem(marker: "•"),
                    bodyLines: ["Visual interface combined with command-line power"]
                ),
            ]
        )
    }

    func testApplyingTranslationsPreservesListMarkersAndOrder() {
        let structure = ParagraphTextStructure(
            blocks: [
                ParagraphTextBlock(kind: .listItem(marker: "•"), bodyLines: ["Unlimited multi-agent parallel execution"]),
                ParagraphTextBlock(kind: .plainLine, bodyLines: ["Keep existing shell behavior."]),
            ]
        )

        let rebuilt = structure.applyingTranslations(
            [
                "无限多代理并行执行",
                "保持现有面板行为。",
            ]
        )

        XCTAssertEqual(
            rebuilt,
            "• 无限多代理并行执行\n保持现有面板行为。"
        )
    }

    func testGroupParagraphsMergesSameBaselineFragmentsIntoSingleLine() {
        let lines = [
            RecognizedTextLine(
                text: "you",
                boundingBox: CGRect(x: 0.10, y: 0.72, width: 0.10, height: 0.06)
            ),
            RecognizedTextLine(
                text: "test some word",
                boundingBox: CGRect(x: 0.24, y: 0.721, width: 0.34, height: 0.059)
            ),
        ]

        let paragraphs = OCRService.groupParagraphs(from: lines)

        XCTAssertEqual(paragraphs.count, 1)
        XCTAssertEqual(paragraphs.first?.text, "you test some word")
        XCTAssertEqual(paragraphs.first?.lines.count, 1)
        XCTAssertEqual(paragraphs.first?.lines.first?.text, "you test some word")
    }

    func testGroupParagraphsDoesNotMergeFarSameBaselineColumns() {
        let lines = [
            RecognizedTextLine(
                text: "Primary content",
                boundingBox: CGRect(x: 0.10, y: 0.72, width: 0.20, height: 0.05)
            ),
            RecognizedTextLine(
                text: "Sidebar tools",
                boundingBox: CGRect(x: 0.56, y: 0.721, width: 0.18, height: 0.05)
            ),
        ]

        let paragraphs = OCRService.groupParagraphs(from: lines)

        XCTAssertEqual(paragraphs.count, 2)
        XCTAssertEqual(paragraphs.map(\.text), ["Primary content", "Sidebar tools"])
    }
}
