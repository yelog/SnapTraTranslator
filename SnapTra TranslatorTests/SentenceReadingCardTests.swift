import SwiftUI
import SwiftData
import XCTest
@testable import SnapTra_Translator

@MainActor
final class SentenceReadingCardTests: XCTestCase {
    func testWaitsOnlyWhileAllEnabledSourcesArePending() {
        var content = ParagraphOverlayContent(
            originalText: "Together AI model catalog now includes embedding and rerank model types.",
            translationState: .loading,
            serviceResults: [ServiceTranslationResult(sourceType: .omlx, modelName: nil, state: .loading)],
        )
        XCTAssertTrue(OverlayState.paragraphLoading.waitsForFirstParagraphOutput(hidesOriginalText: true))
        XCTAssertTrue(OverlayState.paragraphResult(content).waitsForFirstParagraphOutput(hidesOriginalText: true))
        XCTAssertFalse(OverlayState.paragraphResult(content).waitsForFirstParagraphOutput(hidesOriginalText: false))

        content.serviceResults[0].state = .ready("Together AI 的模型目录")
        XCTAssertFalse(OverlayState.paragraphResult(content).waitsForFirstParagraphOutput(hidesOriginalText: true))
        content.serviceResults[0].state = .loading
        content.translationState = .failed("Unavailable")
        XCTAssertFalse(OverlayState.paragraphResult(content).waitsForFirstParagraphOutput(hidesOriginalText: true))
        content.showsNativeTranslation = false
        XCTAssertTrue(OverlayState.paragraphResult(content).waitsForFirstParagraphOutput(hidesOriginalText: true))
    }

    func testFailedRecognitionAndManualInputAppearImmediately() {
        let errorState = OverlayState.paragraphResult(ParagraphOverlayContent(translationState: .failed("No text")))
        XCTAssertFalse(errorState.waitsForFirstParagraphOutput(hidesOriginalText: true))
        let input = OverlayState.paragraphResult(ParagraphOverlayContent(
            translationState: .loading,
            isManualInputFallback: true,
        ))
        XCTAssertFalse(input.waitsForFirstParagraphOutput(hidesOriginalText: true))

        let emptyTextEntry = OverlayState.paragraphResult(ParagraphOverlayContent(
            translationState: .failed(""),
            showsNativeTranslation: false,
            isManualInputFallback: true,
            isManualTextEntry: true,
        ))
        XCTAssertFalse(emptyTextEntry.waitsForFirstParagraphOutput(hidesOriginalText: true))
    }

    func testWakeRecoveryDoesNotClearResultPresentedAfterWake() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = false
        model.settings.playWordPronunciation = false
        model.settings.copyWord = false
        model.settings.dictionarySources = []

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.post(name: NSWorkspace.willSleepNotification, object: NSWorkspace.shared)
        workspaceCenter.post(name: NSWorkspace.didWakeNotification, object: NSWorkspace.shared)

