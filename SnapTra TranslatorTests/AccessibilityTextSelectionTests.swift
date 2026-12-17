import CoreGraphics
import Foundation
import XCTest
@testable import SnapTra_Translator

@MainActor
final class AccessibilityTextSelectionTests: XCTestCase {
    func testSingleLineSelectionProducesPreciseParagraph() throws {
        let text = "Hello world"
        let elementBounds = CGRect(x: 90, y: 390, width: 300, height: 40)
        let lineBounds = CGRect(x: 100, y: 400, width: 200, height: 20)

        let paragraph = HoveredTextParagraphResolver.resolvedParagraph(
            rawText: text,
            elementBounds: elementBounds,
            mouseLocation: CGPoint(x: 150, y: 410),
            pointerRange: NSRange(location: 6, length: 5),
            pointerBounds: CGRect(x: 146, y: 404, width: 40, height: 14),
            visualLines: [.init(range: NSRange(location: 0, length: 11), bounds: lineBounds)]
        )

        XCTAssertEqual(paragraph?.text, text)
        XCTAssertEqual(paragraph?.lines, [HoveredTextLine(text: text, bounds: lineBounds)])
        XCTAssertEqual(paragraph?.bounds, lineBounds)
    }

    func testSelectsOnlyParagraphContainingPointerAcrossBlankLine() throws {
        let text = "First paragraph line\nwraps onto this line\n\nSecond paragraph is here"
        let nsText = text as NSString
        let firstRange = nsText.range(of: "First paragraph line")
        let secondRange = nsText.range(of: "wraps onto this line")
        let thirdRange = nsText.range(of: "Second paragraph is here")
        let elementBounds = CGRect(x: 80, y: 400, width: 500, height: 140)
        let firstBounds = CGRect(x: 100, y: 500, width: 400, height: 20)
        let secondBounds = CGRect(x: 100, y: 478, width: 380, height: 20)
        let thirdBounds = CGRect(x: 100, y: 450, width: 300, height: 20)
        let lines: [HoveredTextParagraphResolver.VisualLine] = [
            .init(range: thirdRange, bounds: thirdBounds),
            .init(range: firstRange, bounds: firstBounds),
            .init(range: secondRange, bounds: secondBounds),
        ]

        let firstParagraph = HoveredTextParagraphResolver.resolvedParagraph(
            rawText: text,
            elementBounds: elementBounds,
            mouseLocation: CGPoint(x: 130, y: 488),
            pointerRange: NSRange(location: secondRange.location + 4, length: 8),
            pointerBounds: CGRect(x: 112, y: 482, width: 50, height: 14),
            visualLines: lines
        )
        XCTAssertEqual(firstParagraph?.text, "First paragraph line\nwraps onto this line")
        XCTAssertEqual(firstParagraph?.lines.map(\.text), ["First paragraph line", "wraps onto this line"])
        XCTAssertEqual(firstParagraph?.bounds, firstBounds.union(secondBounds))

        let secondParagraph = HoveredTextParagraphResolver.resolvedParagraph(
            rawText: text,
            elementBounds: elementBounds,
            mouseLocation: CGPoint(x: 130, y: 460),
            pointerRange: NSRange(location: thirdRange.location + 7, length: 9),
            pointerBounds: CGRect(x: 112, y: 454, width: 50, height: 14),
            visualLines: lines
        )
        XCTAssertEqual(secondParagraph?.text, "Second paragraph is here")
        XCTAssertEqual(secondParagraph?.lines, [HoveredTextLine(text: "Second paragraph is here", bounds: thirdBounds)])
    }

    func testWrappedParagraphStopsAtLargeVerticalGap() throws {
        let text = "A wrapped paragraph starts here\nand continues on this line\nA distant heading below"
        let nsText = text as NSString
        let firstRange = nsText.range(of: "A wrapped paragraph starts here")
        let secondRange = nsText.range(of: "and continues on this line")
        let thirdRange = nsText.range(of: "A distant heading below")
        let lines: [HoveredTextParagraphResolver.VisualLine] = [
            .init(range: firstRange, bounds: CGRect(x: 100, y: 500, width: 420, height: 20)),
            .init(range: secondRange, bounds: CGRect(x: 100, y: 478, width: 320, height: 20)),
            .init(range: thirdRange, bounds: CGRect(x: 100, y: 430, width: 240, height: 20)),
        ]

        let paragraph = HoveredTextParagraphResolver.resolvedParagraph(
            rawText: text,
            elementBounds: CGRect(x: 80, y: 400, width: 500, height: 140),
            mouseLocation: CGPoint(x: 130, y: 488),
            pointerRange: NSRange(location: secondRange.location + 4, length: 9),
            pointerBounds: CGRect(x: 108, y: 481, width: 55, height: 14),
            visualLines: lines
        )

        XCTAssertEqual(paragraph?.text, "A wrapped paragraph starts here\nand continues on this line")
        XCTAssertEqual(paragraph?.lines.count, 2)
    }

