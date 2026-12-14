import SwiftData
import XCTest
@testable import SnapTra_Translator

final class InPlaceTranslationLayoutTests: XCTestCase {
    func testResolveKeepsSmallLineReadableAndInsideHeight() {
        let result = InPlaceTranslationLayout.resolve(
            sourceRect: CGRect(x: 0, y: 0, width: 180, height: 24),
            preferredFontSize: 18,
            translatedText: "短句翻译"
        )

        XCTAssertEqual(result.padding, 4)
        XCTAssertEqual(result.cornerRadius, 4)
        XCTAssertLessThanOrEqual(result.fontSize, 24 * 0.48)
        XCTAssertGreaterThanOrEqual(result.fontSize, 10)
    }

    func testResolveReducesFontForLongTranslations() {
        let short = InPlaceTranslationLayout.resolve(
            sourceRect: CGRect(x: 0, y: 0, width: 420, height: 90),
            preferredFontSize: 18,
            translatedText: "短句翻译"
        )
        let long = InPlaceTranslationLayout.resolve(
            sourceRect: CGRect(x: 0, y: 0, width: 420, height: 90),
            preferredFontSize: 18,
            translatedText: String(repeating: "这是一段较长的翻译内容", count: 8)
        )

        XCTAssertLessThan(long.fontSize, short.fontSize)
    }

    func testResolveCapsLargeTextAtMaximumFontSize() {
        let result = InPlaceTranslationLayout.resolve(
            sourceRect: CGRect(x: 0, y: 0, width: 800, height: 300),
            preferredFontSize: 40,
            translatedText: "Large translation"
        )

        XCTAssertEqual(result.fontSize, 22)
        XCTAssertEqual(result.padding, 8)
        XCTAssertEqual(result.cornerRadius, 7)
    }

    func testResolveAlignsTextFrameToFirstSourceLine() {
        let sourceRect = CGRect(x: 100, y: 200, width: 300, height: 120)
        let result = InPlaceTranslationLayout.resolve(
            sourceRect: sourceRect,
            sourceLineRects: [CGRect(x: 130, y: 230, width: 180, height: 24)],
            preferredFontSize: 18,
            translatedText: "需要软件更新"
        )

        XCTAssertGreaterThanOrEqual(result.textFrame.origin.x, 30)
        XCTAssertGreaterThanOrEqual(result.textFrame.origin.y, 30)
        XCTAssertLessThan(result.textFrame.origin.x, 40)
        XCTAssertLessThan(result.textFrame.origin.y, 40)
        XCTAssertGreaterThan(result.textFrame.size.width, 240)
        XCTAssertGreaterThan(result.textFrame.size.height, 70)
    }

    func testResolveFallsBackToTopLeadingWhenLineRectsAreEmpty() {
        let result = InPlaceTranslationLayout.resolve(
            sourceRect: CGRect(x: 0, y: 0, width: 220, height: 80),
            sourceLineRects: [],
            preferredFontSize: 16,
            translatedText: "Fallback"
        )

        XCTAssertGreaterThanOrEqual(result.textFrame.origin.x, 2)
        XCTAssertGreaterThanOrEqual(result.textFrame.origin.y, 2)
        XCTAssertGreaterThan(result.textFrame.size.width, 180)
        XCTAssertGreaterThan(result.textFrame.size.height, 50)
    }

    func testResolveKeepsTextFrameInsideSourceBounds() {
        let result = InPlaceTranslationLayout.resolve(
            sourceRect: CGRect(x: 100, y: 100, width: 140, height: 40),
            sourceLineRects: [CGRect(x: 230, y: 135, width: 200, height: 20)],
            preferredFontSize: 16,
            translatedText: "Long translated text"
        )

        XCTAssertGreaterThanOrEqual(result.textFrame.origin.x, 0)
        XCTAssertGreaterThanOrEqual(result.textFrame.origin.y, 0)
        XCTAssertLessThanOrEqual(result.textFrame.origin.x + result.textFrame.size.width, 140)
        XCTAssertLessThanOrEqual(result.textFrame.origin.y + result.textFrame.size.height, 40)
    }