        let screenFrame = try XCTUnwrap(NSScreen.main?.visibleFrame)
        model.updateOverlay(
            state: .result(OverlayContent(
                word: "lantern",
                phonetic: nil,
                primaryTranslationState: .ready("灯笼", isFallback: false),
                usesCompactPrimaryTranslationStyle: true
            )),
            anchor: CGPoint(x: screenFrame.midX, y: screenFrame.midY)
        )
        workspaceCenter.post(name: NSWorkspace.screensDidWakeNotification, object: NSWorkspace.shared)
        workspaceCenter.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: NSWorkspace.shared)

        try await Task.sleep(for: .milliseconds(1_000))

        guard case .result(let content) = model.overlayState else {
            return XCTFail("Wake recovery cleared the new result")
        }
        XCTAssertEqual(content.word, "lantern")
        XCTAssertTrue(model.overlayWindowController.isVisible)
    }

    private func makeModel(suite: String = "SentenceReadingCardTests.\(UUID().uuidString)") throws -> AppModel {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.learningEnabled = false
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return AppModel(
            settings: settings, modelContext: ModelContext(container),
            sentenceTranslationService: SentenceTranslationService(session: .mockLLM)
        )
    }

    func testDismissingOverlayPreservesDisplayedLanguagePackStatus() async throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("Translation requires macOS 15") }
        let model = try makeModel()
        let manager = try XCTUnwrap(model.languagePackManager)
        let status = await manager.checkLanguagePairQuiet(from: "en", to: "ja")
        model.dismissOverlay()
        XCTAssertEqual(manager.getStatus(from: "en", to: "ja"), status)
    }

    func testWordDirectionUsesTheClickedTextAndHonorsBidirectionalLookupForMixedScripts() {
        let paragraph = ParagraphOverlayContent(
            translationState: .ready("I use Antigravity."),
            sourceLanguageIdentifier: "zh-Hans", selectedTargetLanguageIdentifier: "en"
        )
        let pair = LookupLanguagePair(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        let configuredPair = LookupLanguagePair(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        XCTAssertEqual(
            paragraph.wordLanguagePair(
                for: "use", from: .translation, configuredPair: configuredPair, bidirectional: false
            ),
            pair.reversed()
        )
        XCTAssertEqual(
            paragraph.wordLanguagePair(
                for: "使用", from: .original, configuredPair: configuredPair, bidirectional: false
            ),
            pair
        )
        XCTAssertEqual(
            paragraph.wordLanguagePair(
                for: "Antigravity", from: .original, configuredPair: configuredPair, bidirectional: true
            ),
            pair.reversed()
        )
    }

    func testReadingCardWordDirectionUsesGlobalPairInsteadOfTheCardsCurrentDirection() {
        let paragraph = ParagraphOverlayContent(
            originalText: "La bibliothèque ferme à dix-huit heures.",
            translationState: .ready("图书馆下午六点关门。"),
            sourceLanguageIdentifier: "fr",
            selectedTargetLanguageIdentifier: "zh-Hans"
        )
        let configuredPair = LookupLanguagePair(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        XCTAssertEqual(
            paragraph.wordLanguagePair(
                for: "中文", from: .translation, configuredPair: configuredPair, bidirectional: true
            ),
            LookupLanguagePair(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
        XCTAssertEqual(
            paragraph.wordLanguagePair(
                for: "bibliothèque", from: .original, configuredPair: configuredPair, bidirectional: true
            ),
            LookupLanguagePair(sourceIdentifier: "fr", targetIdentifier: "zh-Hans")
        )
    }

    func testWordSourceMenuCorrectsOnlyThisLookupAndPreservesItsContext() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = false
        model.settings.copyWord = false
        model.settings.playWordPronunciation = false
        model.settings.dictionarySources = []
        model.settings.learningEnabled = true
        // Same-language lookup completes locally without installed packs or a live translation session.
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "en"
        let history = LearningLookup()
        await model.learningService.recordLookup(
            word: "corner", definitionText: "old", sourceLanguageIdentifier: "fr", lookup: history
        )
        var word = OverlayContent(
            word: "corner", phonetic: nil,
            primaryTranslationState: .failed("Missing pack", needsLanguagePack: true),
            usesCompactPrimaryTranslationStyle: false, sourceLanguageIdentifier: "fr", targetLanguageIdentifier: "en"
        )
        word.readingContext = WordReadingContext(
            word: word.word, line: "corner vertices", token: NSRange(location: 0, length: 6)
        )
        word.lookupID = UUID()
        word.historyLookup = history
        var sentence = ParagraphOverlayContent(translationState: .ready("Saved sentence"))
        sentence.contextWord = word
        model.overlayState = .paragraphResult(sentence)
        model.returnToWord()
        let previousID = try XCTUnwrap(model.activeLookupID)
        let controller = model.overlayWindowController
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        func popUpButton(in view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton { return button }
            return view.subviews.lazy.compactMap { popUpButton(in: $0) }.first
        }
        let button = try XCTUnwrap(popUpButton(in: XCTUnwrap(window.contentView)))
        let menu = try XCTUnwrap(button.menu)
        let chooseEnglish: @MainActor @Sendable () -> Void = {
            defer { menu.cancelTrackingWithoutAnimation() }
            XCTAssertTrue(controller.isTrackingMenu)
            model.handleTapKeptOverlayMouseMoved(to: CGPoint(x: -1000, y: -1000))
            XCTAssertTrue(window.isVisible)
            let index = menu.indexOfItem(withTitle: TranslationLanguages.localizedName(for: "en"))
            guard index >= 0 else { return XCTFail("Missing English source option") }
            menu.performActionForItem(at: index)
        }
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: menu, queue: nil
        ) { _ in
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated(chooseEnglish)
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        button.performClick(nil)
        let record = try XCTUnwrap(model.modelContext.fetch(FetchDescriptor<WordRecord>()).first)
        let deadline = ContinuousClock.now + .seconds(2)
        while record.sourceLanguageIdentifier != "en", ContinuousClock.now < deadline { await Task.yield() }
        XCTAssertFalse(controller.isTrackingMenu)
        XCTAssertEqual(record.lookupCount, 1)
        XCTAssertEqual(record.sourceLanguageIdentifier, "en")
        XCTAssertEqual(record.definitionText, "corner")
        guard case .result(let updated) = model.overlayState else { return XCTFail("Word card disappeared") }
        XCTAssertEqual(updated.sourceLanguageIdentifier, "en")
        XCTAssertEqual(updated.readingContext, word.readingContext)
        XCTAssertEqual(updated.historyLookup, history)
        XCTAssertNotEqual(updated.lookupID, previousID)
        model.changeWordSource(to: "es", lookupID: previousID)
        XCTAssertEqual(model.activeLookupID, updated.lookupID)
        XCTAssertEqual(model.settings.sourceLanguage, "en")
        XCTAssertEqual(model.settings.targetLanguage, "en")
    }

    func testChangingChildWordLanguageKeepsSentenceAndRejectsLateActions() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = false
        model.settings.playWordPronunciation = false
        model.settings.copyWord = false
        model.settings.dictionarySources = []
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "zh-Hans"
        model.settings.bidirectionalTranslationEnabled = true
        let sentence = ParagraphOverlayContent(
            originalText: "Je mange du pain.", translationState: .ready("我在吃面包。"),
            sourceLanguageIdentifier: "fr", selectedTargetLanguageIdentifier: "zh-Hans"
        )
        let anchor = CGPoint(x: 400, y: 400)
        model.updateOverlay(state: .paragraphResult(sentence), anchor: anchor)
        model.lookupParagraphWord("pain", from: .original, at: anchor)
        let deadline = ContinuousClock.now + .seconds(2)
        while model.paragraphWordContent == nil, ContinuousClock.now < deadline { await Task.yield() }
        let original = try XCTUnwrap(model.paragraphWordContent)
        XCTAssertEqual(original.sourceLanguageIdentifier, "fr")
        let originalID = try XCTUnwrap(original.lookupID)
        model.changeWordSource(to: "en", lookupID: originalID)
        while model.paragraphWordContent?.lookupID == originalID, ContinuousClock.now < deadline { await Task.yield() }
        let corrected = try XCTUnwrap(model.paragraphWordContent)
        XCTAssertEqual(corrected.sourceLanguageIdentifier, "en")
        XCTAssertEqual(corrected.targetLanguageIdentifier, "zh-Hans")
        XCTAssertEqual(corrected.historyLookup, original.historyLookup)
        XCTAssertEqual(model.overlayState, .paragraphResult(sentence))
        XCTAssertTrue(model.paragraphWordWindowController.isVisible)
        model.dismissParagraphWord()
        model.changeWordSource(to: "fr", lookupID: try XCTUnwrap(corrected.lookupID))
        await Task.yield()
        XCTAssertNil(model.paragraphWordContent)
        XCTAssertEqual(model.overlayState, .paragraphResult(sentence))
    }

    func testEditingOriginalTextInvalidatesTheResolvedDirection() {
        do {
            let model = try makeModel()
            defer { model.dismissOverlay() }
            let paragraph = ParagraphOverlayContent(
                originalText: "朋友们在讨论黑色星期五。",
                translationState: .ready("Friends are discussing Black Friday."),
                sourceLanguageIdentifier: "zh-Hans",
                selectedTargetLanguageIdentifier: "en"
            )
            let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1200, height: 800)
            model.overlayState = .paragraphLoading
            model.updateOverlay(
                state: .paragraphResult(paragraph),
                anchor: CGPoint(x: screen.midX, y: screen.midY)
            )

            model.updateParagraphOriginalText("La bibliothèque ferme à dix-huit heures.")

            guard case .paragraphResult(let updated) = model.overlayState else {
                XCTFail("Expected a paragraph result")
                return
            }
            XCTAssertNil(updated.sourceLanguageIdentifier)
            XCTAssertNil(updated.selectedTargetLanguageIdentifier)
            XCTAssertTrue(updated.languageOptions.isEmpty)
            XCTAssertTrue(updated.isEditingUntranslatedText)
            XCTAssertTrue(updated.requestedResults.isEmpty)
            XCTAssertNil(updated.nativeResult.readableText)
            XCTAssertFalse(updated.canRequestComparison)
        } catch {
            XCTFail("Failed to create model: \(error)")
        }
    }

    func testLookingUpWordsInAReadingCardKeepsItsTranslationAndDismissesInOrder() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "zh-Hans"
        model.settings.bidirectionalTranslationEnabled = true
        model.settings.continuousTranslation = false
        model.settings.playWordPronunciation = false
        model.settings.copyWord = false
        model.settings.dictionarySources = []
        model.settings.hideOriginalTextInSentenceOverlay = false
        model.settings.sentenceTranslationPresentationMode = .overlayPanel
        model.settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .omlx, isEnabled: true),
            .init(id: UUID(), type: .native, isEnabled: true),
        ]

        var paragraph = ParagraphOverlayContent(
            originalText: "朋友们在讨论黑色星期五。",
            translationState: .ready("Friends are discussing Black Friday."),
            serviceResults: [.init(sourceType: .omlx, modelName: nil, state: .loading)],
            sourceLanguageIdentifier: "zh-Hans",
            selectedTargetLanguageIdentifier: "en"
        )
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let anchor = CGPoint(x: screen.midX, y: screen.midY)
        model.updateOverlay(state: .paragraphResult(paragraph), anchor: anchor)
        let parent = try XCTUnwrap(model.overlayWindowController.window)
        let root = try XCTUnwrap(parent.contentView)

        func textView(containing word: String, in view: NSView) -> WordLookupTextView? {
            if let text = view as? WordLookupTextView, text.string.contains(word) { return text }
            return view.subviews.lazy.compactMap { textView(containing: word, in: $0) }.first
        }
        func lookup(_ word: String) async throws -> OverlayContent {
            model.overlayWindowController.refreshLayoutIfNeeded()
            parent.layoutIfNeeded()
            let text = try XCTUnwrap(textView(containing: word, in: root))
            let container = try XCTUnwrap(text.textContainer)
            let layout = try XCTUnwrap(text.layoutManager)
            layout.ensureLayout(for: container)
            let range = (text.string as NSString).range(of: word)
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            let glyphCenter = CGPoint(x: text.textContainerOrigin.x + rect.midX, y: text.textContainerOrigin.y + rect.midY)
            let layoutDeadline = ContinuousClock.now + .seconds(1)
            while root.hitTest(text.convert(glyphCenter, to: nil)) !== text, ContinuousClock.now < layoutDeadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            let point = text.convert(glyphCenter, to: nil)
            XCTAssertTrue(root.hitTest(point) === text, "Expected the visible glyph of \(word) to receive the click")
            for count in 1...2 {
                func event(_ type: NSEvent.EventType) throws -> NSEvent {
                    try XCTUnwrap(NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: parent.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: 1
                    ))
                }
                NSApp.postEvent(try event(.leftMouseUp), atStart: true)
                parent.sendEvent(try event(.leftMouseDown))
            }
            XCTAssertEqual(text.selectedRange(), range, "Double-click should select \(word)")
            let deadline = ContinuousClock.now + .seconds(1)
            while model.paragraphWordContent?.word != word, ContinuousClock.now < deadline {
                await Task.yield()
            }
            let content = try XCTUnwrap(model.paragraphWordContent)
            XCTAssertEqual(content.word, word)
            let visible = try XCTUnwrap(textView(containing: word, in: root))
            XCTAssertEqual(visible.selectedRange(), range, "Showing a word card should preserve the selection of \(word)")
            return content
        }

        let translatedWord = try await lookup("Friday")
        XCTAssertEqual(translatedWord.sourceLanguageIdentifier, "en")
        XCTAssertEqual(translatedWord.targetLanguageIdentifier, "zh-Hans")
        let child = try XCTUnwrap(model.paragraphWordWindowController.window)
        XCTAssertTrue(child.isVisible)
        XCTAssertTrue(child.parent === parent)

        paragraph.serviceResults[0].state = .ready("They are talking about Black Friday.")
        model.updateOverlay(state: .paragraphResult(paragraph))
        XCTAssertEqual(model.paragraphWordContent?.word, "Friday")
        let alternative = try await lookup("talking")
        XCTAssertEqual(alternative.targetLanguageIdentifier, "zh-Hans")
        let originalWord = try await lookup("朋友")
        XCTAssertEqual(originalWord.sourceLanguageIdentifier, "zh-Hans")
        XCTAssertEqual(originalWord.targetLanguageIdentifier, "en")
        XCTAssertTrue(model.paragraphWordWindowController.window === child)
        XCTAssertEqual(model.overlayState, .paragraphResult(paragraph))

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: parent.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        XCTAssertTrue(model.handleOverlayEscapeKey(escape))
        XCTAssertNil(model.paragraphWordContent)
        XCTAssertFalse(child.isVisible)
        XCTAssertTrue(parent.isVisible)
        XCTAssertEqual(model.overlayState, .paragraphResult(paragraph))
        XCTAssertTrue(model.handleOverlayEscapeKey(escape))
        XCTAssertFalse(parent.isVisible)
    }

    func testCursorLineScanSurvivesPersistentReleaseBeforeOrAfterRecognition() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        let lineRect = CGRect(x: 104, y: 320, width: 512, height: 18)
        let anchor = CGPoint(x: lineRect.midX, y: lineRect.midY)
        let content = ParagraphOverlayContent(originalText: "我用 AI 给 Java 写了个指标", translationState: .loading)

        for releaseBeforeResult in [false, true] {
            model.overlayState = .paragraphLoading
            if releaseBeforeResult { model.handlePersistentSentenceOverlayRelease() }
            model.setParagraphSourceRegion(lineRect, selectionMode: .cursorParagraph)
            model.updateOverlay(state: .paragraphResult(content), anchor: anchor)
            if !releaseBeforeResult { model.handlePersistentSentenceOverlayRelease() }
            XCTAssertTrue(model.isParagraphOverlayPinned)
            XCTAssertEqual(model.visibleSourceHighlightFrame, lineRect)

            var translated = content
            translated.translationState = .ready("I wrote a Java metric using AI.")
            model.updateOverlay(state: .paragraphResult(translated))
            XCTAssertEqual(model.visibleSourceHighlightFrame, lineRect)
            model.dismissOverlay()
            XCTAssertNil(model.visibleSourceHighlightFrame)
        }
    }

    func testContentRefreshKeepsCursorToSourceMotionInFlight() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = false
        model.settings.hideOriginalTextInSentenceOverlay = false
        model.settings.sentenceTranslationPresentationMode = .overlayPanel

        let sourceRect = CGRect(x: screen.minX + 24, y: screen.midY + 60, width: 400, height: 24)
        let anchor = CGPoint(x: sourceRect.minX + 100, y: sourceRect.midY)
        let controller = model.overlayWindowController
        let window = try XCTUnwrap(controller.window)
        model.updateOverlay(state: .paragraphLoading, anchor: anchor)
        let presentationDeadline = ContinuousClock.now + .seconds(1)
        while !controller.isVisible, ContinuousClock.now < presentationDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let startFrame = try XCTUnwrap(controller.visibleFrame)
        let initialOpacity = window.alphaValue
        XCTAssertGreaterThan(startFrame.minX, sourceRect.minX)

        model.setParagraphSourceRegion(sourceRect, selectionMode: .cursorParagraph)
        var content = ParagraphOverlayContent(
            originalText: "A sentence to translate",
            translationState: .loading
        )
        model.updateOverlay(state: .paragraphResult(content))
        controller.refreshLayoutIfNeeded(at: anchor)
        XCTAssertEqual(controller.visibleFrame?.minX, startFrame.minX)
        XCTAssertEqual(window.alphaValue, initialOpacity)

        let deadline = ContinuousClock.now + .seconds(1)
        var didRefreshDuringMotion = false
        while ContinuousClock.now < deadline {
            let frame = try XCTUnwrap(controller.visibleFrame)
            if !didRefreshDuringMotion, frame.minX > sourceRect.minX + 1, frame.minX < startFrame.minX {
                let opacity = window.alphaValue
                content.translationState = .ready("第一段译文。\n第二段译文。")
                model.updateOverlay(state: .paragraphResult(content))
                controller.refreshLayoutIfNeeded(at: anchor)
                XCTAssertEqual(controller.visibleFrame?.minX, frame.minX)
                XCTAssertEqual(window.alphaValue, opacity)
                didRefreshDuringMotion = true
            }
            if frame.minX == sourceRect.minX, window.alphaValue == 1 {
                break
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        let settledFrame = try XCTUnwrap(controller.visibleFrame)
        XCTAssertTrue(didRefreshDuringMotion)
        XCTAssertEqual(settledFrame.minX, sourceRect.minX)
        XCTAssertEqual(settledFrame.maxY, sourceRect.minY - 8, accuracy: 0.5)
        XCTAssertGreaterThan(settledFrame.height, startFrame.height)
        XCTAssertEqual(window.alphaValue, 1)
    }

    func testWordLookupClearsPreviousSentenceScanAndKeepsOnlyTheCardAfterTap() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.keepWordOverlayAfterTap = true
        let sentenceRect = CGRect(x: 184, y: 264, width: 320, height: 32)
        model.setParagraphSourceRegion(sentenceRect, selectionMode: .cursorParagraph)
        XCTAssertEqual(model.visibleSourceHighlightFrame, sentenceRect)
        model.handleHotkeyTrigger()
        XCTAssertNil(model.visibleSourceHighlightFrame)
        XCTAssertNil(model.activeParagraphRect)

        var content = OverlayContent(
            word: "Table",
            phonetic: nil,
            primaryTranslationState: .loading,
            usesCompactPrimaryTranslationStyle: false
        )
        model.updateOverlay(state: .result(content), anchor: sentenceRect.origin)
        XCTAssertNil(model.visibleSourceHighlightFrame)
        model.handleHotkeyTapRelease()
        content.primaryTranslationState = .ready("餐桌", isFallback: false)
        model.updateOverlay(state: .result(content))
        XCTAssertTrue(model.isTapKeptOverlayPresented)
        XCTAssertEqual(model.overlayState, .result(content))
        XCTAssertNil(model.visibleSourceHighlightFrame)
    }

    func testManualSelectionKeepsItsAnchorWithoutStartingOrRetainingAnAutomaticScan() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.doubleTapSentenceTranslationMode = .cursorParagraph
        let automatic = CGRect(x: 100, y: 220, width: 400, height: 22)
        let manual = automatic.insetBy(dx: -8, dy: -4)
        model.setParagraphSourceRegion(automatic, selectionMode: .cursorParagraph)
        XCTAssertEqual(model.visibleSourceHighlightFrame, automatic)

        model.setParagraphSourceRegion(manual, selectionMode: .manualRegion)
        model.overlayState = .paragraphLoading
        model.handlePersistentSentenceOverlayRelease()
        model.updateOverlay(state: .paragraphResult(
            ParagraphOverlayContent(originalText: "Table", translationState: .ready("表格"))
        ))
        XCTAssertTrue(model.isParagraphOverlayPinned)
        XCTAssertEqual(model.activeParagraphRect, manual)
        XCTAssertNil(model.visibleSourceHighlightFrame)
    }

    func testCompactResultFollowsProviderOrderAndUsesAvailableOutput() {
        let priority: [SentenceTranslationSource.SourceType] = [.bing, .native, .omlx]
        var content = ParagraphOverlayContent(
            originalText: "Press Start", translationState: .ready("开始"),
            serviceResults: [
                .init(sourceType: .bing, modelName: nil, state: .loading),
                .init(sourceType: .omlx, modelName: nil, state: .ready("按开始")),
            ]
        )
        func sources() -> ParagraphReadingSources {
            ParagraphReadingSources(content: content, priority: priority)
        }
        XCTAssertEqual(sources().results.map(\.sourceType), priority)
        XCTAssertEqual(sources().primary.sourceType, .native)
        content.serviceResults[0].state = .ready("按下开始键")
        XCTAssertEqual(sources().primary.sourceType, .bing)
        XCTAssertEqual(sources().visibleResults(expanded: false).map(\.sourceType), [.bing])
        XCTAssertEqual(sources().visibleResults(expanded: true).map(\.sourceType), priority)
        content.serviceResults[0].state = .failed("Unavailable")
        content.translationState = .ready("  ")
        XCTAssertEqual(sources().primary.sourceType, .omlx)
        content.serviceResults[1].state = .loading
        XCTAssertEqual(sources().primary.sourceType, .bing)
        XCTAssertEqual(sources().primary.state, .failed("Unavailable"))
    }

    func testMoreMenuProtectsSentenceCardUntilMenuTrackingEnds() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = false
        model.settings.keepWordOverlayAfterTap = true
        let state = OverlayState.paragraphResult(ParagraphOverlayContent(
            originalText: "联系方式", translationState: .ready("Contact Information")
        ))
        let controller = model.overlayWindowController
        let window = try XCTUnwrap(controller.window)
        let root = try XCTUnwrap(window.contentView)
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        func popUpButton(in view: NSView) -> NSPopUpButton? {
            if let button = view as? NSPopUpButton { return button }
            return view.subviews.lazy.compactMap { popUpButton(in: $0) }.first
        }

        for pinned in [false, true] {
            model.updateOverlay(state: state, anchor: CGPoint(x: screen.midX, y: screen.midY))
            if pinned {
                model.handlePersistentSentenceOverlayRelease()
            } else {
                model.handleHotkeyTapRelease()
                XCTAssertTrue(model.isTapKeptOverlayPresented)
            }
            window.layoutIfNeeded()
            let button = try XCTUnwrap(popUpButton(in: root))
            let menu = try XCTUnwrap(button.menu)
            let outside = CGPoint(x: max(window.frame.maxX, NSEvent.mouseLocation.x) + 64, y: window.frame.minY - 64)
            let autoReadAloud = model.settings.playSentencePronunciation
            var exercisedTracking = false
            let exerciseMenu: @MainActor @Sendable () -> Void = {
                defer { menu.cancelTrackingWithoutAnimation() }
                exercisedTracking = true
                XCTAssertTrue(controller.isTrackingMenu)
                if pinned {
                    XCTAssertFalse(model.handleParagraphOutsideMouseDown(at: outside))
                } else {
                    model.handleTapKeptOverlayMouseMoved(to: outside)
                }
                XCTAssertFalse(model.handleOverlayEscapeKey(escape))
                XCTAssertEqual(model.overlayState, state)
                XCTAssertTrue(window.isVisible)
                if !pinned {
                    let index = menu.indexOfItem(withTitle: L("Auto Read Aloud"))
                    guard index >= 0 else { return XCTFail("Missing Auto Read Aloud menu item") }
                    menu.performActionForItem(at: index)
                }
            }
            // Run after all begin-tracking observers, inside the native menu's event loop.
            let observer = NotificationCenter.default.addObserver(
                forName: NSMenu.didBeginTrackingNotification, object: menu, queue: nil
            ) { _ in
                RunLoop.main.perform(inModes: [.common]) {
                    MainActor.assumeIsolated(exerciseMenu)
                }
            }
            button.performClick(nil)
            NotificationCenter.default.removeObserver(observer)
            XCTAssertTrue(exercisedTracking)
            XCTAssertFalse(controller.isTrackingMenu)
            XCTAssertTrue(window.isVisible)

            if pinned {
                XCTAssertTrue(model.handleParagraphOutsideMouseDown(at: outside))
            } else {
                XCTAssertEqual(model.settings.playSentencePronunciation, !autoReadAloud)
                model.handleTapKeptOverlayMouseMoved(to: NSEvent.mouseLocation)
                XCTAssertTrue(window.isVisible)
                model.handleTapKeptOverlayMouseMoved(to: outside)
            }
            XCTAssertFalse(window.isVisible)
        }
    }

    func testComparisonButtonExpandsAndCollapsesBothTranslationsAndCopiesThePrimary() async throws {
        let model = try makeModel()
        model.settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .bing, isEnabled: true),
            .init(id: UUID(), type: .native, isEnabled: true),
        ]
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let system = "系统翻译的结果"
        let bing = "必应翻译的结果"
        model.overlayState = .paragraphResult(ParagraphOverlayContent(
            originalText: "First line.\nSecond line.",
            translationState: .ready(system),
            serviceResults: [.init(sourceType: .bing, modelName: nil, state: .ready(bing), isComplete: true)]
        ))
        let host = NSHostingView(rootView: OverlayView(paragraphOverlayMaxSize: CGSize(width: 500, height: 320))
            .environmentObject(model)
            .environment(\.translationPasteboard, pasteboard))
        let panel = NSPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        func visibleTexts(in view: NSView) -> [String] {
            if let text = view as? WordLookupTextView { return [text.string] }
            return view.subviews.flatMap(visibleTexts)
        }
        func clickHeader(trailingOffset: CGFloat) async throws {
            let point = NSPoint(x: panel.frame.width - trailingOffset, y: panel.frame.height - 22)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                panel.sendEvent(event)
            }
            await Task.yield()
            panel.setContentSize(host.fittingSize)
            panel.layoutIfNeeded()
        }

        XCTAssertEqual(Set(visibleTexts(in: host)), Set([bing, system]))
        try await clickHeader(trailingOffset: 49)
        XCTAssertEqual(visibleTexts(in: host), [bing])
        // In the unpinned results header the trailing controls are More, Copy
        // and the provider disclosure. Copy moves into each row when expanded.
        try await clickHeader(trailingOffset: 49)
        XCTAssertEqual(pasteboard.string(forType: .string), bing)
        try await clickHeader(trailingOffset: 72)
        XCTAssertEqual(Set(visibleTexts(in: host)), Set([bing, system]))
        try await clickHeader(trailingOffset: 49)
        XCTAssertEqual(visibleTexts(in: host), [bing])
    }

    func testOpeningComparisonResizesTheVisibleWindowToBothShortTranslations() async throws {
        let suite = "SentenceReadingCardTests.\(UUID().uuidString)"
        let model = try makeModel(suite: suite)
        defer { model.dismissOverlay() }
        let savedSize = SentencePopupSize(width: 485, maxHeight: 140)
        model.settings.sentencePopupSize = savedSize
        model.settings.continuousTranslation = false
        model.settings.sentenceTranslationPresentationMode = .overlayPanel
        model.settings.hideOriginalTextInSentenceOverlay = true
        model.settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .native, isEnabled: true),
            .init(id: UUID(), type: .omlx, isEnabled: true),
        ]
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let source = CGRect(x: screen.midX - 240, y: screen.midY, width: 480, height: 46)
        model.setParagraphSourceRegion(source, selectionMode: .cursorParagraph)
        let system = "敌人有元素弱点，使用这些元素的攻击将造成更大的伤害。"
        let omlx = "敌人有元素弱点，使用这些元素攻击会造成额外伤害。"
        var content = ParagraphOverlayContent(
            originalText: "Enemies have elemental weaknesses, and attacks\nwith these elements will deal increased damage.",
            translationState: .ready(system),
            serviceResults: [.init(sourceType: .omlx, modelName: "Local", state: .ready(omlx), duration: 0.7, isComplete: true)],
            sourceLanguageIdentifier: "en", selectedTargetLanguageIdentifier: "zh-Hans"
        )
        model.updateOverlay(state: .paragraphResult(content), anchor: CGPoint(x: source.midX, y: source.midY))
        model.handlePersistentSentenceOverlayRelease()
        XCTAssertTrue(model.isParagraphOverlayPinned)
        let window = try XCTUnwrap(model.overlayWindowController.window)
        let root = try XCTUnwrap(window.contentView)
        func waitForLayout(_ settled: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(1)
            while !settled(), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        func clickComparison(trailingOffset: CGFloat) throws {
            let point = NSPoint(x: window.frame.width - trailingOffset, y: window.frame.height - 22)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                window.sendEvent(event)
            }
        }

        try await waitForLayout { window.isVisible && window.alphaValue == 1 && window.frame.height > savedSize.maxHeight }
        XCTAssertEqual(Set(textViews(in: root).map(\.string)), Set([system, omlx]))
        XCTAssertNil(firstScrollView(in: root))
        try clickComparison(trailingOffset: 73)
        try await waitForLayout { textViews(in: root).count == 1 && window.frame.height < savedSize.maxHeight }
        let collapsedHeight = window.frame.height
        XCTAssertEqual(textViews(in: root).map(\.string), [system])
        // The pinned panel adds a Close button. When expanded, Copy moves to each row.
        try clickComparison(trailingOffset: 96)
        try await waitForLayout {
            let visible = textViews(in: root)
            return visible.count == 2 && firstScrollView(in: root) == nil
                && visible.allSatisfy { root.bounds.contains($0.convert($0.bounds, to: root)) }
        }
        let texts = textViews(in: root)
        let scroll = firstScrollView(in: root)
        let rowFrames = texts.map { $0.convert($0.bounds, to: root) }
        let geometry = "collapsed=\(collapsedHeight), expanded=\(window.frame.height), viewport=\(String(describing: scroll?.documentVisibleRect)), document=\(String(describing: scroll?.documentView?.bounds)), rows=\(rowFrames)"
        let attachment = XCTAttachment(string: geometry)
        attachment.name = "Rendered comparison geometry"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertEqual(Set(texts.map(\.string)), Set([system, omlx]), geometry)
        XCTAssertGreaterThan(window.frame.height, collapsedHeight, geometry)
        XCTAssertNil(scroll, geometry)
        XCTAssertTrue(rowFrames.allSatisfy(root.bounds.contains), geometry)
        XCTAssertEqual(window.frame.width, savedSize.width, accuracy: 1)

        // New output from the other provider must still respect the space beside the source.
        content.serviceResults[0].state = .ready(String(repeating: omlx + "\n", count: 100))
        model.updateOverlay(state: .paragraphResult(content))
        let limit = ParagraphOverlayLayout(screenFrame: screen, anchor: .zero, sourceRect: source).maxPanelSize.height
        try await waitForLayout { abs(window.frame.height - limit) <= 1 && firstScrollView(in: root) != nil }
        let longGeometry = "visible=\(window.isVisible), frame=\(window.frame), limit=\(limit), renderedTextLengths=\(textViews(in: root).map { $0.string.count })"
        let scrolling = try XCTUnwrap(firstScrollView(in: root), longGeometry)
        XCTAssertGreaterThan(try XCTUnwrap(scrolling.documentView).bounds.height, scrolling.documentVisibleRect.height)
        XCTAssertEqual(window.frame.height, limit, accuracy: 1)
        XCTAssertFalse(window.frame.intersects(source))
        XCTAssertEqual(model.settings.sentencePopupSize, savedSize)

        try clickComparison(trailingOffset: 73)
        try await waitForLayout { abs(window.frame.height - collapsedHeight) <= 1 && textViews(in: root).count == 1 }
        XCTAssertEqual(window.frame.height, collapsedHeight, accuracy: 1)
        XCTAssertEqual(textViews(in: root).map(\.string), [system])
        XCTAssertNil(firstScrollView(in: root))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let storedSize = defaults.dictionary(forKey: AppSettingKey.sentencePopupSize) as? [String: Double]
        XCTAssertEqual(storedSize, ["width": savedSize.width, "maxHeight": savedSize.maxHeight])

        // A partial provider update in the same lookup must keep the user's choice.
        let updatedSystem = "利用元素弱点可以造成更高伤害。"
        content.translationState = .ready(updatedSystem)
        content.serviceResults[0].state = .ready(omlx)
        content.serviceResults[0].isComplete = false
        model.updateOverlay(state: .paragraphResult(content))
        try await waitForLayout { textViews(in: root).map(\.string) == [updatedSystem] }
        XCTAssertEqual(textViews(in: root).map(\.string), [updatedSystem])

        try clickComparison(trailingOffset: 96)
        try await waitForLayout { window.frame.height > savedSize.maxHeight && firstScrollView(in: root) == nil }
        XCTAssertEqual(Set(textViews(in: root).map(\.string)), Set([updatedSystem, omlx]))
        let expandedHeight = window.frame.height
        XCTAssertGreaterThan(expandedHeight, savedSize.maxHeight)
        func findGrip(in view: NSView) -> SentencePopupResizeHandle.Grip? {
            if let grip = view as? SentencePopupResizeHandle.Grip { return grip }
            return view.subviews.lazy.compactMap { findGrip(in: $0) }.first
        }
        let grip = try XCTUnwrap(findGrip(in: root))
        let onVerticalResize = try XCTUnwrap(grip.onVerticalResize)
        let pointer = window.convertPoint(toScreen: grip.convert(CGPoint(x: grip.bounds.midX, y: grip.bounds.midY), to: nil))
        let controller = model.overlayWindowController
        controller.beginPopupResize(at: pointer)
        controller.resizePopup(
            to: CGPoint(x: pointer.x, y: pointer.y + expandedHeight - savedSize.maxHeight),
            onVerticalResize: onVerticalResize
        )
        // Dragging back to the very same saved limit must still resize the live comparison.
        try await waitForLayout { abs(window.frame.height - savedSize.maxHeight) <= 1 && firstScrollView(in: root) != nil }
        XCTAssertEqual(window.frame.height, savedSize.maxHeight, accuracy: 1)
        XCTAssertNotNil(firstScrollView(in: root))
        controller.endPopupResize()
        try clickComparison(trailingOffset: 73)
        try await waitForLayout { abs(window.frame.height - collapsedHeight) <= 1 }
        try clickComparison(trailingOffset: 96)
        try await waitForLayout { abs(window.frame.height - expandedHeight) <= 1 && firstScrollView(in: root) == nil }
        XCTAssertEqual(window.frame.height, expandedHeight, accuracy: 1)
        XCTAssertNil(firstScrollView(in: root))

        try clickComparison(trailingOffset: 73)
        try await waitForLayout { textViews(in: root).map(\.string) == [updatedSystem] }
        let edited = "Use elemental weaknesses to deal more damage."
        model.updateParagraphOriginalText(edited)
        // Before resubmitting, only the editor should remain. Do not let the
        // previous sentence's translation or its copy action survive an edit.
        try await waitForLayout { textViews(in: root).map(\.string) == [edited] }
        XCTAssertEqual(textViews(in: root).map(\.string), [edited])
        XCTAssertNil(model.activeLookupID)
        XCTAssertFalse(model.settings.showsAllSentenceTranslations)

        // Retranslate the same text without contacting providers, then reopen the panel
        // after a single-source lookup. Only pressing the disclosure should change the preference.
        let configured = model.settings.sentenceTranslationSources
        content.originalText = edited
        content.isManualInputFallback = true
        content.serviceResults[0].isComplete = true
        for expanded in [false, true] {
            if expanded { try clickComparison(trailingOffset: 96) }
            try await waitForLayout { model.settings.showsAllSentenceTranslations == expanded }
            let previousLookup = model.activeLookupID
            model.settings.sentenceTranslationSources = []
            model.submitParagraphOriginalText()
            XCTAssertNotEqual(model.activeLookupID, previousLookup)
            model.settings.sentenceTranslationSources = configured
            let translated = expanded ? "展开时的新译文" : "收起时的新译文"
            content.translationState = .ready(translated)
            let primary = Set([edited, translated])
            let expected = expanded ? primary.union([omlx]) : primary
            model.updateOverlay(state: .paragraphResult(content))
            try await waitForLayout { Set(textViews(in: root).map(\.string)) == expected }
            XCTAssertEqual(Set(textViews(in: root).map(\.string)), expected)

            model.dismissOverlay()
            var single = content
            single.serviceResults = []
            model.updateOverlay(state: .paragraphResult(single), anchor: source.origin)
            try await waitForLayout { Set(textViews(in: root).map(\.string)) == primary }
            XCTAssertEqual(Set(textViews(in: root).map(\.string)), primary)
            model.dismissOverlay()
            model.updateOverlay(state: .paragraphResult(content), anchor: source.origin)
            model.handlePersistentSentenceOverlayRelease()
            try await waitForLayout { window.alphaValue == 1 && Set(textViews(in: root).map(\.string)) == expected }
            XCTAssertEqual(Set(textViews(in: root).map(\.string)), expected)
            let reloaded = SettingsStore(defaults: defaults, loginItemStatus: false)
            XCTAssertEqual(reloaded.showsAllSentenceTranslations, expanded)
        }
    }

    func testCompactNativeResultSizesForVisibleTextAndFont() throws {
        let model = try makeModel()
        model.settings.hideOriginalTextInSentenceOverlay = true
        var content = ParagraphOverlayContent(
            originalText: String(repeating: "A longer line of game dialogue. ", count: 5),
            translationState: .ready("继续")
        )
        func size() -> CGSize {
            model.overlayState = .paragraphResult(content)
            return NSHostingView(rootView: OverlayView(paragraphOverlayMaxSize: CGSize(width: 800, height: 600))
                .environmentObject(model)).fittingSize
        }
        let short = size()
        XCTAssertLessThan(short.width, 300)
        content.translationState = .ready("这是需要更宽的弹窗才能显示的游戏对话。")
        XCTAssertGreaterThan(size().width, short.width)
        model.settings.sentencePopupFontSize = 24
        let large = size()
        XCTAssertGreaterThan(large.height, short.height)
        model.settings.hideOriginalTextInSentenceOverlay = false
        XCTAssertGreaterThan(size().height, large.height)
    }

    func testNativeCardKeepsItsReadingWidthAsTranslationStreams() throws {
        let model = try makeModel()
        let source = "Together AI model catalog now includes embedding and rerank model types."
        let translation = "Together AI 的模型目录现已收录嵌入模型和重排序模型。"
        var content = ParagraphOverlayContent(
            originalText: source,
            translationState: .loading,
            showsNativeTranslation: false,
            serviceResults: [.init(sourceType: .omlx, modelName: "Hy-MT2-1.8B-Abliterated-8bit", state: .ready(translation), duration: 0.95, isComplete: true)],
            languageOptions: [.init(identifier: "en", displayName: "英语"), .init(identifier: "zh-Hans", displayName: "简体中文")],
            sourceLanguageIdentifier: "en",
            selectedTargetLanguageIdentifier: "zh-Hans",
        )
        func host(width: CGFloat, appearance: ColorScheme) -> NSHostingView<some View> {
            model.overlayState = .paragraphResult(content)
            return NSHostingView(rootView: OverlayView(paragraphOverlayMaxSize: CGSize(width: width, height: 500))
                .environmentObject(model)
                .environment(\.colorScheme, appearance))
        }

        let readingWidth = host(width: 800, appearance: .light).fittingSize.width
        for appearance in [ColorScheme.dark, .light] {
            let view = host(width: 800, appearance: appearance)
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.appearance = NSAppearance(named: appearance == .dark ? .darkAqua : .aqua)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.contentView = view
            let size = view.fittingSize
            XCTAssertEqual(size.width, readingWidth, accuracy: 1)
            XCTAssertGreaterThan(size.height, 40)
            panel.setContentSize(size)
            panel.layoutIfNeeded()
            view.layoutSubtreeIfNeeded()
            XCTAssertLessThan(size.height, 95)
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "Sentence reading card \(appearance == .dark ? "dark" : "light")"
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        content.serviceResults[0].state = .ready(String(repeating: translation, count: 20))
        content.serviceResults[0].isComplete = false
        XCTAssertEqual(host(width: 800, appearance: .dark).fittingSize.width, readingWidth, accuracy: 1)
        content.originalText = Array(repeating: source, count: 5).joined(separator: " ")
        XCTAssertEqual(host(width: 800, appearance: .dark).fittingSize.width, 500, accuracy: 1)
        XCTAssertEqual(host(width: 335, appearance: .dark).fittingSize.width, 335, accuracy: 1)
        content.originalText = "Go!"
        let compactWidth = host(width: 800, appearance: .dark).fittingSize.width
        XCTAssertLessThan(compactWidth, readingWidth)
        XCTAssertLessThan(compactWidth, 300)
        model.settings.sentencePopupSize = SentencePopupSize(width: 360, maxHeight: 120)
        let overridden = host(width: 800, appearance: .dark).fittingSize
        XCTAssertEqual(overridden.width, 360, accuracy: 1)
        XCTAssertEqual(overridden.height, 120, accuracy: 1)
        model.settings.sentencePopupSize = nil
        XCTAssertEqual(host(width: 800, appearance: .dark).fittingSize.width, compactWidth, accuracy: 1)
    }

    func testStreamingCardOnlyScrollsWhenItExceedsThePanelHeightLimit() throws {
        let model = try makeModel()
        let limit = CGSize(width: 800, height: 280)
        let view = NSHostingView(rootView: OverlayView(paragraphOverlayMaxSize: limit).environmentObject(model))
        let panel = NSPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
        panel.contentView = view
        var content = ParagraphOverlayContent(
            originalText: "A short source sentence.",
            translationState: .loading,
            showsNativeTranslation: false,
            serviceResults: [.init(sourceType: .omlx, modelName: nil, state: .loading)],
        )
        model.overlayState = .paragraphResult(content)

        func publish(_ text: String, isComplete: Bool = false) {
            content.serviceResults[0].state = .ready(text)
            content.serviceResults[0].isComplete = isComplete
            model.overlayState = .paragraphResult(content)
            view.layoutSubtreeIfNeeded()
        }
        func resizePanel() {
            panel.setContentSize(view.fittingSize)
            panel.layoutIfNeeded()
            view.layoutSubtreeIfNeeded()
        }
        resizePanel()

        let translation = String(repeating: "这是一段逐字显示的译文。", count: 7)
        var partial = ""
        var transientScrollerOffsets: [Int] = []
        var settledHeights: Set<CGFloat> = []
        for character in translation {
            partial.append(character)
            publish(partial)
            if firstScrollView(in: view) != nil {
                transientScrollerOffsets.append(partial.count)
            }
            resizePanel()
            settledHeights.insert(panel.frame.height)
        }
        XCTAssertGreaterThan(settledHeights.count, 1)
        XCTAssertLessThan(panel.frame.height, limit.height)
        XCTAssertEqual(transientScrollerOffsets, [])
        XCTAssertNil(firstScrollView(in: view))

        let longTranslation = String(repeating: translation, count: 8)
        publish(longTranslation)
        resizePanel()
        XCTAssertEqual(panel.frame.height, limit.height, accuracy: 1)
        let scrollView = try XCTUnwrap(firstScrollView(in: view))
        XCTAssertTrue(scrollView.hasVerticalScroller)
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: 36))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        publish(longTranslation + "完。", isComplete: true)
        resizePanel()
        XCTAssertTrue(firstScrollView(in: view) === scrollView)
        XCTAssertEqual(scrollView.documentVisibleRect.minY, 36, accuracy: 1)

        publish("下一句。", isComplete: true)
        resizePanel()
        XCTAssertNil(firstScrollView(in: view))
        XCTAssertEqual(panel.frame.height, try XCTUnwrap(settledHeights.min()), accuracy: 1)
    }

    private func firstScrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.firstScrollView(in: $0) }.first
    }
}