    func testSoftWrappedLinesJoinIntoOneParagraph() throws {
        let text = "Alpha beta gamma delta epsilon zeta"
        let nsText = text as NSString
        let firstRange = nsText.range(of: "Alpha beta gamma")
        let secondRange = nsText.range(of: "delta epsilon zeta")
        let wordRange = nsText.range(of: "epsilon")
        let lines: [HoveredTextParagraphResolver.VisualLine] = [
            .init(range: firstRange, bounds: CGRect(x: 100, y: 500, width: 400, height: 20)),
            .init(range: secondRange, bounds: CGRect(x: 100, y: 478, width: 300, height: 20)),
        ]

        let paragraph = HoveredTextParagraphResolver.resolvedParagraph(
            rawText: text,
            elementBounds: CGRect(x: 80, y: 450, width: 500, height: 100),
            mouseLocation: CGPoint(x: 130, y: 488),
            pointerRange: wordRange,
            pointerBounds: CGRect(x: 112, y: 482, width: 50, height: 14),
            visualLines: lines
        )

        XCTAssertEqual(paragraph?.text, text)
        XCTAssertEqual(paragraph?.lines.map(\.text), ["Alpha beta gamma", "delta epsilon zeta"])
    }

    func testRejectsBlockHeightOrUnsafeBounds() {
        let text = "Hello world"
        let pointerRange = NSRange(location: 6, length: 5)
        let pointerBounds = CGRect(x: 146, y: 404, width: 40, height: 14)
        let lineBounds = CGRect(x: 100, y: 400, width: 200, height: 20)
        let elementBounds = CGRect(x: 90, y: 340, width: 300, height: 100)

        func resolve(
            range: NSRange = pointerRange,
            pointer: CGRect = pointerBounds,
            line: CGRect = lineBounds,
            mouse: CGPoint = CGPoint(x: 150, y: 410)
        ) -> HoveredTextParagraph? {
            HoveredTextParagraphResolver.resolvedParagraph(
                rawText: text,
                elementBounds: elementBounds,
                mouseLocation: mouse,
                pointerRange: range,
                pointerBounds: pointer,
                visualLines: [.init(range: NSRange(location: 0, length: 11), bounds: line)]
            )
        }

        XCTAssertNotNil(resolve())
        XCTAssertNil(resolve(range: NSRange(location: 20, length: 2)))
        XCTAssertNil(resolve(pointer: CGRect(x: 146, y: 404, width: 40, height: 0)))
        XCTAssertNil(resolve(line: CGRect(x: 100, y: 400, width: 200, height: 42)))
        XCTAssertNil(resolve(line: CGRect(x: 20, y: 400, width: 200, height: 20)))
        XCTAssertNil(resolve(mouse: CGPoint(x: 150, y: 350)))
        XCTAssertNil(resolve(pointer: CGRect(x: 400, y: 404, width: 40, height: 14)))
    }

    func testUsesUTF16OffsetsAroundEmojiAndCombiningMarks() throws {
        let text = "Status 😀 cafe\u{0301}\nnext line"
        let nsText = text as NSString
        let firstRange = nsText.range(of: "Status 😀 cafe\u{0301}")
        let secondRange = nsText.range(of: "next line")
        let wordRange = nsText.range(of: "cafe\u{0301}")
        let lines: [HoveredTextParagraphResolver.VisualLine] = [
            .init(range: firstRange, bounds: CGRect(x: 100, y: 500, width: 400, height: 20)),
            .init(range: secondRange, bounds: CGRect(x: 100, y: 478, width: 300, height: 20)),
        ]

        let paragraph = HoveredTextParagraphResolver.resolvedParagraph(
            rawText: text,
            elementBounds: CGRect(x: 80, y: 450, width: 500, height: 100),
            mouseLocation: CGPoint(x: 140, y: 510),
            pointerRange: wordRange,
            pointerBounds: CGRect(x: 120, y: 504, width: 60, height: 14),
            visualLines: lines
        )

        XCTAssertEqual(paragraph?.text, text)
        XCTAssertEqual(paragraph?.lines.map(\.text), ["Status 😀 cafe\u{0301}", "next line"])
    }

