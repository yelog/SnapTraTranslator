import ImageIO
import SwiftData
import SwiftUI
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

    @MainActor
    func testImageOutlineKeepsTheSourceAlignedAcrossDisplays() throws {
        let screen = CGRect(x: -1440, y: -270, width: 1440, height: 900)
        for rect in [
            CGRect(x: -920.5, y: 91, width: 391, height: 180.5),
            CGRect(x: -1440, y: 100, width: 12, height: 12),
            CGRect(x: -140, y: -270, width: 140, height: 24),
        ] {
            let layout = ImageTranslationOverlayLayout(sourceRect: rect, screenFrame: screen, visibleFrame: screen)
            XCTAssertTrue(screen.contains(layout.panelFrame))
            XCTAssertTrue(layout.panelFrame.contains(rect))
            XCTAssertEqual(layout.panelFrame.minX + layout.imageRect.minX, rect.minX)
            XCTAssertEqual(layout.panelFrame.maxY - layout.imageRect.maxY, rect.minY)
            XCTAssertEqual(layout.imageRect.size, rect.size)
            XCTAssertGreaterThan(layout.outlineRect.width, 0)
            XCTAssertGreaterThan(layout.outlineRect.height, 0)
            let center = try XCTUnwrap(layout.statusCenter)
            XCTAssertLessThan(center.y, layout.imageRect.minY)
        }
    }

    @MainActor
    func testImageStatusFlipsBelowOrYieldsToTheSelectedText() throws {
        let display = CGRect(x: 0, y: 0, width: 800, height: 600)
        let visible = CGRect(x: 0, y: 0, width: 800, height: 560)
        let rect = CGRect(x: 761, y: 515, width: 39, height: 20)
        let layout = ImageTranslationOverlayLayout(sourceRect: rect, screenFrame: display, visibleFrame: visible)
        let center = try XCTUnwrap(layout.statusCenter)
        XCTAssertGreaterThan(center.y, layout.imageRect.maxY)
        XCTAssertLessThanOrEqual(center.x + 60, layout.panelFrame.width)
        let full = ImageTranslationOverlayLayout(sourceRect: display, screenFrame: display, visibleFrame: visible)
        XCTAssertNil(full.statusCenter)
        XCTAssertEqual(full.panelFrame, display)
        XCTAssertTrue(display.contains(full.outlineRect))
    }

    @MainActor
    func testImageWindowTracksOnlyTheSourceAndNeverTakesClicks() throws {
        let controller = InPlaceImageTranslationWindowController()
        defer { controller.hide() }
        let window = try XCTUnwrap(controller.window)
        let screen = try XCTUnwrap(NSScreen.main)
        let rect = CGRect(x: screen.visibleFrame.midX - 140, y: screen.visibleFrame.midY, width: 280, height: 25)
        let layout = ImageTranslationOverlayLayout(
            sourceRect: rect, screenFrame: screen.frame, visibleFrame: screen.visibleFrame
        )
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: makeSolidImage(red: 0, green: 1, blue: 0))
            .representation(using: .png, properties: [:]))
        let states: [InPlaceImageTranslationState] = [.loading, .awaitingConfirmation, .loading, .ready(png), .text("译文")]
        for state in states {
            controller.show(content: .init(state: state, sourceRect: rect))
            XCTAssertEqual(controller.visibleFrame, rect)
            XCTAssertEqual(window.frame, layout.panelFrame)
            XCTAssertTrue(window.ignoresMouseEvents)
            XCTAssertTrue(CaptureExclusionRegistry.shared.snapshot().windowNumbers.contains(window.windowNumber))
        }
        controller.hide()
        XCTAssertNil(controller.visibleFrame)
    }

    @MainActor
    func testImageFrameKeepsTheInteriorClearAndStopsMovingWhenDone() throws {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let rect = CGRect(x: 150, y: 175, width: 320, height: 80)
        let layout = ImageTranslationOverlayLayout(sourceRect: rect, screenFrame: screen, visibleFrame: screen)
        func snapshot(loading: Bool, elapsed: TimeInterval, reduced: Bool = false) throws -> NSBitmapImageRep {
            let view = ImageTranslationFrame(layout: layout, isLoading: loading, elapsed: elapsed, reduceMotion: reduced)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        let ready = try snapshot(loading: false, elapsed: 0)
        let loading = try snapshot(loading: true, elapsed: 0.35)
        let still = try snapshot(loading: true, elapsed: 0.35, reduced: true)
        for frame in [ready, loading, still] {
            let center = CGPoint(x: layout.imageRect.midX, y: layout.imageRect.midY)
            let outline = layout.outlineRect
            func alpha(_ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
                try XCTUnwrap(frame.colorAt(x: Int(x * 2), y: Int(y * 2))).alphaComponent
            }
            XCTAssertEqual(try alpha(center.x, center.y), 0)
            XCTAssertGreaterThan(try alpha(center.x, outline.minY), 0.5)
            XCTAssertGreaterThan(try alpha(center.x, outline.maxY), 0.5)
            XCTAssertGreaterThan(try alpha(outline.minX, center.y), 0.5)
            XCTAssertGreaterThan(try alpha(outline.maxX, center.y), 0.5)
        }
        // Track the bright tip on the blue stroke, independent of status text rasterization.
        func highlightX(_ frame: NSBitmapImageRep) -> Int? {
            let y = Int(layout.outlineRect.minY * 2)
            return (0..<frame.pixelsWide).first { x in
                guard let color = frame.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return color.alphaComponent > 0.9 && color.redComponent > 0.85
            }
        }
        XCTAssertNil(highlightX(ready))
        XCTAssertNil(highlightX(still))
        let before = try XCTUnwrap(highlightX(loading))
        let after = try XCTUnwrap(highlightX(snapshot(loading: true, elapsed: 0.8)))
        XCTAssertGreaterThan(abs(before - after), 100)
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

final class LocalImageRendererTests: XCTestCase {
    private typealias Pixel = SIMD4<UInt8>
    private let white = Pixel(255, 255, 255, 255)
    private let black = Pixel(0, 0, 0, 255)
    private let upper = CGRect(x: 0.125, y: 0.625, width: 0.75, height: 0.25)
    private let lower = CGRect(x: 0.125, y: 0.125, width: 0.75, height: 0.25)

    private func image(
        space: CFString = CGColorSpace.sRGB,
        pixel: (Int, Int) -> Pixel
    ) throws -> CGImage {
        let context = try canvas(space)
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: Pixel.self)
        for y in 0..<96 {
            for x in 0..<192 {
                pixels[(95 - y) * 192 + x] = pixel(x, y)
            }
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func canvas(_ space: CFString) throws -> CGContext {
        try XCTUnwrap(CGContext(
            data: nil, width: 192, height: 96, bitsPerComponent: 8, bytesPerRow: 192 * 4,
            space: try XCTUnwrap(CGColorSpace(name: space)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
    }

    private func render(_ image: CGImage, lines: [CGRect], text: String) throws -> (Int, Int) -> Pixel {
        let data = try XCTUnwrap(LocalImageRenderer.render(
            image: image, blocks: [.init(lineRects: lines, translation: text)]
        ))
        return try decodedPixels(data, original: image)
    }

    private func decodedPixels(_ data: Data, original image: CGImage) throws -> (Int, Int) -> Pixel {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let result = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(result.width, image.width)
        XCTAssertEqual(result.height, image.height)
        let context = try canvas(try XCTUnwrap(image.colorSpace?.name))
        context.draw(result, in: CGRect(x: 0, y: 0, width: 192, height: 96))
        let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: Pixel.self)
        let pixels = Array(UnsafeBufferPointer(start: bytes, count: 192 * 96))
        return { x, y in pixels[(95 - y) * 192 + x] }
    }

    @MainActor
    func testOnlyTheMentionUsesAccentColorAndRejectedBlocksStayUntouched() async throws {
        let blue = Pixel(40, 150, 240, 255)
        let input = try image { x, y in
            guard (16..<32).contains(y % 48) else { return self.black }
            if (130..<140).contains(x) { return blue }
            if (145..<155).contains(x) { return self.white }
            return self.black
        }
        let region = try XCTUnwrap(ImageTranslationRegion(image: input, captureRect: .zero))
        let plan = LocalImageTranslation(region: region, lines: [
            .init(text: "See @t3 here.", boundingBox: upper),
            .init(text: "Open @id4", boundingBox: lower),
        ])
        guard case .image(let png) = try await plan.applying(["见@t3详情", "打开@x4"]) else {
            return XCTFail("The valid line should still render")
        }
        let pixel = try decodedPixels(png, original: input)
        let ink = (62..<82).flatMap { y in (24..<128).map { x in (x, pixel(x, y)) } }
        let accent = ink.compactMap { x, color in color.z > 180 && color.x < 80 ? x : nil }
        let first = try XCTUnwrap(accent.min())
        let last = try XCTUnwrap(accent.max())
        XCTAssertTrue(ink.contains { $0.0 < first && $0.1.x > 200 })
        XCTAssertTrue(ink.contains { $0.0 > last && $0.1.x > 200 })
        XCTAssertEqual(pixel(132, 72), black)
        XCTAssertEqual(pixel(132, 24), blue)
        XCTAssertEqual(pixel(148, 24), white)
    }

    func testReplacesOnlyUpperButtonLabelAndPreservesWideGamutBackground() throws {
        let blue = Pixel(20, 90, 210, 255)
        let input = try image(space: CGColorSpace.displayP3) { x, y in
            if y < 48 { return self.black }
            if y == 60 && (28..<40).contains(x) { return Pixel(27, 95, 212, 255) }
            return (28..<40).contains(x) && (64..<80).contains(y) ? self.white : blue
        }
        let color = try render(input, lines: [upper], text: "下载")
        XCTAssertEqual(color(32, 72), blue)
        XCTAssertTrue((70..<122).contains { color($0, 72).x > 160 })
        XCTAssertEqual(color(32, 24), black)
        XCTAssertEqual(color(180, 72), blue)
    }

    func testRestoresGradientAndWrapsWithinTheOriginalLineRects() throws {
        func background(_ x: Int, _ y: Int) -> Pixel { Pixel(UInt8(255 - x), UInt8(250 - y), 230, 255) }
        let input = try image { x, y in
            (152..<160).contains(x) && (16..<32).contains(y % 48) ? self.black : background(x, y)
        }
        let color = try render(input, lines: [upper, lower], text: "请调整字号并检查换行")
        for y in [24, 72] {
            XCTAssertTrue((24..<96).contains { color($0, y).z < 100 })
        }
        XCTAssertEqual(color(156, 24), background(156, 24))
        XCTAssertEqual(color(90, 48), background(90, 48))
    }

    func testTextFallbackUsesCapturedColorsAcrossThemesAndProfiles() throws {
        for profile in [CGColorSpace.displayP3, CGColorSpace.sRGB] {
            for (base, ink) in [
                (Pixel(34, 39, 45, 255), Pixel(171, 185, 197, 255)),
                (Pixel(245, 239, 221, 255), Pixel(38, 34, 29, 255)),
            ] {
                let input = try image(space: profile) { x, y in
                    if y < 2 { return self.black }
                    return (24..<72).contains(y) && x.isMultiple(of: 4) ? ink : base
                }
                let colors = try XCTUnwrap(LocalImageRenderer.textColors(in: input))
                for (color, pixel) in [(colors.background, base), (colors.foreground, ink)] {
                    XCTAssertEqual(color.colorSpace?.name, profile)
                    let components = try XCTUnwrap(color.components)
                    XCTAssertEqual(components.map { UInt8(($0 * 255).rounded()) }, [pixel.x, pixel.y, pixel.z, 255])
                }
            }
        }
    }

    func testLongTranslationReflowsIntoBlankSpaceBesideShortLastLine() throws {
        let background = Pixel(34, 39, 45, 255)
        let ink = Pixel(171, 185, 197, 255)
        let divider = Pixel(69, 76, 86, 255)
        let scale = CGAffineTransform(scaleX: 1.0 / 192, y: 1.0 / 96)
        let rows = [
            CGRect(x: 16, y: 64, width: 160, height: 20),
            CGRect(x: 16, y: 38, width: 152, height: 20),
            CGRect(x: 16, y: 12, width: 32, height: 20),
        ]
        func fixture(withIcon: Bool) throws -> CGImage {
            try image { x, y in
                if y == 88 { return divider }
                if withIcon, (80..<96).contains(x), (14..<30).contains(y) { return Pixel(230, 60, 45, 255) }
                // The final glyph touches the padded edge, with clean pixels just outside it.
                if (172...177).contains(x), (69...71).contains(y) { return ink }
                let point = CGPoint(x: x, y: y)
                let inText = rows.contains { $0.insetBy(dx: 4, dy: 4).contains(point) }
                return inText && x.isMultiple(of: 3) ? ink : background
            }
        }
        // The old three slots fit fewer than 40 W's even at the minimum font size.
        let block = LocalImageRenderer.Block(
            lineRects: rows.map { $0.applying(scale) },
            translation: String(repeating: "WWWW ", count: 14),
        )
        let input = try fixture(withIcon: false)
        let data = try XCTUnwrap(LocalImageRenderer.render(image: input, blocks: [block]))
        let pixel = try decodedPixels(data, original: input)
        for x in 0..<192 {
            XCTAssertEqual(pixel(x, 88), divider)
            XCTAssertEqual(pixel(x, 9), background)
        }
        let extensionPixels = (12..<32).flatMap { y in (48..<176).map { x in pixel(x, y) } }
        XCTAssertTrue(extensionPixels.contains(background))
        XCTAssertTrue(extensionPixels.contains { $0.z > 150 && $0.z > $0.x })

        // A reserved rectangle or an unrecognized icon makes the same space unsafe.
        let reserved = CGRect(x: 64, y: 12, width: 112, height: 20).applying(scale)
        XCTAssertNil(try LocalImageRenderer.render(image: input, blocks: [block], preserving: [reserved]))
        XCTAssertNil(try LocalImageRenderer.render(image: fixture(withIcon: true), blocks: [block]))
        let overflow = LocalImageRenderer.Block(lineRects: block.lineRects, translation: block.translation + block.translation)
        XCTAssertNil(try LocalImageRenderer.render(image: input, blocks: [overflow]))
    }

    @MainActor
    func testFragmentsAroundAnInlineSymbolTranslateTogetherWithoutRepaintingTheSymbol() async throws {
        let red = Pixel(240, 30, 20, 255)
        let input = try image { x, y in
            guard (64..<80).contains(y) else { return self.black }
            if (54..<71).contains(x) { return red }
            return (30..<45).contains(x) || (144..<159).contains(x) ? self.white : self.black
        }
        let region = try XCTUnwrap(ImageTranslationRegion(image: input, captureRect: .zero))
        // Detection order and x bounds vary slightly with the selected screenshot area.
        for prefix in ["the", "the •", "the V"] {
            let plan = LocalImageTranslation(region: region, lines: [
                .init(text: "of our strategy", boundingBox: CGRect(x: 0.34, y: 0.625, width: 0.535, height: 0.25)),
                .init(text: prefix, boundingBox: CGRect(x: 0.125, y: 0.625, width: 0.23, height: 0.24)),
            ])
            XCTAssertEqual(plan.texts, ["the of our strategy"])
            guard case .image(let png) = try await plan.applying(["战略核心"]) else {
                return XCTFail("Expected translated pixels around the symbol")
            }
            let pixel = try decodedPixels(png, original: input)
            for y in 64..<80 {
                XCTAssertTrue((54..<71).allSatisfy { pixel($0, y) == red })
            }
            XCTAssertEqual(pixel(32, 72), black)
            XCTAssertTrue((74..<120).contains { pixel($0, 72).x > 160 })
        }
        let plain = try image { _, _ in self.white }
        let textOnly = try XCTUnwrap(ImageTranslationRegion(image: plain, captureRect: .zero))
        let letters = LocalImageTranslation(region: textOnly, lines: [
            .init(text: "Plan A", boundingBox: CGRect(x: 0.125, y: 0.625, width: 0.23, height: 0.24)),
            .init(text: "is ready", boundingBox: CGRect(x: 0.38, y: 0.625, width: 0.475, height: 0.25)),
        ])
        XCTAssertEqual(letters.texts, ["Plan A is ready"])
    }

    func testFailedBlocksLeaveEveryOriginalPixelWhileAnotherBlockRenders() throws {
        func original(_ x: Int, _ y: Int) -> Pixel {
            guard (16..<32).contains(y % 48) else { return white }
            // A colored icon cuts through the right edge of the second line on the left.
            if y < 48, (73..<91).contains(x) { return Pixel(220, 20, 20, 255) }
            return (60..<70).contains(x % 96) ? black : white
        }
        let input = try image(pixel: original)
        let left = CGRect(x: 0.0625, y: upper.minY, width: 0.375, height: upper.height)
        let right = left.offsetBy(dx: 0.5, dy: 0)
        let multiline = LocalImageRenderer.Block(
            lineRects: [left, left.offsetBy(dx: 0, dy: -0.5)], translation: "第一行和第二行"
        )
        let valid = LocalImageRenderer.Block(lineRects: [right], translation: "OK")
        let overflow = LocalImageRenderer.Block(
            lineRects: [right.offsetBy(dx: 0, dy: -0.5)], translation: String(repeating: "W", count: 120)
        )
        XCTAssertNil(try LocalImageRenderer.render(image: input, blocks: [multiline, overflow]))
        let data = try XCTUnwrap(LocalImageRenderer.render(image: input, blocks: [multiline, valid, overflow]))
        let pixel = try decodedPixels(data, original: input)
        for y in 0..<96 {
            for x in 0..<192 where x < 96 || y < 48 {
                guard pixel(x, y) == original(x, y) else {
                    return XCTFail("A failed block changed pixel (\(x), \(y))")
                }
            }
        }
        XCTAssertEqual(pixel(160, 72), white)
        XCTAssertTrue((108..<150).contains { pixel($0, 72).x < 100 })
    }

    func testConflictingAndInvalidBlocksDoNotPreventAnIndependentTranslation() throws {
        let input = try image { x, y in
            (140..<150).contains(x) && (16..<32).contains(y % 48) ? self.black : self.white
        }
        let rejected: [LocalImageRenderer.Block] = [
            .init(lineRects: [upper], translation: "A"),
            .init(lineRects: [upper], translation: "B"),
            .init(lineRects: [.zero], translation: "C"),
            .init(lineRects: [CGRect(x: 1, y: 1, width: 0.2, height: 0.2)], translation: "D"),
        ]
        XCTAssertNil(try LocalImageRenderer.render(image: input, blocks: rejected))
        let blocks = rejected + [.init(lineRects: [lower], translation: "OK")]
        let data = try XCTUnwrap(LocalImageRenderer.render(image: input, blocks: blocks))
        let pixel = try decodedPixels(data, original: input)
        XCTAssertEqual(pixel(145, 72), black)
        XCTAssertTrue((24..<96).allSatisfy { pixel($0, 72) == white })
        XCTAssertEqual(pixel(145, 24), white)
        XCTAssertTrue((24..<96).contains { pixel($0, 24).x < 100 })
    }

    func testSlightlyOverlappingLineBoxesCanShareBlankSpace() throws {
        let input = try image { x, y in
            (140..<150).contains(x) && ((65..<79).contains(y) || (44..<58).contains(y)) ? self.black : self.white
        }
        let next = upper.offsetBy(dx: 0, dy: -21.0 / 96) // 24 px rows overlap by 3 px.
        let data = try XCTUnwrap(LocalImageRenderer.render(image: input, blocks: [
            .init(lineRects: [upper], translation: "OK"),
            .init(lineRects: [next], translation: "OK"),
        ]))
        let pixel = try decodedPixels(data, original: input)
        for y in [51, 72] {
            XCTAssertEqual(pixel(145, y), white)
            XCTAssertTrue((24..<96).contains { pixel($0, y).x < 100 })
        }
        XCTAssertTrue((24..<168).allSatisfy { pixel($0, 61) == white })
    }

    @MainActor
    func testCancellationDoesNotReturnAPartialImageOrTextFallback() async throws {
        let input = try image { x, y in (60..<70).contains(x) && (64..<80).contains(y) ? self.black : self.white }
        let block = LocalImageRenderer.Block(lineRects: [upper], translation: "OK")
        let task = Task { @MainActor in try LocalImageRenderer.render(image: input, blocks: [block]) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancellation should propagate to the caller")
        } catch is CancellationError {}
    }

    func testRejectsClippingAndUsesOnlyTheTextRowOnTexture() throws {
        let input = try image { x, y in (60..<70).contains(x) && (64..<80).contains(y) ? self.black : self.white }
        for text in [" ", String(repeating: "W", count: 120)] {
            XCTAssertNil(try LocalImageRenderer.render(image: input, blocks: [.init(lineRects: [upper], translation: text)]))
        }
        let texture = try image { x, y in (x + y).isMultiple(of: 2) ? self.black : self.white }
        let pixel = try render(texture, lines: [upper], text: "OK")
        XCTAssertEqual(pixel(150, 71), pixel(150, 72))
        XCTAssertTrue((24..<80).contains { pixel($0, 72) != pixel(150, 72) })
        XCTAssertEqual(pixel(150, 59), white)
        XCTAssertEqual(pixel(150, 58), black)
        XCTAssertEqual(pixel(23, 72), white)

        let textureColor = Pixel(60, 135, 240, 255)
        let colorful = try image { x, y in
            (x + y).isMultiple(of: 2) ? textureColor : Pixel(225, 116, 50, 255)
        }
        let coloredPixel = try render(colorful, lines: [upper], text: "OK")
        XCTAssertEqual(coloredPixel(150, 71), coloredPixel(150, 72))
        XCTAssertEqual(coloredPixel(150, 58), textureColor)
    }

    @MainActor
    func testIdenticalTranslationsLeaveTheOriginalInPlace() async throws {
        let input = try image { _, _ in self.white }
        let region = try XCTUnwrap(ImageTranslationRegion(image: input, captureRect: .zero))
        let plan = LocalImageTranslation(region: region, lines: [.init(text: "SnapTra", boundingBox: upper)])
        guard case .unchanged = try await plan.applying(["SnapTra"]) else {
            return XCTFail("Unchanged text should not replace the source image")
        }
    }

    func testTightlyCroppedTextCanUseItsOwnBackgroundWithoutLeavingDescenders() throws {
        let input = try image { x, y in
            (144..<152).contains(x) && y < 22 ? self.white : self.black
        }
        let row = CGRect(x: 0, y: 2.0 / 96, width: 1, height: 20.0 / 96)
        let pixel = try render(input, lines: [row], text: "译文")
        XCTAssertTrue((0..<22).allSatisfy { pixel(148, $0) == black })
        XCTAssertTrue((0..<60).contains { pixel($0, 12).x > 160 })
    }

    @MainActor
    func testBylineWithUnreadableDotAndActionWithIconsKeepTheirOwnPixels() async throws {
        let blue = Pixel(48, 155, 250, 255)
        let input = try image { x, y in
            guard (64..<80).contains(y) else {
                return (16..<32).contains(y) && (150..<160).contains(x) ? self.white : self.black
            }
            if (108..<153).contains(x), !x.isMultiple(of: 3) { return blue }
            if (5..<22).contains(x) || (162..<180).contains(x) { return self.white }
            return (30..<98).contains(x) && x.isMultiple(of: 4) ? self.white : self.black
        }
        let region = try XCTUnwrap(ImageTranslationRegion(image: input, captureRect: .zero))
        let raw = "© Translated from Korean Show original fo"
        let ranges = [5..<22, 28..<63, 65..<78, 81..<100, 108..<126, 128..<153, 162..<180]
        let tokens = raw.split(separator: " ")
        let box = CGRect(x: 0, y: upper.minY, width: 1, height: upper.height)
        let labels = try XCTUnwrap(ImageTranslationLabels.split(raw, in: box, image: input) { range in
            guard let index = tokens.firstIndex(where: { $0.startIndex == range.lowerBound }) else { return nil }
            let span = ranges[index]
            return CGRect(x: CGFloat(span.lowerBound) / 192, y: box.minY,
                          width: CGFloat(span.count) / 192, height: box.height)
        })
        let sentence = "Thank you for letting me know!"
        for header in ["@Diony_zip \u{FFFE} 3h", "@ Diony zip • 3h", "Name • @Diony_zip 3h", "@Diony_zip \u{FFFE} Зh"] {
            let plan = LocalImageTranslation(region: region, lines: [
                .init(text: header, boundingBox: CGRect(x: 0, y: 0.91, width: 0.8, height: 0.08)),
            ] + labels + [.init(text: sentence, boundingBox: lower)])
            XCTAssertEqual(plan.texts, ["Translated from Korean", "Show original", sentence])
            guard case .image(let data) = try await plan.applying(["韩语", "原文", "谢谢！"]) else {
                return XCTFail("Expected an image with three translated regions")
            }
            let pixel = try decodedPixels(data, original: input)
            XCTAssertEqual(pixel(15, 72), white)
            XCTAssertEqual(pixel(170, 72), white)
            XCTAssertEqual(pixel(96, 72), black)
            XCTAssertTrue((108..<150).contains { pixel($0, 72).z > 160 && pixel($0, 72).x < 100 })
            XCTAssertEqual(pixel(155, 24), black)
            XCTAssertTrue((24..<96).contains { pixel($0, 24).x > 160 })
        }
    }
}