extension SentenceReadingCardTests {
    private func speechWord(_ line: String, clipped: Bool) throws -> OverlayContent {
        var word = OverlayContent(
            word: "speech", phonetic: nil, primaryTranslationState: .ready("语音", isFallback: false),
            usesCompactPrimaryTranslationStyle: true, sourceLanguageIdentifier: "en", targetLanguageIdentifier: "zh-Hans"
        )
        word.readingContext = try XCTUnwrap(WordReadingContext(
            word: word.word, line: line, token: (line as NSString).range(of: word.word),
            sourceRect: CGRect(x: 200, y: 350, width: 520, height: 18),
            wordRect: CGRect(x: 430, y: 350, width: 48, height: 18),
            leadingClipped: clipped, trailingClipped: clipped
        ))
        return word
    }

    private func waitForContextResult(in model: AppModel) async throws -> ParagraphOverlayContent {
        let deadline = ContinuousClock.now + .seconds(3)
        while case .paragraphResult(let current) = model.overlayState,
              current.serviceResults.first?.isComplete != true, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let result: ParagraphOverlayContent?
        if case .paragraphResult(let content) = model.overlayState {
            result = content
        } else {
            result = nil
        }
        let card = try XCTUnwrap(result, "The reading card closed during the request")
        XCTAssertEqual(card.serviceResults.first?.isComplete, true)
        return card
    }