    func testLineRangeAdjacencyTreatsBlankLinesAndCRLFAsParagraphBoundaries() {
        let text = "one\ntwo\n\nthree\r\nfour"
        let nsText = text as NSString
        let one = nsText.range(of: "one")
        let two = nsText.range(of: "two")
        let three = nsText.range(of: "three")
        let four = nsText.range(of: "four")

        XCTAssertTrue(HoveredTextParagraphResolver.areAdjacentLineRanges(one, two, in: text))
        XCTAssertFalse(HoveredTextParagraphResolver.areAdjacentLineRanges(two, three, in: text))
        XCTAssertTrue(HoveredTextParagraphResolver.areAdjacentLineRanges(three, four, in: text))

        let includedLineBreak = "one\ntwo"
        XCTAssertTrue(HoveredTextParagraphResolver.areAdjacentLineRanges(
            NSRange(location: 0, length: 4),
            NSRange(location: 4, length: 3),
            in: includedLineBreak
        ))

        let nonWhitespaceGap = "one x two"
        let gapText = nonWhitespaceGap as NSString
        XCTAssertFalse(HoveredTextParagraphResolver.areAdjacentLineRanges(
            gapText.range(of: "one"),
            gapText.range(of: "two"),
            in: nonWhitespaceGap
        ))

        let softWrapped = "one two"
        let softWrappedText = softWrapped as NSString
        XCTAssertTrue(HoveredTextParagraphResolver.areAdjacentLineRanges(
            softWrappedText.range(of: "one"),
            softWrappedText.range(of: "two"),
            in: softWrapped
        ))
    }

    func testParagraphAccessibilityTextPolicyRequestsTextForBothPresentationModes() {
        for mode in SentenceTranslationPresentationMode.allCases {
            XCTAssertTrue(ParagraphAccessibilityTextPolicy.shouldRequest(
                supportsSelectedText: true,
                selectedTextEnabled: true,
                hasAccessibilityPermission: true,
                presentationMode: mode
            ))
            XCTAssertFalse(ParagraphAccessibilityTextPolicy.shouldRequest(
                supportsSelectedText: false,
                selectedTextEnabled: true,
                hasAccessibilityPermission: true,
                presentationMode: mode
            ))
            XCTAssertFalse(ParagraphAccessibilityTextPolicy.shouldRequest(
                supportsSelectedText: true,
                selectedTextEnabled: false,
                hasAccessibilityPermission: true,
                presentationMode: mode
            ))
            XCTAssertFalse(ParagraphAccessibilityTextPolicy.shouldRequest(
                supportsSelectedText: true,
                selectedTextEnabled: true,
                hasAccessibilityPermission: false,
                presentationMode: mode
            ))
        }
    }

    func testHoveredTextFallbackNormalizesSafeParagraphInsideCapture() throws {
        let captureRect = CGRect(x: 100, y: 50, width: 1000, height: 800)
        let paragraph = HoveredTextParagraph(
            text: "First paragraph\nSecond paragraph",
            lines: [
                HoveredTextLine(text: "First paragraph", bounds: CGRect(x: 160, y: 650, width: 400, height: 20)),
                HoveredTextLine(text: "Second paragraph", bounds: CGRect(x: 160, y: 625, width: 350, height: 20)),
            ]
        )
        let selection = HoveredTextSelection(
            text: "First paragraph\n\nSecond paragraph",
            bounds: CGRect(x: 150, y: 600, width: 500, height: 100),
            paragraph: paragraph
        )

        let fallback = OCRService.makeHoveredTextFallback(from: selection, in: captureRect)
        let imageParagraph = try XCTUnwrap(fallback.imageParagraph)

        XCTAssertEqual(fallback.text, paragraph.text)
        XCTAssertEqual(fallback.boundingBox.minX, 0.06, accuracy: 0.0001)
        XCTAssertEqual(fallback.boundingBox.minY, 0.71875, accuracy: 0.0001)
        XCTAssertEqual(fallback.boundingBox.width, 0.4, accuracy: 0.0001)
        XCTAssertEqual(fallback.boundingBox.height, 0.05625, accuracy: 0.0001)
        XCTAssertEqual(imageParagraph.text, paragraph.text)
        XCTAssertEqual(imageParagraph.lines.count, 2)
        XCTAssertEqual(imageParagraph.lines[0].boundingBox.minX, 0.06, accuracy: 0.0001)
        XCTAssertEqual(imageParagraph.lines[0].boundingBox.minY, 0.75, accuracy: 0.0001)
        XCTAssertEqual(imageParagraph.lines[1].boundingBox.minY, 0.71875, accuracy: 0.0001)
        XCTAssertEqual(
            imageParagraph.boundingBox,
            imageParagraph.lines[0].boundingBox.union(imageParagraph.lines[1].boundingBox)
        )
    }

