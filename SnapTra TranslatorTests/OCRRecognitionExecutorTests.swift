import CoreGraphics
import CoreText
import Vision
import XCTest
@testable import SnapTra_Translator

@MainActor
final class OCRRecognitionExecutorTests: XCTestCase {
    func testCancelledAccurateCallIgnoringCancellationDoesNotBlockNextLookup() async throws {
        let started = expectation(description: "Accurate recognizer is stalled")
        let nextFinished = expectation(description: "Next lookup finishes before stalled call returns")
        let release = DispatchSemaphore(value: 0)
        let stub = OCRRecognizerStub { call, _, _, _ in
            if call == 1 {
                started.fulfill()
                _ = release.wait(timeout: .now() + 3)
            }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        let first = Task { try await executor.recognize(in: image, language: "en") }
        await fulfillment(of: [started], timeout: 2)
        first.cancel()
        let next = Task {
            defer { nextFinished.fulfill() }
            return try await executor.recognize(in: image, language: "en")
        }
        await fulfillment(of: [nextFinished], timeout: 0.5)
        release.signal()
        _ = try? await first.value
        _ = try await next.value
        XCTAssertEqual(stub.modes, [.accurate, .fast])
    }

    func testEngineFailureFallsBackAndCooldownSkipsAccurateUntilRecovery() async throws {
        let stub = OCRRecognizerStub { call, _, mode, _ in
            if call == 1 && mode == .accurate { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        _ = try await executor.recognize(in: image, language: "en")
        _ = try await executor.recognize(in: image, language: "en")
        stub.advance(by: 59)
        _ = try await executor.recognize(in: image, language: "en")
        stub.advance(by: 1)
        _ = try await executor.recognize(in: image, language: "en")
        _ = try await executor.recognize(in: image, language: "en")
        XCTAssertEqual(stub.modes, [.accurate, .fast, .fast, .fast, .accurate, .accurate])
    }

    func testFailedRecoveryProbeReentersCooldown() async throws {
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        _ = try await executor.recognize(in: image, language: "en-US")
        stub.advance(by: 60)
        _ = try await executor.recognize(in: image, language: "en-US")
        _ = try await executor.recognize(in: image, language: "en-US")
        XCTAssertEqual(stub.modes, [.accurate, .fast, .accurate, .fast, .fast])
    }

    func testCooldownDoesNotAffectAnotherLanguage() async throws {
        let stub = OCRRecognizerStub { _, language, mode, _ in
            if language == "en" && mode == .accurate { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        _ = try await executor.recognize(in: image, language: "en")
        _ = try await executor.recognize(in: image, language: "fr")
        XCTAssertEqual(stub.modes, [.accurate, .fast, .accurate])
    }

    func testCursorParagraphStillTriesAccurateDuringWordCooldown() async throws {
        let stub = OCRRecognizerStub { call, _, _, _ in
            if call == 1 { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let service = OCRService(recognitionExecutor: executor)
        let image = try makeImage()

        _ = try await executor.recognize(in: image, language: "en")
        _ = try await service.recognizeCursorParagraph(in: image, language: "en", normalizedPoint: .zero) { nil }
        _ = try await executor.recognize(in: image, language: "en")

        XCTAssertEqual(stub.modes, [.accurate, .fast, .accurate, .fast])
    }

    func testCursorParagraphFastFallbackDoesNotStartWordCooldown() async throws {
        let stub = OCRRecognizerStub { call, _, _, _ in
            if call == 1 { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let service = OCRService(recognitionExecutor: executor)
        let image = try makeImage()

        _ = try await service.recognizeCursorParagraph(in: image, language: "en", normalizedPoint: .zero) { nil }
        _ = try await executor.recognize(in: image, language: "en")

        XCTAssertEqual(stub.modes, [.accurate, .fast, .accurate])
    }

    func testCursorParagraphUsesHoveredTextWhenAccurateOCRFindsNoMatchingLine() async throws {
        let stub = OCRRecognizerStub { _, _, _, _ in [] }
        let service = OCRService(recognitionExecutor: stub.executor())
        let bounds = CGRect(x: 0.10, y: 0.56, width: 0.33, height: 0.04)
        let fallback = RecognizedTextFallback(
            text: "这篇帖子有多少个赞？",
            boundingBox: bounds,
            imageParagraph: nil
        )

        let selection = try await service.recognizeCursorParagraph(
            in: makeImage(),
            language: "en",
            normalizedPoint: CGPoint(x: bounds.midX, y: bounds.midY)
        ) { fallback }

        guard case .hoveredText(let result) = selection else {
            return XCTFail("Expected the hovered text when accurate OCR finds no line at the cursor")
        }
        XCTAssertEqual(result, fallback)
        XCTAssertNil(result.imageParagraph)
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testCursorParagraphUsesHoveredTextBeforeStartingFastOCR() async throws {
        let stub = OCRRecognizerStub { _, _, _, _ in throw Self.engineFailure }
        let service = OCRService(recognitionExecutor: stub.executor())
        let bounds = CGRect(x: 0.10, y: 0.56, width: 0.33, height: 0.04)
        let paragraph = RecognizedParagraph(
            text: "这篇帖子有多少个赞？",
            lines: [.init(text: "这篇帖子有多少个赞？", boundingBox: bounds)],
            boundingBox: bounds
        )
        let fallback = RecognizedTextFallback(
            text: paragraph.text,
            boundingBox: bounds,
            imageParagraph: paragraph
        )

        let selection = try await service.recognizeCursorParagraph(
            in: makeImage(),
            language: "en",
            normalizedPoint: CGPoint(x: bounds.midX, y: bounds.midY)
        ) { fallback }

        guard case .hoveredText(let result) = selection else {
            return XCTFail("Expected the text at the cursor when Vision is unavailable")
        }
        XCTAssertEqual(result, fallback)
        XCTAssertEqual(result.imageParagraph, paragraph)
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testCursorParagraphUsesAccessibilityTextWhenAccurateLaneIsBusy() async throws {
        let started = expectation(description: "Accurate worker started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate {
                started.fulfill()
                _ = release.wait(timeout: .now() + 3)
            }
            return []
        }
        let executor = stub.executor(accurateTimeout: 10)
        let image = try makeImage()
        let stalled = Task {
            try await executor.recognize(in: image, language: "en", mode: .accurate)
        }
        await fulfillment(of: [started], timeout: 2)

        let fallback = RecognizedTextFallback(
            text: "btw for all these cli type things",
            boundingBox: CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10),
            imageParagraph: nil
        )
        let service = OCRService(recognitionExecutor: executor)
        let selection = try await service.recognizeCursorParagraph(
            in: image,
            language: "en",
            normalizedPoint: CGPoint(x: 0.20, y: 0.45)
        ) { fallback }

        guard case .hoveredText(let result) = selection else {
            return XCTFail("Expected accessibility text while accurate OCR is occupied")
        }
        XCTAssertEqual(result, fallback)
        XCTAssertEqual(stub.modes, [.accurate])
        release.signal()
        _ = try? await stalled.value
    }

    func testCursorParagraphReportsBusyWhenBothChannelsAreOccupiedAndAccessibilityIsUnavailable() async throws {
        let started = expectation(description: "Both OCR channels started")
        started.expectedFulfillmentCount = 2
        let release = DispatchSemaphore(value: 0)
        defer {
            release.signal()
            release.signal()
        }
        let stub = OCRRecognizerStub { _, _, _, _ in
            started.fulfill()
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        let executor = stub.executor(accurateTimeout: 10, fastTimeout: 10)
        let image = try makeImage()
        let accurate = Task {
            try await executor.recognize(in: image, language: "en", mode: .accurate)
        }
        let fast = Task {
            try await executor.recognize(in: image, language: "en", mode: .fast)
        }
        await fulfillment(of: [started], timeout: 2)

        do {
            _ = try await OCRService(recognitionExecutor: executor).recognizeCursorParagraph(
                in: image,
                language: "en",
                normalizedPoint: .zero
            ) { nil }
            XCTFail("Expected both OCR channels to report busy")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .busy(.fast))
        }
        XCTAssertEqual(stub.modes.filter { $0 == .accurate }.count, 1)
        XCTAssertEqual(stub.modes.filter { $0 == .fast }.count, 1)
        release.signal()
        release.signal()
        _ = try? await accurate.value
        _ = try? await fast.value
    }

    func testCursorParagraphReportsTimeoutAfterAccessibilityIsUnavailable() async throws {
        let release = DispatchSemaphore(value: 0)
        defer {
            release.signal()
            release.signal()
        }
        let stub = OCRRecognizerStub { _, _, _, _ in
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        let executor = stub.executor(accurateTimeout: 0.05, fastTimeout: 0.05)

        do {
            _ = try await OCRService(recognitionExecutor: executor).recognizeCursorParagraph(
                in: makeImage(),
                language: "en",
                normalizedPoint: .zero
            ) { nil }
            XCTFail("Expected the fast OCR timeout")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .timedOut(.fast))
        }
        XCTAssertEqual(stub.modes, [.accurate, .fast])
    }

    func testUnsupportedSourceNeverFallsBackToEnglish() async throws {
        for language in ["zh-Hans", "zh-Hant", "ja", "ko"] {
            let stub = OCRRecognizerStub { _, _, _, _ in throw Self.engineFailure }
            do {
                _ = try await stub.executor().recognize(in: makeImage(), language: language)
                XCTFail("Expected engine failure for \(language)")
            } catch {
                XCTAssertEqual((error as NSError).domain, Self.engineFailure.domain)
            }
            XCTAssertEqual(stub.modes, [.accurate])
        }
    }

    func testLanguageRegionCanUseSupportedFastLanguage() async throws {
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { throw Self.engineFailure }
            return []
        }
        _ = try await stub.executor().recognize(in: makeImage(), language: "en-GB")
        XCTAssertEqual(stub.modes, [.accurate, .fast])
    }

    func testEmptyAccurateResultDoesNotTriggerFallback() async throws {
        let stub = OCRRecognizerStub { _, _, _, _ in [] }
        _ = try await stub.executor().recognize(in: makeImage(), language: "en")
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testUnrelatedAndCancellationErrorsDoNotTriggerFallback() async throws {
        let errors: [Error] = [
            NSError(domain: VNErrorDomain, code: VNErrorCode.invalidImage.rawValue),
            NSError(domain: VNErrorDomain, code: VNErrorCode.requestCancelled.rawValue),
            CancellationError(),
        ]
        for expected in errors {
            let stub = OCRRecognizerStub { _, _, _, _ in throw expected }
            do {
                _ = try await stub.executor().recognize(in: makeImage(), language: "en")
                XCTFail("Expected error")
            } catch {
                XCTAssertEqual(stub.modes, [.accurate])
            }
        }
    }

    func testFailedFallbackDoesNotActivateCooldown() async throws {
        let stub = OCRRecognizerStub { _, _, _, _ in throw Self.engineFailure }
        let executor = stub.executor()
        for _ in 0..<2 {
            do {
                _ = try await executor.recognize(in: makeImage(), language: "en")
                XCTFail("Expected error")
            } catch {}
        }
        XCTAssertEqual(stub.modes, [.accurate, .fast, .accurate, .fast])
    }

    func testCancellationBetweenAccurateFailureAndFallbackStopsRetry() async throws {
        let stub = OCRRecognizerStub { _, _, _, cancellation in
            cancellation.cancel()
            throw Self.engineFailure
        }
        do {
            _ = try await stub.executor().recognize(in: makeImage(), language: "en")
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testActiveCancellationReachesVisionRequestAndSuppressesSuccess() async throws {
        let started = expectation(description: "Vision started")
        let release = DispatchSemaphore(value: 0)
        let request = OCRCancellationSpyRequest()
        let stub = OCRRecognizerStub { _, _, _, cancellation in
            try cancellation.register(request)
            defer { cancellation.unregister() }
            started.fulfill()
            guard release.wait(timeout: .now() + 3) == .success else { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        let task = Task { try await executor.recognize(in: image, language: "en") }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        XCTAssertTrue(request.wasCancelled)
        release.signal()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation rather than stale success")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testAccurateTimeoutFallsBackWithoutWaitingForPhysicalCallToExit() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { _ = release.wait(timeout: .now() + 3) }
            return []
        }
        let executor = stub.executor(accurateTimeout: 0.05)
        _ = try await executor.recognize(in: makeImage(), language: "en")
        XCTAssertEqual(stub.modes, [.accurate, .fast])
        XCTAssertEqual(stub.maximumConcurrentAttempts, 2)
    }

    func testStalledAccurateLaneCannotAccumulateWorkersAfterCooldown() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { _ = release.wait(timeout: .now() + 3) }
            return []
        }
        let executor = stub.executor(accurateTimeout: 0.05)
        let image = try makeImage()
        for _ in 0..<10 {
            _ = try await executor.recognize(in: image, language: "en")
            stub.advance(by: 60)
        }
        XCTAssertEqual(stub.modes.filter { $0 == .accurate }.count, 1)
        XCTAssertEqual(stub.modes.filter { $0 == .fast }.count, 10)
        XCTAssertEqual(stub.maximumConcurrentAttempts, 2)
    }

    func testUnsupportedLanguageTimesOutWithoutEnglishFallback() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, _, _ in
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        do {
            _ = try await stub.executor(accurateTimeout: 0.05).recognize(in: makeImage(), language: "zh-Hans")
            XCTFail("Expected accurate timeout")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .timedOut(.accurate))
        }
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testBothStalledEnginesStayBoundedAndFailPromptly() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal(); release.signal() }
        let stub = OCRRecognizerStub { _, _, _, _ in
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        let executor = stub.executor(accurateTimeout: 0.05, fastTimeout: 0.05)
        let image = try makeImage()
        do {
            _ = try await executor.recognize(in: image, language: "en")
            XCTFail("Expected fast timeout")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .timedOut(.fast))
        }
        for _ in 0..<10 {
            do {
                _ = try await executor.recognize(in: image, language: "en")
                XCTFail("Expected busy fast lane")
            } catch {
                XCTAssertEqual(error as? OCRExecutionError, .busy(.fast))
            }
        }
        XCTAssertEqual(stub.modes, [.accurate, .fast])
        XCTAssertEqual(stub.maximumConcurrentAttempts, 2)
    }

    func testCancellationFinishesBeforeUncooperativeRecognizerReturns() async throws {
        let started = expectation(description: "Recognizer started")
        let cancelled = expectation(description: "Cancellation delivered without waiting for Vision")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, _, _ in
            started.fulfill()
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        let task = Task {
            do {
                _ = try await executor.recognize(in: image, language: "en")
                XCTFail("Expected cancellation")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
            cancelled.fulfill()
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        await fulfillment(of: [cancelled], timeout: 0.5)
        await task.value
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testLanguageCapabilityQueryIsCoveredByFastTimeout() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let executor = OCRRecognitionExecutor(
            fastTimeout: 0.05,
            fastLanguages: {
                _ = release.wait(timeout: .now() + 3)
                return ["en-US"]
            },
            recognizer: { _, _, _, _ in throw Self.engineFailure }
        )
        do {
            _ = try await executor.recognize(in: makeImage(), language: "en")
            XCTFail("Expected metadata query timeout")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .timedOut(.fast))
        }
    }

    func testEngineClassifierHandlesWrappedFailureAndRejectsWrappedCancellation() {
        XCTAssertTrue(OCRRecognitionExecutor.isEngineFailure(NSError(
            domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: Self.engineFailure]
        )))
        XCTAssertFalse(OCRRecognitionExecutor.isEngineFailure(NSError(
            domain: VNErrorDomain, code: VNErrorCode.operationFailed.rawValue,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: VNErrorDomain, code: VNErrorCode.requestCancelled.rawValue)]
        )))
    }

    nonisolated private static var engineFailure: NSError {
        NSError(domain: "TextRecognition.CRImageReaderError", code: 1)
    }

    private func makeImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }
}

@MainActor
final class WordReadingContextTests: XCTestCase {
    private let capture = CGRect(x: -900, y: 120, width: 1000, height: 200)
    private let location = CGRect(x: -400, y: 220, width: 50, height: 16)

    private func line(_ text: String, y: CGFloat = 0.5, x: CGFloat = 0.05, width: CGFloat = 0.8) -> RecognizedTextLine {
        RecognizedTextLine(text: text, boundingBox: CGRect(x: x, y: y, width: width, height: 0.08))
    }

    private func hit(_ word: String, in row: RecognizedTextLine, x: CGFloat = 0.5) -> RecognizedWord {
        RecognizedWord(
            text: word, boundingBox: CGRect(x: x, y: row.boundingBox.minY, width: 0.05, height: 0.08),
            contextText: row.text, contextRange: (row.text as NSString).range(of: word, options: .backwards),
            contextBounds: row.boundingBox
        )
    }

    func testExpansionRestoresUnpunctuatedListItemWithoutIncludingNextBullet() throws {
        let fragment = "all machines: text, pictures and speech, with llama.cpp b11960 in the LU"
        let previous = try XCTUnwrap(WordReadingContext(
            word: "speech", line: fragment, token: (fragment as NSString).range(of: "speech"),
            wordRect: location, leadingClipped: true, trailingClipped: true
        ))
        XCTAssertTrue(previous.isLeadingTruncated && previous.isTrailingTruncated)
        XCTAssertTrue(previous.needsExpansion)
        let item = line("• Liquid LFM3 for sm" + fragment + " Engine")
        let other = line("• Group chat with speech", y: 0.38)
        let context = try XCTUnwrap(WordReadingContext.expanded(
            word: "speech", previous: previous, lines: [other, item],
            words: [hit("speech", in: other), hit("speech", in: item)], captureRect: capture
        ))
        XCTAssertEqual(context.text, item.text)
        XCTAssertEqual((context.text as NSString).substring(with: context.hit), "speech")
        XCTAssertEqual(context.wordRect, location)
        let source = try XCTUnwrap(context.sourceRect)
        XCTAssertEqual(source.origin, CGPoint(x: -850, y: 220))
        XCTAssertEqual(source.width, 800, accuracy: 0.01)
        XCTAssertEqual(source.height, 16, accuracy: 0.01)
        XCTAssertFalse(context.isFragment || context.needsExpansion)
        XCTAssertFalse(context.isLeadingTruncated || context.isTrailingTruncated)
    }

    func testExpansionJoinsStaggeredRowIncludingDetachedBulletButStopsAtColumnGap() throws {
        let right = line("and speech", y: 0.5025, x: 0.33, width: 0.23)
        let token = hit("speech", in: right)
        let previous = try XCTUnwrap(WordReadingContext(
            word: token.text, line: right.text, token: token.contextRange, wordRect: location
        ))
        let context = try XCTUnwrap(WordReadingContext.expanded(
            word: token.text, previous: previous, lines: [
                right, line("Other column", x: 0.58, width: 0.25),
                line("•", x: 0.05, width: 0.01), line("Text, pictures", x: 0.07, width: 0.25),
                line("• Next item", y: 0.38),
            ], words: [token], captureRect: capture
        ))
        XCTAssertEqual(context.text, "• Text, pictures and speech")
        XCTAssertFalse(context.isFragment)
    }

    func testInitialListItemCanBeCompleteButStillCheckForWrappedLines() throws {
        let item = line("1.   New speech synthesis")
        let continuation = line("for small devices", y: 0.38, x: 0.08, width: 0.3)
        let token = hit("speech", in: item)
        let previous = try XCTUnwrap(WordReadingContext(
            word: token.text, line: item.text, token: token.contextRange, wordRect: location
        ))
        XCTAssertFalse(previous.isFragment)
        XCTAssertTrue(previous.needsExpansion)
        let context = try XCTUnwrap(WordReadingContext.expanded(
            word: token.text, previous: previous, lines: [item, continuation, line("2. More updates", y: 0.26)],
            words: [token], captureRect: capture
        ))
        XCTAssertEqual(context.text, "1. New speech synthesis for small devices")
        XCTAssertFalse(context.isFragment || context.needsExpansion)

        let clipped = [item, continuation, line("and more", y: 0.26, x: 0.08),
                       line("updates to", y: 0.14, x: 0.08), line("existing", y: 0.02, x: 0.08)]
        XCTAssertNil(WordReadingContext.expanded(
            word: token.text, previous: previous, lines: clipped, words: [token], captureRect: capture
        ))
    }

    func testWrappedSentenceUsesHitOccurrenceAndExcludesOtherColumn() throws {
        let row = line("No charge. Please charge", width: 0.52)
        let selected = hit("charge", in: row)
        let previous = try XCTUnwrap(WordReadingContext(
            word: selected.text, line: row.text, token: selected.contextRange,
            wordRect: location, leadingClipped: true, trailingClipped: true
        ))
        XCTAssertFalse(previous.isLeadingTruncated)
        XCTAssertTrue(previous.isTrailingTruncated)
        let context = try XCTUnwrap(WordReadingContext.expanded(
            word: selected.text, previous: previous, lines: [
                line("Sidebar text", x: 0.68, width: 0.25), row,
                line("the battery. Wait here.", y: 0.38, width: 0.5),
            ], words: [selected], captureRect: capture
        ))
        XCTAssertEqual(context.text, "Please charge the battery.")
        XCTAssertEqual(context.hit, NSRange(location: 7, length: 6))
    }

    func testExpansionRejectsMovedWordChangedSurroundingsAndClippedResult() throws {
        let row = line("Please charge the battery.")
        let previous = try XCTUnwrap(WordReadingContext(
            word: "charge", line: row.text, token: hit("charge", in: row).contextRange,
            wordRect: location, trailingClipped: true
        ))
        let changed = line("We charge a service fee.")
        let clipped = line(row.text, width: 0.95)
        for (candidate, word) in [
            (row, hit("charge", in: row, x: 0.23)),
            (changed, hit("charge", in: changed)),
            (clipped, hit("charge", in: clipped)),
        ] {
            XCTAssertNil(WordReadingContext.expanded(
                word: word.text, previous: previous, lines: [candidate], words: [word], captureRect: capture
            ))
        }
    }

    func testExpansionLimitsAlignedTableRowsToTheOriginalCell() throws {
        let cell = line("Spoken speech", x: 0.4, width: 0.16)
        let selected = hit("speech", in: cell)
        let previous = try XCTUnwrap(WordReadingContext(
            word: selected.text, line: cell.text, token: selected.contextRange, wordRect: location
        ))
        let context = try XCTUnwrap(WordReadingContext.expanded(
            word: selected.text, previous: previous, lines: [
                cell, line("Enabled", x: 0.6, width: 0.12),
                line("Other text", y: 0.38, x: 0.4, width: 0.14),
                line("Disabled", y: 0.38, x: 0.6, width: 0.13),
            ], words: [selected], captureRect: capture
        ))
        XCTAssertEqual(context.text, cell.text)
        XCTAssertFalse(context.isFragment)
    }

    func testReviewKeepsEditedTextAndOnlyHighlightsAnUnambiguousToken() throws {
        let text = "🔋 recharge now. please charge the battery"
        let reviewed = try XCTUnwrap(WordReadingContext.reviewed(
            word: "charge", text: text, previous: nil, sourceRect: capture
        ))
        XCTAssertEqual(reviewed.text, text)
        XCTAssertEqual(reviewed.hit, (text as NSString).range(of: "charge", options: .backwards))
        XCTAssertFalse(reviewed.isFragment || reviewed.needsExpansion)
        let repeated = "No charge. " + text
        let resolved = try XCTUnwrap(WordReadingContext.reviewed(
            word: "charge", text: repeated, previous: reviewed, sourceRect: nil
        ))
        XCTAssertEqual(resolved.hit, (repeated as NSString).range(of: "charge", options: .backwards))
        for ambiguous in ["recharge", "charge and charge", text + " " + text] {
            XCTAssertNil(WordReadingContext.reviewed(
                word: "charge", text: ambiguous, previous: reviewed, sourceRect: nil
            ))
        }
    }
}

/// Explicit integration suite, run separately from deterministic recovery tests.
@MainActor
final class OCRVisionIntegrationTests: XCTestCase {
    // The system may compile its Vision model on first use. Allow that one-time
    // work here, then verify the normal interactive deadline on a warm request.
    private func recognizeAfterModelSetup() async throws -> [VNRecognizedTextObservation] {
        let image = try makeTextImage()
        let setup = OCRRecognitionExecutor(accurateTimeout: 90)
        _ = try await setup.recognize(in: image, language: "en", mode: .accurate)
        return try await OCRRecognitionExecutor().recognize(in: image, language: "en")
    }

    func testVisionRecognizesSyntheticEnglish() async throws {
        let observations = try await recognizeAfterModelSetup()
        assertRecognizedHello(observations)
    }

    func testRealFastVisionRecognizesWhileAccurateWorkerIgnoresCancellation() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let executor = OCRRecognitionExecutor(
            accurateTimeout: 0.05,
            recognizer: { image, language, mode, cancellation in
                if mode == .accurate {
                    _ = release.wait(timeout: .now() + 3)
                    return []
                }
                return try OCRRecognitionExecutor.performRecognition(
                    image: image, language: language, mode: mode, cancellation: cancellation
                )
            }
        )
        let observations = try await executor.recognize(in: makeTextImage(), language: "en")
        assertRecognizedHello(observations)
    }

    func testVisionRecognizedWordCarriesItsLineContext() async throws {
        let service = OCRService(recognitionExecutor: OCRRecognitionExecutor(accurateTimeout: 90))
        let words = try await service.recognizeWords(in: makeTextImage(), language: "en")
        let hello = try XCTUnwrap(words.first { $0.text.lowercased() == "hello" })
        let line = try XCTUnwrap(hello.contextText)
        let context = line.lowercased()

        XCTAssertTrue(context.contains("hello"))
        XCTAssertTrue(context.contains("translation"))
        let token = try XCTUnwrap(hello.contextRange)
        let range = try XCTUnwrap(Range(token, in: line))
        XCTAssertEqual(String(line[range]), hello.text)
        XCTAssertTrue(try XCTUnwrap(hello.contextBounds).intersects(hello.boundingBox))
        XCTAssertNotNil(WordReadingContext(word: hello.text, line: line, token: token))
    }

    private func makeTextImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 900, height: 140, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 140))
        context.textPosition = CGPoint(x: 30, y: 55)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 48, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        CTLineDraw(CTLineCreateWithAttributedString(
            NSAttributedString(string: "hello translation", attributes: attributes)
        ), context)
        return try XCTUnwrap(context.makeImage())
    }