    func testExpansionAutomaticallySendsOnlyTheFinalContextToOMLX() async throws {
        let model = try makeModel()
        LLMProviderCredentialStore.setTestAPIKeyOverride("", for: .omlx)
        defer {
            model.dismissOverlay()
            LLMProviderCredentialStore.clearTestAPIKeyOverrides()
            MockLLMURLProtocol.requestHandler = nil
        }
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "zh-Hans"
        model.settings.sentenceTranslationSources = [.init(id: UUID(), type: .omlx, isEnabled: true)]
        let fragment = "all machines: text, pictures and speech, with llama.cpp b11960 in the LU"
        let full = "• Liquid LFM3 for sm" + fragment + " Engine"
        let requestReceived = expectation(description: "One translation after expansion")
        requestReceived.assertForOverFulfill = true
        MockLLMURLProtocol.requestHandler = { request in
            let body = try request.jsonBody()
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            let prompt = try XCTUnwrap(messages.last?["content"])
            XCTAssertTrue(prompt.contains("\n\(full)\n"))
            XCTAssertEqual(body["stream"] as? Bool, true)
            requestReceived.fulfill()
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "text/event-stream"]
            ))
            let stream = """
            data: {"choices":[{"delta":{"content":"小型设备"}}]}

            data: {"choices":[{"delta":{"content":"上的语音。"}}]}

            data: [DONE]


            """
            return (response, Data(stream.utf8))
        }
        let word = try speechWord(fragment, clipped: true)
        let rect = CGRect(x: 60, y: 350, width: 752, height: 18)
        let expanded = try XCTUnwrap(WordReadingContext.reviewed(
            word: word.word, text: full, previous: word.readingContext, sourceRect: rect
        ))
        model.presentWordContext(word, text: fragment) { _ in expanded }
        guard case .paragraphResult(let loading) = model.overlayState else { return XCTFail("Missing progress") }
        XCTAssertTrue(loading.isExpandingContext)
        XCTAssertFalse(loading.canRequestComparison)
        XCTAssertTrue(loading.requestedResults.isEmpty)
        model.playOverlayPronunciation(kind: .sentence)
        model.submitParagraphOriginalText()
        XCTAssertEqual(model.overlayState, .paragraphResult(loading))
        XCTAssertNil(model.activePronunciationRequest)
        await fulfillment(of: [requestReceived], timeout: 3)
        let preview = try await waitForContextResult(in: model)
        XCTAssertFalse(preview.isExpandingContext)
        XCTAssertFalse(preview.isContextFragment)
        XCTAssertEqual(preview.requestedResults.map(\.sourceType), [.omlx])
        XCTAssertEqual(preview.primarySourceType, .omlx)
        XCTAssertEqual(preview.serviceResults.first?.readableText, "小型设备上的语音。")
        XCTAssertEqual(preview.originalText, full)
        XCTAssertEqual(preview.readingContext, expanded)
        XCTAssertEqual(model.activeParagraphRect, rect)
        model.returnToWord()
        guard case .result(let restored) = model.overlayState else { return XCTFail("Missing word card") }
        XCTAssertEqual(restored.readingContext, expanded)
        model.presentWordContext(restored, text: full) { _ in
            XCTFail("A verified excerpt should not be captured again")
            return nil
        }
        guard case .paragraphResult(let reopened) = model.overlayState else { return XCTFail("Missing text") }
        XCTAssertEqual(reopened.readingContext, expanded)
        XCTAssertFalse(reopened.isExpandingContext)
        XCTAssertEqual(reopened.serviceResults.first?.state, .loading)
    }

    func testPartialContextIsSentWithoutDisplayEllipsesAndCanRetryAfterFailure() async throws {
        let model = try makeModel()
        defer {
            model.dismissOverlay()
            MockLLMURLProtocol.requestHandler = nil
        }
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "zh-Hans"
        let source = SentenceTranslationSource(id: UUID(), type: .google, isEnabled: true)
        model.settings.sentenceTranslationSources = [source]
        let fragment = "pictures and speech, with"
        let word = try speechWord(fragment, clipped: true)
        let attempts = expectation(description: "Automatic request and one explicit retry")
        attempts.expectedFulfillmentCount = 2
        attempts.assertForOverFulfill = true
        MockLLMURLProtocol.requestHandler = { request in
            let url = try XCTUnwrap(request.url)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            XCTAssertEqual(query?.first(where: { $0.name == "q" })?.value, fragment)
            attempts.fulfill()
            throw URLError(.notConnectedToInternet)
        }
        model.presentWordContext(word, text: fragment) { _ in nil }
        let failed = try await waitForContextResult(in: model)
        XCTAssertTrue(failed.serviceResults.first?.hasFailed == true)
        XCTAssertTrue(failed.isContextFragment)
        XCTAssertEqual(failed.originalText, fragment)
        XCTAssertEqual(failed.readingContext, word.readingContext)
        MockLLMURLProtocol.requestHandler = { request in
            attempts.fulfill()
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
            ))
            return (response, Data(#"{"sentences":[{"trans":"图片和语音，配有"}]}"#.utf8))
        }
        let lookupID = try XCTUnwrap(model.activeLookupID)
        XCTAssertTrue(model.requestSentenceComparison(
            source, destination: model.settings.sentenceDestination(.google), lookupID: lookupID
        ))
        let retried = try await waitForContextResult(in: model)
        await fulfillment(of: [attempts], timeout: 2)
        XCTAssertEqual(retried.originalText, fragment)
        XCTAssertTrue(retried.isContextFragment)
        XCTAssertEqual(retried.serviceResults.first?.readableText, "图片和语音，配有")
    }

    func testContextRespectsLocalOnlyModeEvenWithParallelRequestsAndImageTranslation() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .omlx, isEnabled: true),
            .init(id: UUID(), type: .google, isEnabled: true),
        ]
        model.settings.requestsSentenceTranslationsInParallel = true
        model.settings.sentenceTranslationPresentationMode = .imageTranslation
        model.settings.localQueriesOnly = true
        let text = "Listen to the speech."
        let word = try speechWord(text, clipped: false)
        model.presentWordContext(word, text: text)
        guard case .paragraphResult(let blocked) = model.overlayState, case .failed = blocked.translationState else {
            return XCTFail("Show a settings hint when no local service is available")
        }
        XCTAssertEqual(blocked.originalText, text)
        XCTAssertTrue(blocked.requestedResults.isEmpty)
        XCTAssertTrue(blocked.unrequestedSources(in: model.settings.availableSentenceSources).isEmpty)
        XCTAssertNil(blocked.pendingImage)
        model.settings.sentenceTranslationSources.append(.init(id: UUID(), type: .native, isEnabled: true))
        model.presentWordContext(word, text: text)
        guard case .paragraphResult(let local) = model.overlayState else { return XCTFail("Missing context") }
        XCTAssertEqual(local.requestedResults.map(\.sourceType), [.native])
        XCTAssertNil(local.pendingImage)
    }

    func testFailedExpansionAutomaticallyTranslatesTheOriginalFragmentOnDevice() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.sentenceTranslationSources = [.init(id: UUID(), type: .native, isEnabled: true)]
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "en"
        let fragment = "pictures and speech, with"
        let word = try speechWord(fragment, clipped: true)
        model.presentWordContext(word, text: fragment) { _ in nil }
        let deadline = ContinuousClock.now + .seconds(2)
        while case .paragraphResult(let current) = model.overlayState, current.isExpandingContext,
              ContinuousClock.now < deadline { await Task.yield() }
        guard case .paragraphResult(let preview) = model.overlayState else { return XCTFail("Missing fragment") }
        XCTAssertTrue(preview.isContextFragment)
        XCTAssertFalse(preview.isExpandingContext)
        XCTAssertTrue(preview.showsNativeTranslation)
        XCTAssertTrue(preview.canRequestComparison)
        XCTAssertEqual(preview.requestedResults.map(\.sourceType), [.native])
        XCTAssertEqual(preview.originalText, fragment)
    }

    func testCompleteContextUsesSystemTranslationWithoutRecapturingOrPrompting() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.sentenceTranslationSources = [.init(id: UUID(), type: .native, isEnabled: true)]
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "en"
        let text = "Listen to the speech."
        let word = try speechWord(text, clipped: false)
        model.presentWordContext(word, text: text) { _ in
            XCTFail("The original sentence is complete")
            return nil
        }
        guard case .paragraphResult(let ready) = model.overlayState else { return XCTFail("Missing sentence") }
        XCTAssertTrue(ready.showsNativeTranslation)
        XCTAssertFalse(ready.isExpandingContext)
        model.editReviewedOriginal()
        guard case .paragraphResult(let editing) = model.overlayState else { return XCTFail("Missing editor") }
        XCTAssertFalse(editing.canRequestComparison)
        model.translateParagraphOriginal(to: "de")
        XCTAssertEqual(model.overlayState, .paragraphResult(editing))
    }

    func testReturningDuringExpansionDiscardsLateResult() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        let fragment = "pictures and speech, with"
        let word = try speechWord(fragment, clipped: true)
        let late = try speechWord("Listen to the speech.", clipped: false)
        let finished = expectation(description: "Expanded text returned after leaving the card")
        model.presentWordContext(word, text: fragment) { _ in
            model.returnToWord()
            finished.fulfill()
            return late.readingContext
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(model.overlayState, .result(word))
        XCTAssertNil(model.activeParagraphRect)
    }

    func testReselectedContextRendersTheNewHitAndKeepsEllipsesOutOfSelections() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "zh-Hans"
        model.settings.sentenceTranslationSources = [.init(id: UUID(), type: .omlx, isEnabled: true)]
        let fragment = "all machines: text, pictures and speech, with llama.cpp b11960 in the LU"
        let full = "• Liquid LFM3 for sm" + fragment + " Engine"
        let word = try speechWord(fragment, clipped: true)
        let rect = CGRect(x: 60, y: 350, width: 752, height: 18)
        func findText(_ text: String, in view: NSView) -> WordLookupTextView? {
            if let original = view as? WordLookupTextView, original.string == text { return original }
            return view.subviews.lazy.compactMap { findText(text, in: $0) }.first
        }

        for (text, width, translation) in [
            (fragment, 340.0, "……机器上的文本、图片和语音，在 LU 中使用 llama.cpp b11960……"),
            (full, 500.0, "• 面向小型设备的 Liquid LFM3 支持文本、图片和语音，在 LU 引擎中使用 llama.cpp b11960。"),
        ] {
            model.setParagraphSourceRegion(rect, selectionMode: .manualRegion)
            model.presentWordContext(word, text: text)
            guard case .paragraphResult(var preview) = model.overlayState else { return XCTFail("Missing excerpt") }
            XCTAssertEqual(preview.readingContext?.text, text)
            XCTAssertEqual(preview.isContextFragment, text == fragment)
            XCTAssertEqual(preview.serviceResults.first?.state, .loading)
            preview.applyTranslationResult(.ready(translation), from: .omlx, isComplete: true)
            model.overlayState = .paragraphResult(preview)
            let host = NSHostingView(rootView: OverlayView(paragraphOverlayMaxSize: CGSize(width: width, height: 440))
                .environmentObject(model).environment(\.colorScheme, .dark))
            let panel = NSPanel(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
            panel.appearance = NSAppearance(named: .darkAqua)
            panel.contentView = host
            panel.setContentSize(host.fittingSize)
            panel.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(host.bounds.width, width)
            let view = try XCTUnwrap(findText(text == fragment ? "…" + text + "…" : text, in: host))
            XCTAssertNotNil(findText(translation, in: host))
            let hit = (view.string as NSString).range(of: word.word)
            var highlighted = NSRange()
            XCTAssertNotNil(view.textStorage?.attribute(.backgroundColor, at: hit.location, effectiveRange: &highlighted))
            XCTAssertEqual(highlighted, hit)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let image = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let attachment = XCTAttachment(data: image, uniformTypeIdentifier: "public.png")
            attachment.name = text == fragment ? "Partial context" : "Complete context"
            attachment.lifetime = .keepAlways
            add(attachment)
            view.selectAll(nil)
            XCTAssertEqual((view.string as NSString).substring(with: view.selectedRange()), text)
        }
        model.returnToWord()
        guard case .result(let restored) = model.overlayState else { return XCTFail("Missing word card") }
        XCTAssertEqual(restored.readingContext?.text, full)
        XCTAssertEqual(restored.readingContext?.sourceRect, rect)
    }

    func testParagraphWordPanelFitsShortTextAndScrollsLongTextToTheEnd() async throws {
        guard #available(macOS 15.0, *) else { throw XCTSkip("Word translation requires macOS 15") }
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.dictionarySources = []
        model.settings.playWordPronunciation = false
        model.settings.copyWord = false
        let screen = try XCTUnwrap(NSScreen.main?.visibleFrame)
        model.overlayState = .paragraphResult(ParagraphOverlayContent(
            originalText: "Read a word here.", translationState: .ready("Read a word here."),
            sourceLanguageIdentifier: "en", selectedTargetLanguageIdentifier: "en"
        ))
        let parent = model.overlayWindowController
        parent.show(at: CGPoint(x: screen.midX, y: screen.midY))
        let paragraph = try XCTUnwrap(parent.visibleFrame)
        let anchor = CGPoint(x: paragraph.midX, y: paragraph.midY)
        let limit = ParagraphWordPanelLayout(screenFrame: screen, paragraphFrame: paragraph, anchor: anchor).maxPanelSize

        // The same-language result displays the supplied text without contacting a service.
        let longText = Array(repeating: "A long definition with an example.", count: 180).joined(separator: "\n")
        for text in ["word", longText] {
            model.lookupParagraphWord(text, from: .original, at: anchor)
            let deadline = ContinuousClock.now + .seconds(2)
            while model.paragraphWordContent?.word != text, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(model.paragraphWordContent?.word, text)
            let controller = model.paragraphWordWindowController
            controller.refreshLayoutIfNeeded()
            let window = try XCTUnwrap(controller.window)
            let view = try XCTUnwrap(window.contentView)
            window.layoutIfNeeded()
            view.layoutSubtreeIfNeeded()
            XCTAssertTrue(window.parent === parent.window)
            XCTAssertTrue(screen.insetBy(dx: 7, dy: 7).contains(window.frame))
            XCTAssertEqual(window.frame.width, limit.width, accuracy: 1)

            if text == "word" {
                XCTAssertLessThan(window.frame.height, limit.height)
                XCTAssertNil(firstScrollView(in: view))
            } else {
                XCTAssertEqual(window.frame.height, limit.height, accuracy: 1)
                let scroll = try XCTUnwrap(firstScrollView(in: view))
                let document = try XCTUnwrap(scroll.documentView)
                XCTAssertGreaterThan(document.bounds.height, scroll.documentVisibleRect.height)
                let bottom = document.bounds.maxY - scroll.documentVisibleRect.height
                scroll.contentView.scroll(to: CGPoint(x: 0, y: document.isFlipped ? bottom : 0))
                scroll.reflectScrolledClipView(scroll.contentView)
                let visibleEnd = document.isFlipped ? scroll.documentVisibleRect.maxY : scroll.documentVisibleRect.minY
                XCTAssertEqual(visibleEnd, document.isFlipped ? document.bounds.maxY : document.bounds.minY, accuracy: 1)
            }
        }
    }
}