    func testStyleResolverUsesDarkTextOnLightBackground() {
        let image = makeSolidImage(red: 0.95, green: 0.95, blue: 0.95)
        let style = InPlaceTranslationStyleResolver.resolve(
            captureImage: image,
            captureRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            sourceRect: CGRect(x: 10, y: 10, width: 40, height: 30),
            sourceLineRects: []
        )

        XCTAssertLessThan(style.foregroundColor.relativeTestLuminance, 0.5)
    }

    func testStyleResolverUsesLightTextOnDarkBackground() {
        let image = makeSolidImage(red: 0.05, green: 0.05, blue: 0.05)
        let style = InPlaceTranslationStyleResolver.resolve(
            captureImage: image,
            captureRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            sourceRect: CGRect(x: 10, y: 10, width: 40, height: 30),
            sourceLineRects: []
        )

        XCTAssertGreaterThan(style.foregroundColor.relativeTestLuminance, 0.5)
    }

    func testStyleResolverReturnsOpaqueDefaultsWithoutImage() {
        let style = InPlaceTranslationStyleResolver.resolve(
            captureImage: nil,
            captureRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            sourceRect: CGRect(x: 10, y: 10, width: 40, height: 30),
            sourceLineRects: []
        )

        XCTAssertEqual(style.backgroundColor.alphaComponent, 1, accuracy: 0.001)
        XCTAssertEqual(style.borderColor.alphaComponent, 1, accuracy: 0.001)
    }

    func testStyleResolverUsesOpaqueBackgroundToCoverSourceText() {
        let image = makeSolidImage(red: 0.95, green: 0.95, blue: 0.95)
        let style = InPlaceTranslationStyleResolver.resolve(
            captureImage: image,
            captureRect: CGRect(x: 0, y: 0, width: 100, height: 100),
            sourceRect: CGRect(x: 10, y: 10, width: 40, height: 30),
            sourceLineRects: []
        )

        XCTAssertEqual(style.backgroundColor.alphaComponent, 1, accuracy: 0.001)
        XCTAssertGreaterThan(style.backgroundColor.relativeTestLuminance, 0.9)
    }

    func testInPlaceManualLoadingHasItsOwnIndicatorAndAutomaticLoadingUsesTheSourceScan() {
        XCTAssertFalse(InPlaceTranslationPresentationPolicy.shouldShowWindow(for: .loading, selectionMode: .cursorParagraph))
        XCTAssertTrue(InPlaceTranslationPresentationPolicy.shouldShowWindow(for: .loading, selectionMode: .manualRegion))
        for mode in DoubleTapSentenceTranslationMode.allCases {
            XCTAssertTrue(InPlaceTranslationPresentationPolicy.shouldShowWindow(for: .ready("Translated text"), selectionMode: mode))
            XCTAssertTrue(InPlaceTranslationPresentationPolicy.shouldShowWindow(for: .failed("Failed"), selectionMode: mode))
        }
    }

    func testImageTranslationLoadingAppearanceDoesNotDimOriginalImage() {
        XCTAssertEqual(InPlaceImageTranslationLoadingAppearance.backgroundOpacity, 0)
        XCTAssertLessThanOrEqual(InPlaceImageTranslationLoadingAppearance.beamHaloPeakOpacity, 0.38)
        XCTAssertLessThanOrEqual(InPlaceImageTranslationLoadingAppearance.beamCoreOpacity, 0.72)
    }

    func testImageTranslationLoadingScanBeamTravelsAcrossRegion() {
        let width: CGFloat = 240
        let start = InPlaceImageTranslationLoadingAppearance.beamCenterX(elapsed: 0, width: width)
        let middle = InPlaceImageTranslationLoadingAppearance.beamCenterX(
            elapsed: InPlaceImageTranslationLoadingAppearance.scanDuration,
            width: width
        )

        XCTAssertLessThan(start, 0)
        XCTAssertGreaterThan(middle, width)
    }
}

private func makeSolidImage(red: CGFloat, green: CGFloat, blue: CGFloat) -> CGImage {
    let width = 10
    let height = 10
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    for index in stride(from: 0, to: pixels.count, by: 4) {
        pixels[index] = UInt8(blue * 255)
        pixels[index + 1] = UInt8(green * 255)
        pixels[index + 2] = UInt8(red * 255)
        pixels[index + 3] = 255
    }
    let provider = CGDataProvider(data: Data(pixels) as CFData)!
    return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
}