    private func assertRecognizedHello(_ observations: [VNRecognizedTextObservation]) {
        let text = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        XCTAssertTrue(text.lowercased().contains("hello"), "Expected synthetic text to be recognized, got: \(text)")
    }
}

nonisolated private final class OCRRecognizerStub: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 0
    private var attempts: [(String, OCRRecognitionMode)] = []
    private var active = 0
    private var maximumActive = 0
    private let action: @Sendable (Int, String, OCRRecognitionMode, OCRRequestCancellation) throws -> [VNRecognizedTextObservation]

    init(action: @escaping @Sendable (Int, String, OCRRecognitionMode, OCRRequestCancellation) throws -> [VNRecognizedTextObservation]) {
        self.action = action
    }

    var modes: [OCRRecognitionMode] { lock.withLock { attempts.map(\.1) } }
    var languages: [String] { lock.withLock { attempts.map(\.0) } }
    var maximumConcurrentAttempts: Int { lock.withLock { maximumActive } }

    func advance(by seconds: TimeInterval) { lock.withLock { time += seconds } }

    func executor(accurateTimeout: TimeInterval = 1, fastTimeout: TimeInterval = 2) -> OCRRecognitionExecutor {
        OCRRecognitionExecutor(
            accurateTimeout: accurateTimeout,
            fastTimeout: fastTimeout,
            now: { self.lock.withLock { self.time } },
            fastLanguages: { ["en-US", "fr-FR", "de-DE"] },
            recognizer: { _, language, mode, cancellation in
                let call = self.lock.withLock {
                    self.attempts.append((language, mode))
                    self.active += 1
                    self.maximumActive = max(self.maximumActive, self.active)
                    return self.attempts.count
                }
                defer { self.lock.withLock { self.active -= 1 } }
                return try self.action(call, language, mode, cancellation)
            }
        )
    }
}

nonisolated private final class OCRCancellationSpyRequest: VNRequest, @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var onCancel: (@Sendable () -> Void)?
    var wasCancelled: Bool { lock.withLock { cancelled } }

    override func cancel() {
        lock.withLock { cancelled = true }
        super.cancel()
        onCancel?()
    }
}