@MainActor
final class WordLookupTextViewTests: XCTestCase {
    func testDigitInsideAWordUsesTheWholeWord() throws {
        let view = makeTextView("H2O 123")
        XCTAssertEqual(view.wordRange(at: try point(over: "2", in: view)), (view.string as NSString).range(of: "H2O"))
        XCTAssertNil(view.wordRange(at: try point(over: "3", in: view)))
    }

    func testWrappedTextUsesTheClickedGlyphAndNativeWordBoundaries() throws {
        let view = makeTextView("✈️ first word e\u{301}cole, 北京欢迎你")
        let first = try point(over: "f", in: view)
        let accentedLetter = try point(over: "e\u{301}", in: view)
        XCTAssertGreaterThan(accentedLetter.y, first.y)

        let text = view.string as NSString
        XCTAssertEqual(view.wordRange(at: accentedLetter), text.range(of: "e\u{301}cole"))
        XCTAssertEqual(view.wordRange(at: try point(over: "京", in: view)), text.range(of: "北京"))
        XCTAssertNil(view.wordRange(at: try point(over: " ", in: view)))
        XCTAssertNil(view.wordRange(at: try point(over: ",", in: view)))
        XCTAssertNil(view.wordRange(at: try point(over: "✈️", in: view)))
        let lastGlyph = try point(over: "你", in: view)
        XCTAssertNil(view.wordRange(at: NSPoint(x: view.bounds.maxX - 1, y: lastGlyph.y)))
        XCTAssertNil(view.wordRange(at: NSPoint(x: lastGlyph.x, y: view.bounds.maxY - 1)))
    }

    func testNativeDoubleClickReportsTheSelectedWordAndScreenPoint() throws {
        let view = makeTextView("one two")
        let panel = NSPanel(
            contentRect: view.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.contentView = view
        let pointInWindow = view.convert(try point(over: "w", in: view), to: nil)
        var lookedUpWords: [String] = []
        view.onWordDoubleClick = { word, screenPoint in
            lookedUpWords.append(word)
            XCTAssertEqual(screenPoint, panel.convertPoint(toScreen: pointInWindow))
        }
        defer { view.onWordDoubleClick = nil }

        for count in 1...2 {
            func event(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: pointInWindow, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: count, clickCount: count, pressure: 1
                ))
            }
            // NSTextView tracks mouse-up synchronously inside mouseDown.
            NSApp.postEvent(try event(.leftMouseUp), atStart: true)
            view.mouseDown(with: try event(.leftMouseDown))
            XCTAssertEqual(lookedUpWords, count == 1 ? [] : ["two"])
        }
        XCTAssertEqual(view.selectedRange(), (view.string as NSString).range(of: "two"))
    }

    private func makeTextView(_ text: String) -> WordLookupTextView {
        let view = WordLookupTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 260))
        view.isEditable = false
        view.isSelectable = true
        view.font = .systemFont(ofSize: 16)
        view.textContainerInset = NSSize(width: 8, height: 5)
        view.string = text
        return view
    }

    private func point(over character: String, in view: NSTextView) throws -> NSPoint {
        let container = try XCTUnwrap(view.textContainer)
        let layout = try XCTUnwrap(view.layoutManager)
        layout.ensureLayout(for: container)
        let range = (view.string as NSString).range(of: character)
        let glyphRange = layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let rect = layout.boundingRect(forGlyphRange: glyphRange, in: container)
        return NSPoint(x: rect.midX + view.textContainerOrigin.x, y: rect.midY + view.textContainerOrigin.y)
    }
}

extension SentenceReadingCardTests {
    func testContextUsesExactOccurrenceAndExcludesNeighboringSentences() throws {
        let line = "The charge is $10. Please charge the battery. Wait here."
        let hit = (line as NSString).range(of: "charge", options: .backwards)
        let context = try XCTUnwrap(WordReadingContext(word: "charge", line: line, token: hit))
        XCTAssertEqual(context.text, "Please charge the battery.")
        XCTAssertFalse(context.isFragment)
        XCTAssertEqual((context.text as NSString).substring(with: context.hit), "charge")
        let fragment = "🔋 please charge the"
        let excerpt = try XCTUnwrap(WordReadingContext(
            word: "charge", line: fragment, token: (fragment as NSString).range(of: "charge")
        ))
        XCTAssertTrue(excerpt.isFragment)
        XCTAssertEqual((excerpt.text as NSString).substring(with: excerpt.hit), "charge")
        XCTAssertNil(WordReadingContext(word: "charge", line: "charge", token: NSRange(location: 0, length: 6)))
        XCTAssertNil(WordReadingContext(word: "charge", line: line, token: NSRange(location: 0, length: 6)))
        XCTAssertNil(WordReadingContext(word: "charge", line: line, token: nil))
    }