private extension NSColor {
    var relativeTestLuminance: CGFloat {
        let color = usingColorSpace(.deviceRGB) ?? self
        return 0.2126 * color.redComponent + 0.7152 * color.greenComponent + 0.0722 * color.blueComponent
    }
}

@MainActor
final class SentenceTranslationResultTests: XCTestCase {
    private func pending(native: Bool = true) -> ParagraphOverlayContent {
        ParagraphOverlayContent(
            originalText: "The hotel will not charge you.",
            translationState: .loading,
            showsNativeTranslation: native,
            serviceResults: [.init(sourceType: .omlx, modelName: nil, state: .loading)],
            sourceLanguageIdentifier: "en",
            selectedTargetLanguageIdentifier: "zh-Hans"
        )
    }

    func testInPlaceWaitsForTheWholeSentenceAndIgnoresLateFragments() {
        var content = pending(native: false)
        XCTAssertEqual(content.applyInPlaceResult(.ready("酒店"), from: .omlx, isComplete: false), .loading)
        XCTAssertNil(content.primarySourceType)
        let complete = TranslationResultState.ready("酒店不会向您收费。")
        XCTAssertEqual(content.applyInPlaceResult(complete, from: .omlx, isComplete: true), complete)
        XCTAssertEqual(content.applyInPlaceResult(.ready("酒店"), from: .omlx, isComplete: false), complete)
    }

    func testInPlaceDisplaysTheFirstCompleteTranslationAcrossSources() {
        for first in [SentenceTranslationSource.SourceType.native, .omlx] {
            var content = pending()
            let second: SentenceTranslationSource.SourceType = first == .native ? .omlx : .native
            XCTAssertEqual(content.applyInPlaceResult(.ready("酒店"), from: .omlx, isComplete: false), .loading)
            XCTAssertEqual(content.applyInPlaceResult(.ready("First"), from: first, isComplete: true), .ready("First"))
            XCTAssertEqual(content.applyInPlaceResult(.ready("Second"), from: second, isComplete: true), .ready("First"))
        }
    }

    func testInPlaceCanRecoverAfterOneFailureAndStopsWhenEveryServiceFails() {
        var content = pending()
        XCTAssertEqual(content.applyInPlaceResult(.failed("Timeout"), from: .native, isComplete: true), .loading)
        XCTAssertEqual(content.applyInPlaceResult(.failed("Timeout"), from: .native, isComplete: true), .loading)
        var recovered = content
        XCTAssertEqual(recovered.applyInPlaceResult(.ready("Done"), from: .omlx, isComplete: true), .ready("Done"))
        XCTAssertEqual(content.applyInPlaceResult(.failed("Offline"), from: .omlx, isComplete: true), .failed("Offline"))
        XCTAssertTrue(content.requestedResults.allSatisfy(\.hasFailed))
        var single = pending(native: false)
        XCTAssertEqual(single.applyInPlaceResult(.failed("Offline"), from: .omlx, isComplete: true), .failed("Offline"))
        var blank = pending(native: false)
        if case .failed = blank.applyInPlaceResult(.ready("  "), from: .omlx, isComplete: true) {
            XCTAssertNil(blank.primarySourceType)
        } else {
            XCTFail("Whitespace is not a usable translation")
        }
    }

    func testFirstReadableSourceStaysSelectedUntilTheReaderSwitches() {
        var content = pending()
        func reading() -> ParagraphReadingSources {
            ParagraphReadingSources(content: content, priority: [.native, .omlx])
        }
        content.applyTranslationResult(.ready("酒店"), from: .omlx, isComplete: false)
        content.selectPrimaryTranslation(.native)
        XCTAssertEqual(reading().primary.readableText, "酒店")
        content.applyTranslationResult(.ready("系统译文"), from: .native, isComplete: true)
        XCTAssertEqual(reading().primary.sourceType, .omlx)
        XCTAssertEqual(reading().visibleResults(expanded: true).first?.sourceType, .omlx)
        content.applyTranslationResult(.ready("酒店不会向您收费。"), from: .omlx, isComplete: true)
        XCTAssertEqual(reading().primary.readableText, "酒店不会向您收费。")
        content.selectPrimaryTranslation(.native)
        XCTAssertEqual(reading().primary.readableText, "系统译文")
        XCTAssertEqual(reading().visibleResults(expanded: false).map(\.sourceType), [.native])
        content.applyTranslationResult(.ready("Late fragment"), from: .omlx, isComplete: false)
        XCTAssertEqual(reading().primary.sourceType, .native)
        XCTAssertEqual(content.replacementText(for: .omlx), "酒店不会向您收费。")
    }