    func testHoveredTextFallbackDropsImageSelectionOutsideCaptureButKeepsText() {
        let captureRect = CGRect(x: 100, y: 50, width: 1000, height: 800)
        let paragraph = HoveredTextParagraph(
            text: "Visible line\nClipped line",
            lines: [
                HoveredTextLine(text: "Visible line", bounds: CGRect(x: 160, y: 650, width: 400, height: 20)),
                HoveredTextLine(text: "Clipped line", bounds: CGRect(x: 160, y: 40, width: 400, height: 20)),
            ]
        )
        let selection = HoveredTextSelection(
            text: "Full paragraph text",
            bounds: CGRect(x: 100, y: 30, width: 500, height: 100),
            paragraph: paragraph
        )

        let fallback = OCRService.makeHoveredTextFallback(from: selection, in: captureRect)

        XCTAssertNil(fallback.imageParagraph)
        XCTAssertEqual(fallback.text, paragraph.text)
        XCTAssertEqual(fallback.boundingBox, CGRect(x: 0, y: 0, width: 0.5, height: 0.1))
    }

    func testHoveredTextFallbackWithoutPositionKeepsTextForPanel() {
        let captureRect = CGRect(x: 100, y: 50, width: 1000, height: 800)
        let selection = HoveredTextSelection(
            text: "Readable text without line bounds",
            bounds: CGRect(x: 120, y: 200, width: 300, height: 50),
            paragraph: nil
        )

        let fallback = OCRService.makeHoveredTextFallback(from: selection, in: captureRect)

        XCTAssertNil(fallback.imageParagraph)
        XCTAssertEqual(fallback.text, selection.text)
        XCTAssertEqual(fallback.boundingBox.origin.x, 0.02, accuracy: 0.0001)
        XCTAssertEqual(fallback.boundingBox.origin.y, 0.1875, accuracy: 0.0001)
    }

    func testRecognitionFailureDistinguishesBusyTimeoutAndGenericErrors() {
        let busy = OCRRecognitionFailure(OCRExecutionError.busy(.fast))
        let timeout = OCRRecognitionFailure(OCRExecutionError.timedOut(.accurate))
        let generic = OCRRecognitionFailure(NSError(domain: "TestDomain", code: 7))

        XCTAssertEqual(busy, .busy(.fast))
        XCTAssertEqual(busy.diagnosticReason, "busy(fast)")
        XCTAssertEqual(timeout, .timedOut(.accurate))
        XCTAssertEqual(timeout.diagnosticReason, "timedOut(accurate)")
        XCTAssertEqual(generic, .failed)
        XCTAssertEqual(generic.diagnosticReason, "failed")

        XCTAssertEqual(busy.message, L("Text recognition is busy. Please try again."))
        XCTAssertEqual(timeout.message, L("Text recognition timed out. Please try again."))
        XCTAssertEqual(generic.message, L("Text recognition failed. Please try again."))
        XCTAssertNotEqual(busy.message, generic.message)
        XCTAssertNotEqual(timeout.message, generic.message)

        XCTAssertEqual(ManualEntryReason(recognition: busy), .recognitionBusy)
        XCTAssertEqual(ManualEntryReason(recognition: timeout), .recognitionTimedOut)
        XCTAssertEqual(ManualEntryReason(recognition: generic), .recognitionFailed)
        XCTAssertTrue(ManualEntryReason.recognitionBusy.isRetryableFailure)
        XCTAssertTrue(ManualEntryReason.recognitionTimedOut.isRetryableFailure)
        XCTAssertTrue(ManualEntryReason.recognitionFailed.isRetryableFailure)
        XCTAssertFalse(ManualEntryReason.permission.isRetryableFailure)
        XCTAssertEqual(ManualEntryReason.recognitionBusy.message, busy.message)
        XCTAssertEqual(ManualEntryReason.recognitionTimedOut.message, timeout.message)
        XCTAssertEqual(ManualEntryReason.recognitionFailed.message, generic.message)
    }
}