    func testWordContextStartsFirstServiceAndEditedTextUsesCurrentParallelSettings() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = false
        model.settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .youdao, isEnabled: true),
            .init(id: UUID(), type: .google, isEnabled: true),
        ]
        model.settings.requestsSentenceTranslationsInParallel = false
        let line = "The hotel will not charge you."
        let anchor = CGPoint(x: 380, y: 360)
        var word = OverlayContent(word: "charge", phonetic: nil, primaryTranslationState: .ready("收费", isFallback: false),
                                  usesCompactPrimaryTranslationStyle: true)
        word.readingContext = try XCTUnwrap(WordReadingContext(
            word: word.word, line: line, token: (line as NSString).range(of: word.word),
            sourceRect: CGRect(x: 200, y: 350, width: 300, height: 24)
        ))
        model.updateOverlay(state: .result(word), anchor: anchor)
        model.showWordContext()
        guard case .paragraphResult(let preview) = model.overlayState else { return XCTFail("Missing preview") }
        XCTAssertEqual(preview.requestedResults.map(\.sourceType), [.youdao])
        XCTAssertEqual(preview.originalText, line)
        XCTAssertTrue(preview.canRequestComparison)
        XCTAssertEqual(preview.unrequestedSources(in: model.settings.availableSentenceSources).map(\.type), [.google])
        XCTAssertTrue(preview.showsOriginalForReview)
        XCTAssertEqual(model.overlayAnchor, anchor)
        XCTAssertEqual(model.activeParagraphRect, word.readingContext?.sourceRect)
        XCTAssertNil(model.visibleSourceHighlightFrame)
        XCTAssertNil(model.activePronunciationRequest)
        model.settings.requestsSentenceTranslationsInParallel = true
        model.editReviewedOriginal()
        model.updateParagraphOriginalText("The hotel will charge you.")
        guard case .paragraphResult(let editing) = model.overlayState else { return XCTFail("Missing input") }
        XCTAssertTrue(editing.requestedResults.isEmpty)
        XCTAssertFalse(editing.canRequestComparison)
        model.submitParagraphOriginalText()
        guard case .paragraphResult(let edited) = model.overlayState else { return XCTFail("Missing edited preview") }
        XCTAssertEqual(edited.originalText, "The hotel will charge you.")
        XCTAssertEqual(edited.readingContext?.text, edited.originalText)
        XCTAssertEqual(edited.readingContext?.hit, NSRange(location: 15, length: 6))
        XCTAssertEqual(edited.requestedResults.map(\.sourceType), [.youdao, .google])
        XCTAssertFalse(edited.isManualInputFallback)
        model.returnToWord()
        XCTAssertEqual(model.overlayState, .result(word))
        XCTAssertNil(model.activeParagraphRect)
        XCTAssertTrue(model.isTapKeptOverlayPresented)
        model.handleTapKeptOverlayMouseMoved(to: try XCTUnwrap(model.overlayWindowController.visibleFrame).origin)
        XCTAssertEqual(model.overlayState, .result(word))
    }

    func testReselectingWordContextRestartsTranslationWithoutAutomaticSpeech() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.playSentencePronunciation = true
        model.settings.sentenceTTSProvider = .google
        model.settings.sentenceTranslationSources = [.init(id: UUID(), type: .youdao, isEnabled: true)]
        let word = OverlayContent(
            word: "charge", phonetic: nil, primaryTranslationState: .ready("收费", isFallback: false),
            usesCompactPrimaryTranslationStyle: true
        )
        let first = try XCTUnwrap(OverlayState.result(word).wordForRegionReselection)
        model.presentWordContext(first, text: "The hotel will charge")
        guard case .paragraphResult(let old) = model.overlayState else { return XCTFail("Missing preview") }
        XCTAssertEqual(old.requestedResults.map(\.sourceType), [.youdao])
        let oldID = try XCTUnwrap(model.activeLookupID)
        let snapshot = try XCTUnwrap(model.overlayState.wordForRegionReselection)
        model.presentWordContext(snapshot, text: "The hotel will not charge you.")
        guard case .paragraphResult(let new) = model.overlayState else { return XCTFail("Missing selection") }
        XCTAssertNotEqual(model.activeLookupID, oldID)
        XCTAssertEqual(new.originalText, "The hotel will not charge you.")
        XCTAssertEqual(new.readingContext?.text, new.originalText)
        XCTAssertEqual(new.readingContext?.hit, NSRange(location: 19, length: 6))
        XCTAssertFalse(new.isContextFragment)
        XCTAssertEqual(new.requestedResults.map(\.sourceType), [.youdao])
        XCTAssertEqual(new.serviceResults.first?.state, .loading)
        XCTAssertNil(model.activePronunciationRequest)
        model.returnToWord()
        XCTAssertEqual(model.overlayState, .result(word))
        XCTAssertNil(OverlayState.paragraphLoading.wordForRegionReselection)
    }

    private func imageFixture() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 400, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 100))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 100, width: 400, height: 100))
        return try XCTUnwrap(context.makeImage())
    }

    func testImageCropUsesTheSamePixelsAsTheRetinaScreenSelection() throws {
        let image = try imageFixture()
        let capture = CGRect(x: -200, y: 20, width: 200, height: 100)
        let top = CGRect(x: 0.25, y: 0.75, width: 0.5, height: 0.25)
        let region = try XCTUnwrap(ImageTranslationRegion(image: image, captureRect: capture, selection: top))
        XCTAssertEqual(region.screenRect, CGRect(x: -150, y: 95, width: 100, height: 25))
        XCTAssertEqual(region.image.width, 200)
        XCTAssertEqual(region.image.height, 50)
        let pixel = try XCTUnwrap(NSBitmapImageRep(cgImage: region.image).colorAt(x: 2, y: 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(pixel.redComponent, 0.9)
        XCTAssertLessThan(pixel.blueComponent, 0.1)
        let padded = try XCTUnwrap(ImageTranslationRegion(
            image: image, captureRect: capture, selection: top, padding: 4
        ))
        XCTAssertEqual(padded.screenRect, CGRect(x: -152, y: 93, width: 104, height: 27))
        XCTAssertEqual(padded.relativeBox(top).maxY, 1, accuracy: 0.0001)
        XCTAssertEqual(padded.relativeBox(top).minX, 4.0 / 208, accuracy: 0.0001)
        let manual = try XCTUnwrap(ImageTranslationRegion(image: image, captureRect: capture))
        XCTAssertTrue(manual.image === image)
        XCTAssertEqual(manual.relativeBox(top), top)
    }

    func testLocalImageBlocksPreserveReadingOrderListMarkersAndWrappedSentences() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        func line(_ text: String, _ y: CGFloat, x: CGFloat = 0.1) -> RecognizedTextLine {
            .init(text: text, boundingBox: CGRect(x: x, y: y, width: 0.35, height: 0.06))
        }
        let plan = LocalImageTranslation(region: region, lines: [
            line("Close", 0.9, x: 0.5), line("Open", 0.9), line("Settings", 0.82),
            line("Download language packs for", 0.74), line("offline use.", 0.66),
            line("• Check for updates", 0.58), line("86 GB", 0.5), line("⌘K", 0.4),
            line("https://example.com", 0.3), line(" ", 0.2), line("a@example.com", 0.1),
        ])
        XCTAssertEqual(plan.texts, [
            "Open", "Close", "Settings", "Download language packs for offline use.", "Check for updates",
        ])
        let result = try await plan.applying(["打开", "关闭", "设置", "下载一个离线语言包。", "检查更新"])
        guard case .text(let text) = result else { return XCTFail("Cannot safely repaint blank backgrounds") }
        XCTAssertEqual(text, "打开\n关闭\n设置\n下载一个离线语言包。\n• 检查更新")
    }

    func testImageParagraphIgnoresAdjacentTableAndChecksNumbersAcrossWraps() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        let body = [
            "Based on Qwen 3.8 27B, Loyal 6GB is ~9x smaller than",
            "full-precision Qwen while improving its performance on",
            "personal assistant tasks...",
        ]
        // Vision gave the first two aligned lines a height ratio of 1.42 on the Loyal screenshot.
        let plan = LocalImageTranslation(region: region, lines: [
            .init(text: body[0], boundingBox: CGRect(x: 0.28, y: 0.73, width: 0.68, height: 0.1065)),
            .init(text: "Score", boundingBox: CGRect(x: 0.06, y: 0.70, width: 0.13, height: 0.06)),
            .init(text: body[1], boundingBox: CGRect(x: 0.28, y: 0.647, width: 0.69, height: 0.075)),
            .init(text: "75.9", boundingBox: CGRect(x: 0.06, y: 0.61, width: 0.10, height: 0.05)),
            .init(text: body[2], boundingBox: CGRect(x: 0.28, y: 0.55, width: 0.33, height: 0.078)),
        ])
        let paragraph = body.joined(separator: " ")
        XCTAssertEqual(plan.texts, [paragraph, "Score"])
        let translated = "Loyal 6 GB 基于 Qwen 3.8 27B，比全精度版本\n小约 9 倍，并提升了个人助手任务的表现。"
        func apply(_ text: String) async throws -> LocalImageTranslation.Result {
            try await plan.applying(plan.texts.map { $0 == paragraph ? text : $0 })
        }
        // The solid fixture has no glyphs to erase, so inspect the validated text.
        guard case .text(let result) = try await apply(translated) else {
            return XCTFail("A number may move within its paragraph")
        }
        XCTAssertTrue(result.contains(translated))
        for invalid in ["", "8 GB", "6 MB", "6 GB 6 GB"] {
            guard case .changedValue = try await apply(translated.replacingOccurrences(of: "6 GB", with: invalid)) else {
                return XCTFail("Accepted an altered or duplicated measurement: \(invalid)")
            }
        }
    }

    func testChineseLineSplitAtACommaReflowsWithTheRestOfItsParagraph() throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        let left = RecognizedTextLine(text: "刚进入职场就使用 AI 写代码，",
                                      boundingBox: CGRect(x: 0.05, y: 0.7, width: 0.46, height: 0.1))
        let right = RecognizedTextLine(text: "想了解以前大家是如何",
                                       boundingBox: CGRect(x: 0.5, y: 0.72, width: 0.43, height: 0.09))
        let end = RecognizedTextLine(text: "手写代码的。",
                                     boundingBox: CGRect(x: 0.05, y: 0.57, width: 0.24, height: 0.1))
        let plan = LocalImageTranslation(region: region, lines: [right, end, left])
        XCTAssertEqual(plan.texts, [left.text + right.text + end.text])

        var adjacent = right
        adjacent.boundingBox.origin.x = 0.56
        let columns = LocalImageTranslation(region: region, lines: [left, adjacent])
        XCTAssertEqual(columns.texts.count, 2)
    }

    func testImageColumnsWrapSeparatelyAndCannotExchangeNumbers() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        func line(_ text: String, _ x: CGFloat, _ y: CGFloat) -> RecognizedTextLine {
            .init(text: text, boundingBox: CGRect(x: x, y: y, width: 0.38, height: 0.08))
        }
        let plan = LocalImageTranslation(region: region, lines: [
            line("The first model needs", 0.03, 0.8), line("The second model needs", 0.58, 0.79),
            line("6 GB of memory.", 0.03, 0.7), line("8 GB of memory.", 0.58, 0.69),
        ])
        XCTAssertEqual(plan.texts, [
            "The first model needs 6 GB of memory.", "The second model needs 8 GB of memory.",
        ])
        let swapped = plan.texts.map { $0.contains("6 GB") ? "第一个模型需要 8 GB。" : "第二个模型需要 6 GB。" }
        guard case .changedValue = try await plan.applying(swapped) else {
            return XCTFail("Numbers must stay in their own paragraph")
        }
    }

    func testNarrowGutterAndDatedBylineDoNotJoinOrHideNeighboringColumn() throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        func line(_ text: String, _ x: CGFloat, _ y: CGFloat) -> RecognizedTextLine {
            .init(text: text, boundingBox: CGRect(x: x, y: y, width: 0.44, height: 0.08))
        }
        for (byline, heading): (CGFloat, CGFloat) in [(0.03, 0.52), (0.52, 0.03)] {
            let plan = LocalImageTranslation(region: region, lines: [
                line("Someone reposted", byline, 0.91),
                .init(text: "•••", boundingBox: CGRect(x: 0.9, y: 0.83, width: 0.05, height: 0.05)),
                line("@example • Dec 16", byline, 0.81), line("Overview", heading, 0.81),
                line("Read the instructions", 0.03, 0.69), line("compare the results", 0.52, 0.69),
                line("before starting.", 0.03, 0.59), line("after calibration.", 0.52, 0.59),
            ])
            XCTAssertEqual(plan.texts, [
                "Overview", "Read the instructions before starting.", "compare the results after calibration.",
            ])
        }
    }

    func testImageNumberFormattingPreservesSignAndPercent() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        let plan = LocalImageTranslation(region: region, lines: [
            .init(text: "The change was -3.8% after 2 weeks.", boundingBox: .zero),
        ])
        guard case .text = try await plan.applying(["２ 周后变化为 −３．８％。"]) else {
            return XCTFail("Full-width digits and a typographic minus preserve the same measurement")
        }
        for invalid in ["３．８％", "−３．８", "＋３．８％", "−３８％"] {
            guard case .changedValue = try await plan.applying(["２ 周后变化为 \(invalid)。"]) else {
                return XCTFail("Accepted an altered percentage: \(invalid)")
            }
        }
    }

    func testImageTranslationAcceptsLocalizedDatesInQuotedPost() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        let sentence = "On January 1, Elon Musk said, “2026 will be a banger”"
        let plan = LocalImageTranslation(region: region, lines: [
            .init(text: "X Freeze", boundingBox: CGRect(x: 0.06, y: 0.78, width: 0.19, height: 0.12)),
            .init(text: "@XFreeze • 15h", boundingBox: CGRect(x: 0.3, y: 0.78, width: 0.3, height: 0.12)),
            .init(text: sentence, boundingBox: CGRect(x: 0.01, y: 0.48, width: 0.92, height: 0.18)),
        ])
        XCTAssertEqual(plan.texts, [sentence])
        for translation in [
            "1月1日，埃隆·马斯克说：“2026年将是精彩绝伦的一年。”",
            "1 月 1 日，埃隆·马斯克说：“2026 年将是精彩绝伦的一年。”",
            "一月一日，埃隆·马斯克说：“2026年将是精彩绝伦的一年。”",
        ] {
            guard case .text(let text) = try await plan.applying([translation]) else {
                return XCTFail("Rejected a localized date: \(translation)")
            }
            XCTAssertEqual(text, translation)
        }
        for translation in [
            "1月2日，埃隆·马斯克说：“2026年将是精彩绝伦的一年。”",
            "2月1日，埃隆·马斯克说：“2026年将是精彩绝伦的一年。”",
            "1月1日，埃隆·马斯克说：“2027年将是精彩绝伦的一年。”",
            "一月二日，埃隆·马斯克说：“2026年将是精彩绝伦的一年。”",
            "1月1日，埃隆·马斯克说：“2026年将是精彩绝伦的一年，2026年。”",
        ] {
            guard case .changedValue = try await plan.applying([translation]) else {
                return XCTFail("Accepted a changed or duplicated date value: \(translation)")
            }
        }
    }

    func testImageTranslationNormalizesMonthYearAndOtherDateForms() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        func verify(
            original: String,
            accepted: [String],
            rejected: [String]
        ) async throws {
            let plan = LocalImageTranslation(region: region, lines: [
                .init(text: original, boundingBox: CGRect(x: 0.05, y: 0.5, width: 0.9, height: 0.15)),
            ])
            XCTAssertEqual(plan.texts, [original])
            for translation in accepted {
                guard case .text = try await plan.applying([translation]) else {
                    return XCTFail("Rejected date translation '\(translation)' for '\(original)'")
                }
            }
            for translation in rejected {
                guard case .changedValue = try await plan.applying([translation]) else {
                    return XCTFail("Accepted changed date '\(translation)' for '\(original)'")
                }
            }
        }

        try await verify(
            original: "On December 31st, 2026, the deadline is 18:00.",
            accepted: [
                "截止时间是 18:00，日期为 2026年12月31日。",
                "截止时间是 18:00，日期为 2026年十二月三十一日。",
            ],
            rejected: [
                "截止时间是 18:00，日期为 2026年12月30日。",
                "截止时间是 18:00，日期为 2027年12月31日。",
            ]
        )
        try await verify(
            original: "The deadline is 31 December 2026.",
            accepted: ["截止日期是 2026年12月31日。"],
            rejected: ["截止日期是 2026年12月30日。"]
        )
        try await verify(
            original: "The report for Jan. 2026 is ready.",
            accepted: [
                "2026年1月的报告已准备好。",
                "2026年一月的报告已准备好。",
            ],
            rejected: [
                "2026年2月的报告已准备好。",
                "2027年1月的报告已准备好。",
            ]
        )
        try await verify(
            original: "On January 1,2026, the report is ready.",
            accepted: ["2026年1月1日，报告已准备好。"],
            rejected: ["2027年1月1日，报告已准备好。"]
        )
    }

    func testImageNumberInSameColumnStillSeparatesParagraphs() throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        let plan = LocalImageTranslation(region: region, lines: [
            .init(text: "The total score is", boundingBox: CGRect(x: 0.1, y: 0.75, width: 0.5, height: 0.1)),
            .init(text: "42", boundingBox: CGRect(x: 0.1, y: 0.69, width: 0.1, height: 0.05)),
            .init(text: "compare results", boundingBox: CGRect(x: 0.1, y: 0.58, width: 0.5, height: 0.1)),
        ])
        XCTAssertEqual(plan.texts, ["The total score is", "compare results"])
    }

    func testImageTranslationMatchesMentionsNextToChineseAndPreservesPostMetadata() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        func line(_ text: String, _ y: CGFloat, x: CGFloat = 0.1) -> RecognizedTextLine {
            .init(text: text, boundingBox: CGRect(x: x, y: y, width: 0.3, height: 0.06))
        }
        let sentence = "I can easily say @t3dotcodes is much better than both."
        let plan = LocalImageTranslation(region: region, lines: [
            line("Someone reposted", 0.9), line("Example", 0.82), line("@example • 3h", 0.82, x: 0.5),
            line(sentence, 0.74), line("ti", 0.2), line("Q17", 0.2, x: 0.6),
        ])
        XCTAssertEqual(plan.texts, [sentence])
        let translated = "我很容易地说@t3dotcodes比两者好得多。"
        guard case .text(let text) = try await plan.applying([translated]) else {
            return XCTFail("A mention adjacent to Chinese is not an email")
        }
        XCTAssertEqual(text, translated)
        for invalid in ["我认为@t3other更好。", "我认为3更好。", "@t3dotcodes和@t3dotcodes"] {
            guard case .changedValue = try await plan.applying([invalid]) else {
                return XCTFail("Accepted a changed or duplicated username")
            }
        }
    }

    func testImageTranslationPreservesBylinesOfBothOuterAndQuotedPosts() throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        func line(_ text: String, _ y: CGFloat, x: CGFloat = 0.1) -> RecognizedTextLine {
            .init(text: text, boundingBox: CGRect(x: x, y: y, width: 0.22, height: 0.05))
        }
        let plan = LocalImageTranslation(region: region, lines: [
            line("Someone reposted", 0.93),
            line("IntelliJ IDEA, a JetBrains IDE @intellijidea · 2h", 0.85),
            line("Read the update from @jetbrains.", 0.77),
            line("JetBrains", 0.57), line("D", 0.58, x: 0.36), line("@jetbrains • 17h", 0.565, x: 0.63),
            line("After 26 years of building IDEs, we’re redefining them.", 0.49),
            line("ti", 0.2), line("Q15", 0.2, x: 0.6),
        ])
        XCTAssertEqual(plan.texts, [
            "Read the update from @jetbrains.",
            "After 26 years of building IDEs, we’re redefining them.",
        ])
    }

    func testImageTranslationKeepsOnlyUnsafeBlocksInTheirOriginalLanguage() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        let plan = LocalImageTranslation(region: region, lines: [
            .init(text: "联系@user_2提交问题", boundingBox: CGRect(x: 0, y: 0.8, width: 0.6, height: 0.1)),
            .init(text: "Email a+2@example.com", boundingBox: CGRect(x: 0, y: 0.5, width: 0.6, height: 0.1)),
            .init(text: "@user_2", boundingBox: CGRect(x: 0, y: 0.2, width: 0.6, height: 0.1)),
        ])
        XCTAssertEqual(plan.texts, ["联系@user_2提交问题", "Email a+2@example.com"])
        let output = try await plan.applying(["Contact @user_2 to report issues", "邮件发至a+2@other.com"])
        guard case .text(let text) = output else { return XCTFail("Lost the valid translation") }
        XCTAssertEqual(text, "Contact @user_2 to report issues\nEmail a+2@example.com")
        let unchangedAddress = try await plan.applying(["Contact @other_2", "邮件发至a+2@example.com"])
        guard case .text(let other) = unchangedAddress else { return XCTFail("Lost a valid email address") }
        XCTAssertEqual(other, "联系@user_2提交问题\n邮件发至a+2@example.com")
    }

    func testLocalImageBlocksRejectChangedValuesAndMissingText() async throws {
        let region = try XCTUnwrap(ImageTranslationRegion(image: imageFixture(), captureRect: .zero))
        let plan = LocalImageTranslation(region: region, lines: [
            .init(text: "Download 86 GB from https://example.com or press ⌘K", boundingBox: .zero),
        ])
        guard case .text = try await plan.applying(["从 https://example.com 下载 86\u{00A0}GB 或按 ⌘K"]) else {
            return XCTFail("Nonbreaking spaces between a number and unit preserve the value")
        }
        for output in ["下载 68 GB https://example.com ⌘K", "下载 86 MB https://example.com ⌘K",
                       "下载 86 GB https://example.org ⌘K", "下载 86 GB https://example.com ⌘R"] {
            guard case .changedValue = try await plan.applying([output]) else {
                return XCTFail("Did not catch a changed value in \(output)")
            }
        }
        for invalid in [[], [" "], ["a", "b"]] {
            do {
                _ = try await plan.applying(invalid)
                XCTFail("Accepted missing or malformed translations")
            } catch TranslationError.invalidResponse {}
        }
    }

    private func prepareImageTranslation(
        in model: AppModel, provider: SentenceTranslationSource.SourceType = .omlx
    ) async throws -> (UUID, PendingImageTranslation?) {
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "zh-Hans"
        model.settings.sentenceTranslationPresentationMode = .imageTranslation
        model.settings.updateImageTranslationSource(provider: .local, isEnabled: true)
        model.settings.sentenceTranslationSources = [
            .init(id: UUID(), type: .bing, isEnabled: true),
            .init(id: UUID(), type: provider, isEnabled: true),
        ]
        model.settings.localImageTranslationEngine = provider
        if provider.isLLMProvider {
            model.settings.updateLLMProviderConfiguration(
                for: provider, model: provider == .magpie ? "omlx/Hy-MT3" : "Hy-MT3",
                baseURL: provider == .magpie ? "https://gateway.example/v1" : "http://127.0.0.1:8000/v1"
            )
        }
        model.openManualTranslation()
        let id = try XCTUnwrap(model.activeLookupID)
        let box = CGRect(x: 0.1, y: 0.75, width: 0.7, height: 0.15)
        let line = RecognizedTextLine(text: "Download settings", boundingBox: box)
        try await model.performImageSentenceTranslation(
            image: imageFixture(), captureRect: CGRect(x: 100, y: 100, width: 400, height: 200),
            selection: .init(text: line.text, lines: [line], boundingBox: box), lookupID: id
        )
        if case .paragraphResult(let content) = model.overlayState {
            let pending = try XCTUnwrap(content.pendingImage, "Only a send preview may open a panel")
            XCTAssertTrue(model.overlayWindowController.isVisible)
            XCTAssertEqual(model.activeInPlaceImageTranslationContent?.state, .awaitingConfirmation)
            return (id, pending)
        }
        XCTAssertEqual(model.overlayState, .idle)
        XCTAssertFalse(model.overlayWindowController.isVisible)
        return (id, nil)
    }

    private func imageResult(in model: AppModel) async throws -> InPlaceImageTranslationContent {
        let deadline = ContinuousClock.now + .seconds(3)
        while model.activeInPlaceImageTranslationContent?.state == .loading, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(model.overlayState, .idle)
        XCTAssertFalse(model.overlayWindowController.isVisible)
        let result = try XCTUnwrap(model.activeInPlaceImageTranslationContent)
        XCTAssertNotEqual(result.state, .loading)
        XCTAssertNotEqual(result.state, .awaitingConfirmation)
        return result
    }

    func testImageLookupWithoutCapturePermissionDoesNotOpenManualInput() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.sentenceTranslationPresentationMode = .imageTranslation
        model.settings.ocrSentenceTranslationEnabled = true
        // PermissionManager starts ungranted. No async refresh or capture runs during this gesture.
        XCTAssertFalse(model.permissions.status.screenRecording)
        for mode in DoubleTapSentenceTranslationMode.allCases {
            model.settings.doubleTapSentenceTranslationMode = mode
            model.handleHotkeyTrigger()
            model.handleHotkeyDoubleTap()
            model.handlePersistentSentenceOverlayRelease()
            let warning = try XCTUnwrap(model.activeInPlaceImageTranslationContent)
            XCTAssertEqual(warning.state, .failed(L("Enable Screen Recording")))
            XCTAssertFalse(warning.sourceRect.isEmpty)
            XCTAssertEqual(model.overlayState, .idle)
            XCTAssertFalse(model.overlayWindowController.isVisible)
            XCTAssertTrue(model.isParagraphOverlayPinned)
            model.dismissOverlay()
            XCTAssertNil(model.activeInPlaceImageTranslationContent)
        }
    }

    func testImageWithoutTextStaysInPlaceAndDismissedLookupCannotReopenIt() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.sentenceTranslationPresentationMode = .imageTranslation
        model.settings.updateImageTranslationSource(provider: .local, isEnabled: true)
        model.settings.sentenceTranslationSources = [.init(id: UUID(), type: .native, isEnabled: true)]
        model.settings.localImageTranslationEngine = .native
        model.openManualTranslation()
        let id = try XCTUnwrap(model.activeLookupID)
        let rect = CGRect(x: 100, y: 100, width: 400, height: 200)
        let empty = RecognizedParagraph(text: "", lines: [], boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1))
        let image = try imageFixture()
        await model.performImageSentenceTranslation(image: image, captureRect: rect, selection: empty, lookupID: id)
        let result = try await imageResult(in: model)
        XCTAssertEqual(result.sourceRect, rect)
        XCTAssertEqual(result.state, .failed(L("No text detected")))
        model.settings.targetLanguage = model.settings.targetLanguage == "fr" ? "de" : "fr"
        XCTAssertNil(model.activeLookupID)
        XCTAssertNil(model.activeInPlaceImageTranslationContent)
        await model.performImageSentenceTranslation(image: image, captureRect: rect, selection: empty, lookupID: id)
        XCTAssertNil(model.activeInPlaceImageTranslationContent)
        XCTAssertFalse(model.overlayWindowController.isVisible)
    }

    func testMagpieTranslatesImageTextImmediatelyEvenWithParallelSentenceRequests() async throws {
        let model = try makeModel()
        model.settings.requestsSentenceTranslationsInParallel = true
        let observation = model.$overlayState.sink { state in
            if case .paragraphResult(let content) = state {
                XCTAssertNil(content.pendingImage, "Magpie should never present a confirmation card")
            }
        }
        LLMProviderCredentialStore.setTestAPIKeyOverride("", for: .magpie)
        defer {
            observation.cancel()
            model.dismissOverlay()
            LLMProviderCredentialStore.clearTestAPIKeyOverrides()
            MockLLMURLProtocol.requestHandler = nil
        }
        var requests = 0
        MockLLMURLProtocol.requestHandler = { request in
            requests += 1
            XCTAssertEqual(request.url?.absoluteString, "https://gateway.example/v1/chat/completions")
            let body = try request.jsonBody()
            XCTAssertEqual(body["model"] as? String, "omlx/Hy-MT3")
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            let prompt = try XCTUnwrap(messages.last?["content"])
            XCTAssertTrue(prompt.contains("Download settings"))
            XCTAssertFalse(prompt.contains("data:image/"))
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
            ))
            return (response, Data(#"{"choices":[{"message":{"content":"[{\"id\":0,\"text\":\"下载设置\"}]"}}]}"#.utf8))
        }

        // Blank source pixels cannot be erased. Keep the verified text within this selection.
        let (_, pending) = try await prepareImageTranslation(in: model, provider: .magpie)
        XCTAssertEqual(model.settings.initialSentenceTranslationSources.map(\.type), [.bing, .magpie])
        XCTAssertEqual(requests, 1)
        XCTAssertNil(pending)
        let result = try await imageResult(in: model)
        guard case .text("下载设置", let colors) = result.state else {
            return XCTFail("Expected the validated text in the selected region")
        }
        // The fixture draws sRGB red into the display's RGB profile.
        let background = try XCTUnwrap(colors?.background.components)
        XCTAssertGreaterThan(background[0], 0.9)
        XCTAssertLessThan(background[2], 0.1, "Use the red selection, not the blue part below it")
        XCTAssertEqual(result.sourceRect, CGRect(x: 136, y: 246, width: 288, height: 38))

        model.settings.localQueriesOnly = true
        let (_, blocked) = try await prepareImageTranslation(in: model, provider: .magpie)
        XCTAssertNil(blocked)
        XCTAssertEqual(requests, 1)
        let warning = try await imageResult(in: model)
        guard case .failed = warning.state else { return XCTFail("Expected a privacy warning") }
        XCTAssertEqual(warning.sourceRect, result.sourceRect)
    }

    func testImageModelWaitsForConfirmationThenReusesTranslationWhenRenderingIsUnsafe() async throws {
        let provider = SentenceTranslationSource.SourceType.omlx
        let model = try makeModel()
        model.settings.requestsSentenceTranslationsInParallel = false
        LLMProviderCredentialStore.setTestAPIKeyOverride("", for: provider)
        defer {
            model.dismissOverlay()
            LLMProviderCredentialStore.clearTestAPIKeyOverrides()
            MockLLMURLProtocol.requestHandler = nil
        }
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("Unexpected request before confirmation")
            throw URLError(.cancelled)
        }
        let (id, card) = try await prepareImageTranslation(in: model, provider: provider)
        XCTAssertEqual(model.settings.initialSentenceTranslationSources.map(\.type), [.bing])
        let pending = try XCTUnwrap(card)
        guard case .text(let plan, let service) = pending.payload else { return XCTFail("Expected text") }
        XCTAssertEqual(plan.texts, ["Download settings"])
        XCTAssertEqual(service.provider, provider)
        let configuration = try XCTUnwrap(service.configuration)
        XCTAssertEqual(configuration, model.settings.llmProviderConfiguration(for: provider))
        XCTAssertTrue(pending.canSend(using: model.settings, lookupID: id))
        XCTAssertFalse(pending.canSend(using: model.settings, lookupID: UUID()))
        let received = expectation(description: "One confirmed request")
        received.assertForOverFulfill = true
        MockLLMURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, configuration.baseURL + "/chat/completions")
            let body = try request.jsonBody()
            XCTAssertEqual(body["model"] as? String, configuration.model)
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            XCTAssertTrue(messages.last?["content"]?.contains("Download settings") == true)
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
            ))
            received.fulfill()
            return (response, Data(#"{"choices":[{"message":{"content":"[{\"id\":0,\"text\":\"下载设置\"}]"}}]}"#.utf8))
        }
        model.confirmImageTranslation(id: id)
        model.confirmImageTranslation(id: id)
        await fulfillment(of: [received], timeout: 3)
        let result = try await imageResult(in: model)
        XCTAssertEqual(result.sourceRect, pending.rect)
        guard case .text("下载设置", .some) = result.state else {
            return XCTFail("The confirmed translation should use the captured background")
        }
    }

    func testWebImagePreviewCannotBeSentAfterServiceSwitchDisableOrLocalOnlyMode() async throws {
        let model = try makeModel()
        defer {
            model.dismissOverlay()
            MockLLMURLProtocol.requestHandler = nil
        }
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("A stale preview must not send text to any provider")
            throw URLError(.cancelled)
        }
        let (id, card) = try await prepareImageTranslation(in: model, provider: .google)
        let pending = try XCTUnwrap(card)
        guard case .text(_, let service) = pending.payload else { return XCTFail("Expected a text preview") }
        XCTAssertEqual(service.provider, .google)
        XCTAssertNil(service.configuration)
        XCTAssertTrue(pending.canSend(using: model.settings, lookupID: id))
        model.settings.localImageTranslationEngine = .bing
        XCTAssertFalse(pending.canSend(using: model.settings, lookupID: id))
        model.settings.localImageTranslationEngine = .google
        model.settings.sentenceTranslationSources[1].isEnabled = false
        XCTAssertFalse(pending.canSend(using: model.settings, lookupID: id))
        model.confirmImageTranslation(id: id)
        XCTAssertEqual(model.settings.localImageTranslationEngine, .google)
        let blocked = try await imageResult(in: model)
        guard case .failed = blocked.state else {
            return XCTFail("A disabled service must prompt for a new selection")
        }
        XCTAssertEqual(blocked.sourceRect, pending.rect)
        model.settings.sentenceTranslationSources[1].isEnabled = true
        model.settings.localQueriesOnly = true
        XCTAssertFalse(pending.canSend(using: model.settings, lookupID: id))
        let (_, localOnly) = try await prepareImageTranslation(in: model, provider: .google)
        XCTAssertNil(localOnly)
        let warning = try await imageResult(in: model)
        guard case .failed = warning.state else { return XCTFail("Expected a privacy warning") }
    }

    func testRejectedImageTranslationKeepsTheSourceAndShowsAnInPlaceWarning() async throws {
        let model = try makeModel()
        model.settings.hideOriginalTextInSentenceOverlay = true
        LLMProviderCredentialStore.setTestAPIKeyOverride("", for: .omlx)
        defer {
            model.dismissOverlay()
            LLMProviderCredentialStore.clearTestAPIKeyOverrides()
            MockLLMURLProtocol.requestHandler = nil
        }
        let (id, card) = try await prepareImageTranslation(in: model)
        let pending = try XCTUnwrap(card)
        MockLLMURLProtocol.requestHandler = { request in
            let response = try XCTUnwrap(HTTPURLResponse(
                url: try XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil
            ))
            return (response, Data(#"{"choices":[{"message":{"content":"[{\"id\":0,\"text\":\"下载设置 123\"}]"}}]}"#.utf8))
        }
        model.confirmImageTranslation(id: id)
        let result = try await imageResult(in: model)
        XCTAssertEqual(result.sourceRect, pending.rect)
        XCTAssertEqual(result.state, .failed(L("The translation changed a number, link, username or shortcut. Check the original text.")))
    }

    func testImagePreviewCannotBeSentAfterPrivacyOrDestinationChanges() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        let (id, card) = try await prepareImageTranslation(in: model)
        let pending = try XCTUnwrap(card)
        model.settings.updateLLMProviderConfiguration(for: .omlx, model: "Hy-MT3", baseURL: "https://example.com")
        XCTAssertFalse(pending.canSend(using: model.settings, lookupID: id))
        model.settings.updateLLMProviderConfiguration(for: .omlx, model: "Hy-MT3", baseURL: "http://127.0.0.1:8000/v1")
        model.settings.localQueriesOnly = true
        XCTAssertFalse(pending.canSend(using: model.settings, lookupID: id))
        model.confirmImageTranslation(id: id)
        let (_, blocked) = try await prepareImageTranslation(in: model)
        XCTAssertNil(blocked)
        let result = try await imageResult(in: model)
        guard case .failed(let message) = result.state else { return XCTFail("Expected a privacy warning") }
        XCTAssertFalse(message.isEmpty)
    }

    func testImagePreviewSurvivesReleaseDuringCaptureAndEscapeClearsTheRequest() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = true
        model.settings.sentenceTranslationPresentationMode = .imageTranslation
        model.settings.updateImageTranslationSource(provider: .baidu, isEnabled: true)
        model.handleHotkeyTrigger()
        let id = try XCTUnwrap(model.activeLookupID)
        let rect = CGRect(x: 220, y: 250, width: 300, height: 30)
        model.setParagraphSourceRegion(rect, selectionMode: .manualRegion)
        model.overlayState = .paragraphLoading
        model.handlePersistentSentenceOverlayRelease()
        XCTAssertTrue(model.isParagraphOverlayPinned)
        XCTAssertFalse(model.overlayWindowController.isVisible)
        var preview = ParagraphOverlayContent(translationState: .failed(""), showsNativeTranslation: false)
        preview.pendingImage = PendingImageTranslation(
            id: id, rect: rect, languages: .fixed(sourceIdentifier: "en", targetIdentifier: "fr"),
            payload: .image(Data(), model.settings.imageTranslationProviderConfiguration(for: .baidu))
        )
        model.updateOverlay(state: .paragraphResult(preview))
        XCTAssertTrue(model.overlayWindowController.isVisible)
        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        XCTAssertTrue(model.handleOverlayEscapeKey(escape))
        XCTAssertNil(model.activeLookupID)
        model.confirmImageTranslation(id: id)
        XCTAssertEqual(model.overlayState, .idle)
    }

    func testImageRegionDragCancellationRestoresPendingPreviewWithoutStartingLookup() async throws {
        let provider = SentenceTranslationSource.SourceType.omlx
        let model = try makeModel()
        LLMProviderCredentialStore.setTestAPIKeyOverride("", for: provider)
        defer {
            model.dismissOverlay()
            LLMProviderCredentialStore.clearTestAPIKeyOverrides()
            MockLLMURLProtocol.requestHandler = nil
        }
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("Unexpected request before confirmation")
            throw URLError(.cancelled)
        }
        let (id, card) = try await prepareImageTranslation(in: model, provider: provider)
        let pending = try XCTUnwrap(card)
        let rect = pending.rect
        let controller = model.inPlaceImageTranslationWindowController
        let bottomRight = try XCTUnwrap(
            controller.handleWindow(for: .bottomRight)?.contentView as? ImageTranslationRegionHandleView
        )
        let start = CGPoint(x: rect.maxX, y: rect.minY)
        func beginDrag() {
            bottomRight.onPressed?(start)
            bottomRight.onDragged?(CGPoint(x: start.x + 8, y: start.y - 4))
        }

        XCTAssertEqual(model.activeLookupID, id)
        XCTAssertTrue(model.overlayWindowController.isVisible)
        beginDrag()
        XCTAssertTrue(controller.isDraggingRegion)
        XCTAssertFalse(model.overlayWindowController.isVisible)

        let escape = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        XCTAssertTrue(model.handleOverlayEscapeKey(escape))
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertEqual(model.activeLookupID, id)
        XCTAssertEqual(
            model.activeInPlaceImageTranslationContent,
            InPlaceImageTranslationContent(state: .awaitingConfirmation, sourceRect: rect)
        )
        XCTAssertTrue(model.overlayWindowController.isVisible)
        guard case .paragraphResult(let content) = model.overlayState else {
            return XCTFail("Expected the pending image preview to remain")
        }
        XCTAssertEqual(content.pendingImage?.id, id)

        beginDrag()
        XCTAssertTrue(controller.isDraggingRegion)
        XCTAssertFalse(model.overlayWindowController.isVisible)
        NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertEqual(model.activeLookupID, id)
        XCTAssertEqual(model.activeInPlaceImageTranslationContent?.sourceRect, rect)
        XCTAssertEqual(model.activeInPlaceImageTranslationContent?.state, .awaitingConfirmation)
        XCTAssertTrue(model.overlayWindowController.isVisible)
    }

    func testImageRegionResizeCommitRetranslatesAtFinalRectOnce() async throws {
        let provider = SentenceTranslationSource.SourceType.omlx
        let model = try makeModel()
        LLMProviderCredentialStore.setTestAPIKeyOverride("", for: provider)
        defer {
            model.dismissOverlay()
            LLMProviderCredentialStore.clearTestAPIKeyOverrides()
            MockLLMURLProtocol.requestHandler = nil
        }
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("Unexpected request after region resize")
            throw URLError(.cancelled)
        }
        let (_, card) = try await prepareImageTranslation(in: model, provider: provider)
        let pending = try XCTUnwrap(card)
        let source = pending.rect
        let screen = try XCTUnwrap(NSScreen.screens.first {
            $0.frame.contains(CGPoint(x: source.midX, y: source.midY))
        } ?? NSScreen.main)
        model.settings.sentenceTranslationPresentationMode = .overlayPanel
        let controller = model.inPlaceImageTranslationWindowController
        let bottomRight = try XCTUnwrap(
            controller.handleWindow(for: .bottomRight)?.contentView as? ImageTranslationRegionHandleView
        )
        let start = CGPoint(x: source.maxX, y: source.minY)
        let end = CGPoint(x: start.x + 24, y: start.y - 12)
        let expected = ImageTranslationRegionGeometry.resizedRect(
            from: source,
            handle: .bottomRight,
            screenDelta: CGSize(width: 24, height: -12),
            screenFrame: screen.frame
        )
        bottomRight.onPressed?(start)
        bottomRight.onDragged?(CGPoint(x: start.x + 8, y: start.y - 4))
        XCTAssertTrue(controller.isDraggingRegion)
        bottomRight.onReleased?(end)

        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertEqual(controller.visibleFrame, expected)
        XCTAssertEqual(model.activeInPlaceImageTranslationContent?.sourceRect, expected)
        XCTAssertEqual(
            model.activeInPlaceImageTranslationContent?.state,
            .failed(L("Settings changed. Select the area again."))
        )
        XCTAssertNil(model.activeLookupID)
        XCTAssertTrue(model.isParagraphOverlayPinned)
        XCTAssertEqual(model.overlayState, .idle)
        XCTAssertFalse(model.overlayWindowController.isVisible)
    }

    func testReadOnlyReviewDoesNotInvalidateReplacementOrChangeSettings() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.hideOriginalTextInSentenceOverlay = true
        model.isParagraphOverlayPinned = true
        let before = ParagraphOverlayContent(originalText: "Please charge the battery.", translationState: .ready("请给电池充电。"))
        model.updateOverlay(state: .paragraphResult(before), anchor: CGPoint(x: 400, y: 400))
        model.toggleOriginalReview()
        guard case .paragraphResult(let reviewed) = model.overlayState else { return XCTFail("Missing review") }
        XCTAssertTrue(reviewed.showsOriginalForReview)
        XCTAssertFalse(reviewed.isManualInputFallback)
        XCTAssertEqual(reviewed.replacementText(for: .native), "请给电池充电。")
        let visibility = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: true, isParagraphOverlayPinned: true, hidesOriginalTextSetting: true,
            isOriginalEditorExpanded: false, reviewsOriginal: true
        )
        XCTAssertTrue(visibility.showsOriginalTextRegion)
        XCTAssertFalse(visibility.usesEditableOriginalText)
        model.toggleOriginalReview()
        XCTAssertEqual(model.overlayState, .paragraphResult(before))
        model.toggleOriginalReview()
        model.editReviewedOriginal()
        guard case .paragraphResult(let editing) = model.overlayState else { return XCTFail("Missing editor") }
        XCTAssertNil(editing.replacementText(for: .native))
        XCTAssertTrue(model.settings.hideOriginalTextInSentenceOverlay)
    }

    func testOnlyConfirmedTapOffersWordRecoveryInEitherOrder() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.keepWordOverlayAfterTap = true
        model.settings.selectedTextTranslationEnabled = false
        let anchor = CGPoint(x: 333, y: 333)
        model.handleHotkeyTrigger()
        let firstID = try XCTUnwrap(model.activeLookupID)
        model.recordWordFailure(.noWord, lookupID: firstID, anchor: anchor)
        XCTAssertEqual(model.overlayState, .idle)
        model.handleHotkeyRelease()
        XCTAssertEqual(model.overlayState, .idle)
        for first in [true, false] {
            model.handleHotkeyTrigger()
            let lookup = try XCTUnwrap(model.activeLookupID)
            if !first { model.handleHotkeyTapRelease() }
            model.recordWordFailure(.captureFailed, lookupID: lookup, anchor: anchor)
            if first { model.handleHotkeyTapRelease() }
            guard case .paragraphResult(let recovery) = model.overlayState else { return XCTFail("Missing recovery") }
            XCTAssertTrue(recovery.isManualTextEntry)
            XCTAssertEqual(recovery.entryReason, .captureFailed)
            XCTAssertTrue(model.isParagraphOverlayPinned)
            XCTAssertEqual(model.overlayAnchor, anchor)
            model.recordWordFailure(.permission, lookupID: firstID, anchor: .zero)
            XCTAssertEqual(model.overlayState, .paragraphResult(recovery))
            model.dismissOverlay()
        }
        model.settings.ocrSentenceTranslationEnabled = false
        model.handleHotkeyTrigger()
        model.recordWordFailure(.noWord, lookupID: try XCTUnwrap(model.activeLookupID), anchor: anchor)
        model.handleHotkeyDoubleTap()
        model.handlePersistentSentenceOverlayRelease()
        XCTAssertEqual(model.overlayState, .idle)
        model.openManualTranslation()
        guard case .paragraphResult(let manual) = model.overlayState else { return XCTFail("Missing menu input") }
        XCTAssertTrue(manual.isManualTextEntry)
        XCTAssertEqual(manual.entryReason, .menu)
        XCTAssertNil(manual.entryReason?.message)
        XCTAssertTrue(model.overlayWindowController.isVisible)
        XCTAssertNil(model.activePronunciationRequest)
    }

    func testManualInputRequiresOneWholeWord() {
        for word in ["page", "café", "don't", "well-known", "H2O"] {
            XCTAssertTrue(OCRService.isSingleWord(word, language: "en"), word)
        }
        for text in ["", "123", "!", "page.", "page one", "first\npage", "example.com", "one/two", "👋-page"] {
            XCTAssertFalse(OCRService.isSingleWord(text, language: "en"), text)
        }
        XCTAssertTrue(OCRService.isSingleWord("页面", language: "zh-Hans"))
        XCTAssertFalse(OCRService.isSingleWord("我爱你", language: "zh-Hans"))
    }

    func testManualRecoveryLooksUpWordsInlineAndCanSwitchBackAndForth() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.keepWordOverlayAfterTap = true
        model.settings.selectedTextTranslationEnabled = false
        model.settings.playWordPronunciation = false
        model.settings.copyWord = false
        model.settings.sourceLanguage = "en"
        model.settings.targetLanguage = "en"
        model.settings.dictionarySources = [.init(id: UUID(), name: "System", type: .system, isEnabled: true)]
        model.settings.sentenceTranslationSources = [.init(id: UUID(), type: .native, isEnabled: true)]
        model.handleHotkeyTrigger()
        let anchor = CGPoint(x: 360, y: 360)
        model.recordWordFailure(.noWord, lookupID: try XCTUnwrap(model.activeLookupID), anchor: anchor)
        model.handleHotkeyTapRelease()

        func submitWord(_ input: String) async throws -> OverlayContent {
            model.updateParagraphOriginalText(input)
            model.submitParagraphOriginalText()
            let deadline = ContinuousClock.now + .seconds(3)
            while model.overlayState.wordResult?.hasPendingResults != false, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            if case .paragraphResult(let panel) = model.overlayState {
                XCTAssertEqual(panel.originalText, input)
                XCTAssertFalse(panel.isEditingUntranslatedText)
                XCTAssertFalse(panel.canRequestComparison)
                XCTAssertTrue(panel.requestedResults.isEmpty)
            } else {
                XCTFail("Expected the original manual panel to stay open")
            }
            XCTAssertNil(model.paragraphWordContent)
            XCTAssertEqual(model.overlayAnchor, anchor)
            return try XCTUnwrap(model.overlayState.wordResult)
        }

        let word = try await submitWord("  page\n")
        XCTAssertEqual(word.word, "page")
        XCTAssertEqual(word.primaryTranslationState, .ready("page", isFallback: false))
        XCTAssertEqual(word.dictionarySections.map(\.sourceType), [.system])
        XCTAssertFalse(word.hasPendingResults)
        XCTAssertEqual(word.lookupID, model.activeLookupID)

        model.updateParagraphOriginalText("next page")
        XCTAssertNil(model.overlayState.wordResult)
        XCTAssertNil(model.activeLookupID)
        model.submitParagraphOriginalText()
        guard case .paragraphResult(let sentence) = model.overlayState else { return XCTFail("Missing sentence") }
        XCTAssertEqual(sentence.requestedResults.map(\.sourceType), [.native])
        XCTAssertNil(sentence.manualWord)
        let next = try await submitWord("book")
        XCTAssertEqual(next.word, "book")
        XCTAssertNotEqual(next.lookupID, word.lookupID)

        model.changeWordSource(to: "fr", lookupID: try XCTUnwrap(next.lookupID))
        let deadline = ContinuousClock.now + .seconds(2)
        while model.overlayState.wordResult?.lookupID == next.lookupID, ContinuousClock.now < deadline {
            await Task.yield()
        }
        guard case .paragraphResult(let corrected) = model.overlayState else { return XCTFail("Lost editor") }
        XCTAssertEqual(corrected.manualWord?.sourceLanguageIdentifier, "fr")
        XCTAssertEqual(corrected.manualWord?.historyLookup, next.historyLookup)
    }

    func testEditBeforeManualWordTaskStartsInvalidatesSubmission() async throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.copyWord = false
        model.settings.playWordPronunciation = false
        model.settings.dictionarySources = []
        model.openManualTranslation()
        let initialID = model.activeLookupID
        let window = try XCTUnwrap(model.overlayWindowController.window)
        let editor = try XCTUnwrap(textViews(in: XCTUnwrap(window.contentView)).first(where: \.isEditable))
        editor.insertText("page", replacementRange: NSRange(location: 0, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertNotEqual(try XCTUnwrap(model.activeLookupID), initialID)
        model.updateParagraphOriginalText("pages")
        await Task.yield()
        XCTAssertNil(model.activeLookupID)
        guard case .paragraphResult(let panel) = model.overlayState else { return XCTFail("Lost editor") }
        XCTAssertEqual(panel.originalText, "pages")
        XCTAssertNil(panel.manualWord)
        XCTAssertTrue(panel.isEditingUntranslatedText)
    }

    private func textViews(in view: NSView) -> [WordLookupTextView] {
        if let text = view as? WordLookupTextView { return [text] }
        return view.subviews.flatMap(textViews)
    }

    func testManualWordDefinitionsRenderBelowTheSameEditor() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        model.settings.continuousTranslation = true
        model.settings.sentencePopupSize = SentencePopupSize(width: 535, maxHeight: 540)
        model.settings.hideOriginalTextInSentenceOverlay = true
        model.openManualTranslation()
        model.updateParagraphOriginalText("page")
        guard case .paragraphResult(var panel) = model.overlayState else { return XCTFail("Missing editor") }
        let window = try XCTUnwrap(model.overlayWindowController.window)
        window.appearance = NSAppearance(named: .darkAqua)
        let view = try XCTUnwrap(window.contentView)
        model.overlayWindowController.refreshLayoutIfNeeded()
        let editor = try XCTUnwrap(textViews(in: view).first(where: \.isEditable))
        let entry = DictionaryEntry(
            word: "page", phonetic: "peɪdʒ",
            definitions: [
                .init(partOfSpeech: "noun", field: nil, meaning: "a sheet of paper", translation: "页，页面", examples: []),
                .init(partOfSpeech: "verb", field: nil, meaning: "to summon", translation: "呼叫，传呼", examples: []),
            ],
            source: .advancedDictionary, synonyms: []
        )
        panel.manualWord = OverlayContent(
            word: entry.word, phonetic: entry.phonetic, primaryTranslationState: .ready("页", isFallback: false),
            usesCompactPrimaryTranslationStyle: true, dictionarySections: [.init(sourceType: .ecdict, state: .ready(entry))],
            sourceLanguageIdentifier: "en", targetLanguageIdentifier: "zh-Hans"
        )
        panel.manualWord?.lookupID = model.activeLookupID
        model.updateOverlay(state: .paragraphResult(panel))
        model.overlayWindowController.refreshLayoutIfNeeded()
        window.layoutIfNeeded()
        let texts = textViews(in: view)
        XCTAssertTrue(texts.first(where: \.isEditable) === editor)
        XCTAssertEqual(editor.string, "page")
        let meaning = try XCTUnwrap(texts.first { $0.string == "页，页面" })
        XCTAssertTrue(meaning.isSelectable)
        XCTAssertLessThan(meaning.convert(meaning.bounds, to: nil).maxY, editor.convert(editor.bounds, to: nil).minY)
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "Manual word lookup"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLocalQueriesFilterEveryProviderWithoutReplacingPreferences() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        let settings = model.settings
        settings.wordTTSProvider = .google
        settings.sentenceTTSProvider = .youdao
        settings.dictionarySources = [.system, .ecdict, .google, .youdao, .freeDictionaryAPI].map {
            DictionarySource(id: UUID(), name: $0.rawValue, type: $0, isEnabled: true)
        }
        settings.sentenceTranslationSources = [.ollama, .native, .google].map {
            SentenceTranslationSource(id: UUID(), type: $0, isEnabled: true)
        }
        settings.requestsSentenceTranslationsInParallel = true
        settings.sentenceTranslationPresentationMode = .imageTranslation
        settings.updateImageTranslationSource(provider: .baidu, isEnabled: true)
        model.openManualTranslation()
        let id = try XCTUnwrap(model.activeLookupID)
        let image = PendingImageTranslation(
            id: id, rect: .zero, languages: .fixed(sourceIdentifier: "en", targetIdentifier: "fr"),
            payload: .image(Data([0]), settings.imageTranslationProviderConfiguration(for: .baidu))
        )
        XCTAssertTrue(image.canSend(using: settings, lookupID: id))
        XCTAssertFalse(image.canSend(using: settings, lookupID: UUID()))
        settings.localQueriesOnly = true
        XCTAssertEqual(model.overlayState, .idle)
        XCTAssertEqual(settings.availableDictionarySources.map(\.type), [.system, .ecdict])
        XCTAssertEqual(settings.initialSentenceTranslationSources.map(\.type), [.native])
        XCTAssertEqual(settings.speechProvider(for: .word), .apple)
        XCTAssertEqual(settings.speechProvider(for: .sentence), .apple)
        XCTAssertFalse(image.canSend(using: settings, lookupID: id))
        settings.localQueriesOnly = false
        XCTAssertEqual(settings.availableDictionarySources, settings.dictionarySources)
        XCTAssertEqual(settings.initialSentenceTranslationSources.map(\.type), [.ollama, .native, .google])
        XCTAssertEqual(settings.speechProvider(for: .word), .google)
        XCTAssertEqual(settings.speechProvider(for: .sentence), .youdao)
        settings.updateImageTranslationProviderConfiguration(for: .baidu, appID: "", endpoint: "https://new.example/image")
        XCTAssertFalse(image.canSend(using: settings, lookupID: id))
        XCTAssertEqual(SettingsStore.endpointLabel("https://user:pass@example.org/private?token=abc", provider: "Example"),
                       "Example · example.org")
    }

    func testOnDeviceModeHasNoOnlineRetryWhenSystemTranslationIsOff() throws {
        let model = try makeModel()
        defer { model.dismissOverlay() }
        let online = SentenceTranslationSource(id: UUID(), type: .youdao, isEnabled: true)
        model.settings.sentenceTranslationSources = [
            online,
            .init(id: UUID(), type: .ollama, isEnabled: true),
            .init(id: UUID(), type: .native, isEnabled: false),
        ]
        model.settings.requestsSentenceTranslationsInParallel = true
        model.settings.localQueriesOnly = true
        model.openManualTranslation()
        model.updateParagraphOriginalText("The hotel will not charge you.")
        model.submitParagraphOriginalText()
        let id = try XCTUnwrap(model.activeLookupID)
        guard case .paragraphResult(let panel) = model.overlayState,
              case .failed(let explanation) = panel.translationState else {
            return XCTFail("Expected an explanation of the missing local service")
        }
        XCTAssertFalse(explanation.isEmpty)
        XCTAssertTrue(panel.requestedResults.isEmpty)
        XCTAssertTrue(panel.unrequestedSources(in: model.settings.availableSentenceSources).isEmpty)
        XCTAssertFalse(model.requestSentenceComparison(
            online, destination: model.settings.sentenceDestination(.youdao), lookupID: id
        ))
        XCTAssertEqual(model.overlayState, .paragraphResult(panel))
        model.settings.localQueriesOnly = false
        XCTAssertEqual(model.overlayState, .idle)
        XCTAssertFalse(model.requestSentenceComparison(
            online, destination: model.settings.sentenceDestination(.youdao), lookupID: id
        ))
    }
}