    func testInterruptedStreamFallsBackOnlyToAnAlreadyRequestedResult() {
        var content = pending()
        content.applyTranslationResult(.ready("Partial"), from: .omlx, isComplete: false)
        content.applyTranslationResult(.ready("Alternative"), from: .native, isComplete: true)
        content.applyTranslationResult(.failed("Timed out"), from: .omlx, isComplete: true)
        XCTAssertEqual(content.primarySourceType, .native)
        XCTAssertNil(content.replacementText(for: .omlx))
        XCTAssertEqual(content.replacementText(for: .native), "Alternative")
    }

    func testReplacementRejectsPartialHiddenStaleAndEditedResults() {
        var content = pending()
        content.applyTranslationResult(.ready("Incomplete"), from: .omlx, isComplete: false)
        XCTAssertNil(content.replacementText(for: .omlx))
        content.applyTranslationResult(.ready("Completed"), from: .omlx, isComplete: true)
        XCTAssertEqual(content.replacementText(for: .omlx), "Completed")
        content.translationState = .ready("Stale")
        content.isRetranslating = true
        XCTAssertNil(content.replacementText(for: .native))
        content.showsNativeTranslation = false
        content.isRetranslating = false
        XCTAssertNil(content.replacementText(for: .native))
        content.isManualInputFallback = true
        XCTAssertNil(content.replacementText(for: .omlx))
    }

    func testComparisonWaitsForFinalUneditedSentence() {
        var content = pending(native: false)
        let available: [SentenceTranslationSource] = [
            .init(id: UUID(), type: .native, isEnabled: true),
            .init(id: UUID(), type: .bing, isEnabled: false),
            .init(id: UUID(), type: .omlx, isEnabled: true),
        ]
        XCTAssertEqual(content.unrequestedSources(in: available).map(\.type), [.native])
        content.isExpandingContext = true
        XCTAssertFalse(content.canRequestComparison)
        XCTAssertTrue(content.unrequestedSources(in: available).isEmpty)
        content.isExpandingContext = false
        content.isManualTextEntry = true
        XCTAssertFalse(content.canRequestComparison)
        content.isManualTextEntry = false
        content.sourceLanguageIdentifier = nil
        XCTAssertFalse(content.canRequestComparison)
    }

    func testManualLookupHandlesNoSourcesAndRejectsDuplicateOrStaleComparisonRequests() throws {
        let suite = "SentenceTranslationResultTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.continuousTranslation = false
        settings.learningEnabled = false
        settings.sentenceTranslationSources = []
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext)
        defer { model.dismissOverlay() }
        model.overlayState = .paragraphResult(ParagraphOverlayContent(
            originalText: "Same language",
            translationState: .ready("Old text"),
            sourceLanguageIdentifier: "en",
            selectedTargetLanguageIdentifier: "en"
        ))
        model.submitParagraphOriginalText()
        let id = try XCTUnwrap(model.activeLookupID)
        guard case .paragraphResult(let content) = model.overlayState,
              case .failed = content.translationState else { return XCTFail("Missing service should end loading") }
        XCTAssertNil(content.replacementText(for: .native))
        let system = SentenceTranslationSource(id: UUID(), type: .native, isEnabled: true)
        settings.sentenceTranslationSources = [system]
        let destination = settings.sentenceDestination(.native)
        XCTAssertFalse(model.requestSentenceComparison(system, destination: destination, lookupID: UUID()))
        XCTAssertFalse(model.requestSentenceComparison(system, destination: "Changed", lookupID: id))
        XCTAssertTrue(model.requestSentenceComparison(system, destination: destination, lookupID: id))
        XCTAssertFalse(model.requestSentenceComparison(system, destination: destination, lookupID: id))
    }
}
