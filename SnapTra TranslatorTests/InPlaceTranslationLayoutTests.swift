import ImageIO
import SwiftData
import SwiftUI
import XCTest
@testable import SnapTra_Translator

final class InPlaceTranslationLayoutTests: XCTestCase {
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
    func testOnlyCopyableResultsAcceptSelectionAndOldResultsLoseFocus() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        let controller = InPlaceImageTranslationWindowController(pasteboard: pasteboard)
        defer {
            controller.hide()
            pasteboard.releaseGlobally()
        }
        let window = try XCTUnwrap(controller.window)
        let screen = try XCTUnwrap(NSScreen.main)
        let rect = CGRect(x: screen.visibleFrame.midX - 140, y: screen.visibleFrame.midY, width: 280, height: 25)
        let layout = ImageTranslationOverlayLayout(
            sourceRect: rect, screenFrame: screen.frame, visibleFrame: screen.visibleFrame
        )
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: makeSolidImage(red: 0, green: 1, blue: 0))
            .representation(using: .png, properties: [:]))
        let states: [(InPlaceImageTranslationState, String?)] = [
            (.loading, nil), (.awaitingConfirmation, nil),
            (.rendered(png, text: ImageTranslationText("百度译文")), "百度译文"),
            (.loading, nil), (.text("译文\n第二行"), "译文\n第二行"),
            (.failed("Error"), nil), (.rendered(Data(), text: ImageTranslationText("Bad image")), nil),
            (.text(" \n"), nil),
        ]
        for (state, expected) in states {
            let previous = copyView(in: window)
            controller.show(content: .init(state: state, sourceRect: rect))
            XCTAssertEqual(controller.visibleFrame, rect)
            XCTAssertEqual(window.ignoresMouseEvents, expected == nil)
            XCTAssertNil(previous?.window)
            XCTAssertNil(previous?.selectedRange)
            XCTAssertFalse(controller.hasFocusedSelection)
            XCTAssertFalse(window.isKeyWindow)
            XCTAssertTrue(CaptureExclusionRegistry.shared.snapshot().windowNumbers.contains(window.windowNumber))
            guard let expected else {
                XCTAssertNil(copyView(in: window))
                continue
            }
            XCTAssertEqual(window.frame, layout.panelFrame)
            let point = window.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
            let view = try XCTUnwrap(window.contentView?.hitTest(point) as? ImageTranslationCopyView)
            XCTAssertTrue(view.acceptsFirstMouse(for: nil))
            let status = try XCTUnwrap(layout.statusCenter)
            XCTAssertNil(view.hitTest(CGPoint(x: status.x, y: window.frame.height - status.y)))
            let count = pasteboard.changeCount
            try sendMouse(.leftMouseDown, at: point, to: window)
            try sendMouse(.leftMouseUp, at: point, to: window)
            XCTAssertNil(view.selectedRange)
            XCTAssertEqual(pasteboard.changeCount, count)
            XCTAssertFalse(window.isKeyWindow)
            XCTAssertFalse(controller.hasFocusedSelection)
            let end = CGPoint(x: point.x + 30, y: point.y)
            try sendMouse(.leftMouseDown, at: point, to: window)
            try sendMouse(.leftMouseDragged, at: end, to: window)
            try sendMouse(.leftMouseUp, at: end, to: window)
            XCTAssertEqual(view.selectedRange, NSRange(location: 0, length: expected.utf16.count))
            XCTAssertEqual(pasteboard.changeCount, count)
            XCTAssertTrue(controller.hasFocusedSelection)
            NSApp.sendEvent(try copyKeyEvent(in: window))
            XCTAssertEqual(pasteboard.string(forType: .string), expected)
        }
        controller.hide()
        XCTAssertNil(controller.visibleFrame)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertFalse(window.isKeyWindow)
    }

    @MainActor
    func testCommandLookupShortcutDoesNotDismissAFocusedImageSelection() throws {
        let suite = "InPlaceTranslationLayoutTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.learningEnabled = false
        settings.singleKey = .leftCommand
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext)
        defer { model.dismissOverlay() }
        let controller = model.inPlaceImageTranslationWindowController
        let screen = try XCTUnwrap(NSScreen.main)
        let rect = CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 160, height: 60)
        controller.show(content: .init(state: .text("译文"), sourceRect: rect))
        let window = try XCTUnwrap(controller.window)
        let start = window.convertPoint(fromScreen: CGPoint(x: rect.midX, y: rect.midY))
        let end = CGPoint(x: start.x + 10, y: start.y)
        try sendMouse(.leftMouseDown, at: start, to: window)
        try sendMouse(.leftMouseDragged, at: end, to: window)
        try sendMouse(.leftMouseUp, at: end, to: window)
        XCTAssertTrue(controller.hasFocusedSelection)
        model.handleHotkeyTrigger()
        XCTAssertEqual(controller.visibleFrame, rect)
        XCTAssertTrue(controller.hasFocusedSelection)
        XCTAssertNil(model.activeLookupID)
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

    @MainActor
    func testRegionGeometryMovesResizesClampsAndEnforcesMinimumSize() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let source = CGRect(x: 200, y: 150, width: 300, height: 120)
        func resize(
            _ handle: ImageTranslationRegionHandle,
            dx: CGFloat,
            dy: CGFloat
        ) -> CGRect {
            ImageTranslationRegionGeometry.resizedRect(
                from: source,
                handle: handle,
                screenDelta: CGSize(width: dx, height: dy),
                screenFrame: screen
            )
        }

        XCTAssertEqual(resize(.move, dx: 40, dy: -30), source.offsetBy(dx: 40, dy: -30))
        XCTAssertEqual(
            resize(.move, dx: 2_000, dy: -2_000),
            CGRect(x: 500, y: 0, width: 300, height: 120)
        )
        XCTAssertEqual(resize(.left, dx: 30, dy: 0), CGRect(x: 230, y: 150, width: 270, height: 120))
        XCTAssertEqual(resize(.left, dx: -40, dy: 0), CGRect(x: 160, y: 150, width: 340, height: 120))
        XCTAssertEqual(resize(.right, dx: 40, dy: 0), CGRect(x: 200, y: 150, width: 340, height: 120))
        XCTAssertEqual(resize(.bottom, dx: 0, dy: -30), CGRect(x: 200, y: 120, width: 300, height: 150))
        XCTAssertEqual(resize(.top, dx: 0, dy: 20), CGRect(x: 200, y: 150, width: 300, height: 140))
        XCTAssertEqual(resize(.topLeft, dx: -20, dy: 10), CGRect(x: 180, y: 150, width: 320, height: 130))
        XCTAssertEqual(resize(.topRight, dx: 15, dy: -30), CGRect(x: 200, y: 150, width: 315, height: 90))
        XCTAssertEqual(resize(.bottomLeft, dx: -10, dy: -20), CGRect(x: 190, y: 130, width: 310, height: 140))
        XCTAssertEqual(resize(.bottomRight, dx: -30, dy: 10), CGRect(x: 200, y: 160, width: 270, height: 110))

        XCTAssertEqual(resize(.left, dx: 1_000, dy: 0), CGRect(x: 420, y: 150, width: 80, height: 120))
        XCTAssertEqual(resize(.right, dx: -1_000, dy: 0), CGRect(x: 200, y: 150, width: 80, height: 120))
        XCTAssertEqual(resize(.top, dx: 0, dy: -1_000), CGRect(x: 200, y: 150, width: 300, height: 24))
        XCTAssertEqual(resize(.bottom, dx: 0, dy: 1_000), CGRect(x: 200, y: 246, width: 300, height: 24))
        XCTAssertEqual(
            resize(.topLeft, dx: 1_000, dy: -1_000),
            CGRect(x: 420, y: 150, width: 80, height: 24)
        )
        XCTAssertEqual(
            resize(.bottomRight, dx: -1_000, dy: 1_000),
            CGRect(x: 200, y: 246, width: 80, height: 24)
        )

        XCTAssertEqual(resize(.left, dx: -1_000, dy: 0), CGRect(x: 0, y: 150, width: 500, height: 120))
        XCTAssertEqual(resize(.right, dx: 1_000, dy: 0), CGRect(x: 200, y: 150, width: 600, height: 120))
        XCTAssertEqual(resize(.top, dx: 0, dy: 1_000), CGRect(x: 200, y: 150, width: 300, height: 450))
        XCTAssertEqual(resize(.bottom, dx: 0, dy: -1_000), CGRect(x: 200, y: 0, width: 300, height: 270))
        XCTAssertEqual(
            resize(.move, dx: -1_000, dy: 2_000),
            CGRect(x: 0, y: 480, width: 300, height: 120)
        )

        XCTAssertFalse(ImageTranslationRegionGeometry.dragHasStarted(CGSize(width: 2.9, height: 0)))
        XCTAssertTrue(ImageTranslationRegionGeometry.dragHasStarted(CGSize(width: 3, height: 0)))
        XCTAssertFalse(ImageTranslationRegionGeometry.dragHasStarted(CGSize(width: 2, height: 2)))
        XCTAssertTrue(ImageTranslationRegionGeometry.dragHasStarted(CGSize(width: 2.2, height: 2.2)))
        XCTAssertFalse(ImageTranslationRegionGeometry.rectsDiffer(source, source.offsetBy(dx: 0.4, dy: 0)))
        XCTAssertTrue(ImageTranslationRegionGeometry.rectsDiffer(source, source.offsetBy(dx: 0.5, dy: 0)))
    }

    @MainActor
    func testResizingTinyRegionsAtDisplayEdgesStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let topRight = CGRect(x: 760, y: 590, width: 12, height: 8)
        XCTAssertEqual(
            ImageTranslationRegionGeometry.resizedRect(
                from: topRight, handle: .right, screenDelta: .zero, screenFrame: screen
            ),
            CGRect(x: 760, y: 590, width: 40, height: 8)
        )
        XCTAssertEqual(
            ImageTranslationRegionGeometry.resizedRect(
                from: topRight, handle: .top, screenDelta: .zero, screenFrame: screen
            ),
            CGRect(x: 760, y: 590, width: 12, height: 10)
        )
        let corner = ImageTranslationRegionGeometry.resizedRect(
            from: topRight, handle: .topRight, screenDelta: .zero, screenFrame: screen
        )
        XCTAssertEqual(corner, CGRect(x: 760, y: 590, width: 40, height: 10))
        XCTAssertTrue(screen.contains(corner))

        let bottomLeft = CGRect(x: 0, y: 0, width: 12, height: 8)
        let bottomLeftCorner = ImageTranslationRegionGeometry.resizedRect(
            from: bottomLeft, handle: .bottomLeft, screenDelta: .zero, screenFrame: screen
        )
        XCTAssertEqual(bottomLeftCorner, bottomLeft)
        XCTAssertTrue(screen.contains(bottomLeftCorner))

        let interior = CGRect(x: 100, y: 100, width: 12, height: 12)
        let expandedCorner = ImageTranslationRegionGeometry.resizedRect(
            from: interior, handle: .topRight, screenDelta: .zero, screenFrame: screen
        )
        XCTAssertEqual(expandedCorner, CGRect(x: 100, y: 100, width: 80, height: 24))
        XCTAssertTrue(screen.contains(expandedCorner))
    }

    @MainActor
    func testRegionHandleFramesMatchDesignAndRemainUsableAtDisplayEdges() throws {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let source = CGRect(x: 200, y: 150, width: 300, height: 120)
        let frames = ImageTranslationRegionGeometry.handleFrames(in: source, screenFrame: screen)
        XCTAssertEqual(frames.count, ImageTranslationRegionHandle.allCases.count)
        XCTAssertEqual(try XCTUnwrap(frames[.topLeft]), CGRect(x: 191, y: 261, width: 18, height: 18))
        XCTAssertEqual(try XCTUnwrap(frames[.topRight]), CGRect(x: 491, y: 261, width: 18, height: 18))
        XCTAssertEqual(try XCTUnwrap(frames[.bottomLeft]), CGRect(x: 191, y: 141, width: 18, height: 18))
        XCTAssertEqual(try XCTUnwrap(frames[.bottomRight]), CGRect(x: 491, y: 141, width: 18, height: 18))
        XCTAssertEqual(try XCTUnwrap(frames[.top]), CGRect(x: 209, y: 264, width: 282, height: 12))
        XCTAssertEqual(try XCTUnwrap(frames[.bottom]), CGRect(x: 209, y: 144, width: 282, height: 12))
        XCTAssertEqual(try XCTUnwrap(frames[.left]), CGRect(x: 194, y: 159, width: 12, height: 102))
        XCTAssertEqual(try XCTUnwrap(frames[.right]), CGRect(x: 494, y: 159, width: 12, height: 102))
        XCTAssertEqual(try XCTUnwrap(frames[.move]), CGRect(x: 330, y: 261, width: 40, height: 18))

        let origins = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 720, y: 0),
            CGPoint(x: 0, y: 576),
            CGPoint(x: 720, y: 576),
        ]
        for origin in origins {
            let rect = CGRect(origin: origin, size: ImageTranslationRegionGeometry.minimumSize)
            let edgeFrames = ImageTranslationRegionGeometry.handleFrames(in: rect, screenFrame: screen)
            XCTAssertEqual(edgeFrames.count, ImageTranslationRegionHandle.allCases.count)
            for handle in ImageTranslationRegionHandle.allCases {
                let frame = try XCTUnwrap(edgeFrames[handle], "\(handle)")
                XCTAssertFalse(frame.isEmpty, "\(handle)")
                XCTAssertGreaterThanOrEqual(frame.minX, screen.minX, "\(handle)")
                XCTAssertGreaterThanOrEqual(frame.minY, screen.minY, "\(handle)")
                XCTAssertLessThanOrEqual(frame.maxX, screen.maxX, "\(handle)")
                XCTAssertLessThanOrEqual(frame.maxY, screen.maxY, "\(handle)")
            }
        }

        let edgeFrames = ImageTranslationRegionGeometry.handleFrames(
            in: CGRect(origin: .zero, size: ImageTranslationRegionGeometry.minimumSize),
            screenFrame: screen
        )
        XCTAssertEqual(try XCTUnwrap(edgeFrames[.bottomLeft]), CGRect(x: 0, y: 0, width: 9, height: 9))
        XCTAssertEqual(try XCTUnwrap(edgeFrames[.left]), CGRect(x: 0, y: 9, width: 6, height: 6))
        XCTAssertEqual(try XCTUnwrap(edgeFrames[.top]), CGRect(x: 9, y: 18, width: 62, height: 12))
        XCTAssertEqual(try XCTUnwrap(edgeFrames[.move]), CGRect(x: 20, y: 15, width: 40, height: 18))

        XCTAssertEqual(ImageTranslationRegionHandle.displayOrder.last, .move)
        XCTAssertEqual(
            Set(ImageTranslationRegionHandle.allCases.filter(\.isAlwaysVisibleAtRest)),
            Set([ImageTranslationRegionHandle.move, .bottom])
        )
    }

    @MainActor
    func testDragOutlineReservesNoStatusAndHidesLoadingBadge() throws {
        let screen = CGRect(x: 0, y: 0, width: 800, height: 600)
        let source = CGRect(x: 200, y: 200, width: 300, height: 120)
        let normal = ImageTranslationOverlayLayout(
            sourceRect: source,
            screenFrame: screen,
            visibleFrame: screen
        )
        let drag = ImageTranslationOverlayLayout(
            sourceRect: source,
            screenFrame: screen,
            visibleFrame: screen,
            reservesStatus: false
        )
        XCTAssertNotNil(normal.statusCenter)
        XCTAssertNil(drag.statusCenter)
        XCTAssertEqual(drag.panelFrame, source.insetBy(dx: -3, dy: -3).integral)
        XCTAssertLessThan(drag.panelFrame.height, normal.panelFrame.height)

        let statusCenter = try XCTUnwrap(normal.statusCenter)
        func frame(showsStatus: Bool) throws -> NSBitmapImageRep {
            let view = ImageTranslationFrame(
                layout: normal,
                isLoading: true,
                elapsed: 0.6,
                reduceMotion: true,
                showsStatus: showsStatus
            )
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            return NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
        }
        func alpha(_ bitmap: NSBitmapImageRep) throws -> CGFloat {
            try XCTUnwrap(bitmap.colorAt(
                x: Int(statusCenter.x * 2),
                y: Int(statusCenter.y * 2)
            )).alphaComponent
        }
        XCTAssertGreaterThan(try alpha(frame(showsStatus: true)), 0.5)
        XCTAssertEqual(try alpha(frame(showsStatus: false)), 0)
    }

    @MainActor
    func testRegionDragShowsOutlineAndCommitsChangedRectOnce() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        let controller = InPlaceImageTranslationWindowController(pasteboard: pasteboard)
        defer {
            controller.hide()
            pasteboard.releaseGlobally()
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let source = CGRect(
            x: screen.frame.midX - 150,
            y: screen.frame.midY - 60,
            width: 300,
            height: 120
        )
        let png = try solidPNG()
        controller.show(content: .init(
            state: .rendered(png, text: ImageTranslationText("Original region")),
            sourceRect: source
        ))
        let window = try XCTUnwrap(controller.window)
        let originalFrame = window.frame
        let initialCopy = try XCTUnwrap(copyView(in: window))
        var beganCount = 0
        var endedRects: [CGRect?] = []
        controller.onRegionInteractionBegan = { beganCount += 1 }
        controller.onRegionInteractionEnded = { endedRects.append($0) }

        let bottomRight = try regionHandleView(.bottomRight, in: controller)
        let start = CGPoint(x: source.maxX, y: source.minY)
        bottomRight.onPressed?(start)
        bottomRight.onDragged?(CGPoint(x: start.x + 2, y: start.y - 2))
        bottomRight.onReleased?(CGPoint(x: start.x + 2, y: start.y - 2))
        XCTAssertEqual(beganCount, 0)
        XCTAssertTrue(endedRects.isEmpty)
        XCTAssertEqual(controller.visibleFrame, source)
        XCTAssertEqual(window.frame, originalFrame)
        XCTAssertNotNil(initialCopy.window)

        bottomRight.onPressed?(start)
        let firstPoint = CGPoint(x: start.x + 4, y: start.y - 4)
        bottomRight.onDragged?(firstPoint)
        let firstRect = ImageTranslationRegionGeometry.resizedRect(
            from: source,
            handle: .bottomRight,
            screenDelta: CGSize(width: 4, height: -4),
            screenFrame: screen.frame
        )
        XCTAssertTrue(controller.isDraggingRegion)
        XCTAssertEqual(beganCount, 1)
        XCTAssertNil(initialCopy.window)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertEqual(window.frame, dragPanelFrame(for: firstRect, on: screen))
        XCTAssertFalse(try XCTUnwrap(controller.handleWindow(for: .topLeft)).isVisible)
        XCTAssertTrue(try XCTUnwrap(controller.handleWindow(for: .bottomRight)).isVisible)

        let end = CGPoint(x: start.x + 40, y: start.y - 20)
        bottomRight.onDragged?(end)
        bottomRight.onDragged?(end)
        let expected = CGRect(
            x: source.minX,
            y: source.minY - 20,
            width: source.width + 40,
            height: source.height + 20
        )
        XCTAssertEqual(window.frame, dragPanelFrame(for: expected, on: screen))
        bottomRight.onReleased?(end)
        XCTAssertEqual(beganCount, 1)
        XCTAssertEqual(endedRects.count, 1)
        XCTAssertEqual(try XCTUnwrap(endedRects[0]), expected)
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertEqual(controller.visibleFrame, source)
        XCTAssertEqual(window.frame, originalFrame)
        XCTAssertFalse(window.ignoresMouseEvents)
        XCTAssertNotNil(copyView(in: window))
        for handle in ImageTranslationRegionHandle.allCases {
            XCTAssertTrue(try XCTUnwrap(controller.handleWindow(for: handle)).isVisible, "\(handle)")
        }

        endedRects.removeAll()
        let currentCopy = try XCTUnwrap(copyView(in: window))
        controller.onRegionInteractionEnded = { rect in
            endedRects.append(rect)
            if let rect {
                controller.show(content: .init(state: .loading, sourceRect: rect))
            }
        }
        let move = try regionHandleView(.move, in: controller)
        let moveStart = CGPoint(x: source.midX, y: source.maxY)
        let moveEnd = CGPoint(x: moveStart.x - 30, y: moveStart.y + 20)
        move.onPressed?(moveStart)
        move.onDragged?(moveEnd)
        move.onReleased?(moveEnd)
        let moved = source.offsetBy(dx: -30, dy: 20)
        XCTAssertEqual(beganCount, 2)
        XCTAssertEqual(endedRects.count, 1)
        XCTAssertEqual(try XCTUnwrap(endedRects[0]), moved)
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertNil(currentCopy.window)
        XCTAssertEqual(controller.visibleFrame, moved)
        XCTAssertEqual(
            window.frame,
            ImageTranslationOverlayLayout(
                sourceRect: moved,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            ).panelFrame
        )
        XCTAssertTrue(window.ignoresMouseEvents)
        for handle in ImageTranslationRegionHandle.allCases {
            XCTAssertTrue(try XCTUnwrap(controller.handleWindow(for: handle)).isVisible, "\(handle)")
        }
    }

    @MainActor
    func testRegionHandleMouseEventsCommitResizedRect() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        let controller = InPlaceImageTranslationWindowController(pasteboard: pasteboard)
        defer {
            controller.hide()
            pasteboard.releaseGlobally()
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let source = CGRect(
            x: screen.frame.midX - 150,
            y: screen.frame.midY - 60,
            width: 300,
            height: 120
        )
        controller.show(content: .init(state: .text("Mouse region"), sourceRect: source))
        let panel = try XCTUnwrap(controller.handleWindow(for: .bottomRight))
        var beganCount = 0
        var endedRects: [CGRect] = []
        controller.onRegionInteractionBegan = { beganCount += 1 }
        controller.onRegionInteractionEnded = { rect in
            if let rect { endedRects.append(rect) }
        }
        let start = CGPoint(x: panel.frame.width / 2, y: panel.frame.height / 2)
        let dragged = CGPoint(x: start.x + 6, y: start.y - 6)
        try sendMouse(.leftMouseDown, at: start, to: panel)
        XCTAssertFalse(controller.isDraggingRegion)
        try sendMouse(.leftMouseDragged, at: dragged, to: panel)
        XCTAssertTrue(controller.isDraggingRegion)
        XCTAssertEqual(beganCount, 1)
        try sendMouse(.leftMouseUp, at: start, to: panel)
        let expected = CGRect(
            x: source.minX,
            y: source.minY - 6,
            width: source.width + 6,
            height: source.height + 6
        )
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertEqual(endedRects, [expected])
    }

    @MainActor
    func testRegionDragUpdateCancelAndExternalReplacementKeepStateConsistent() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        let controller = InPlaceImageTranslationWindowController(pasteboard: pasteboard)
        defer {
            controller.hide()
            pasteboard.releaseGlobally()
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let source = CGRect(
            x: screen.frame.midX - 150,
            y: screen.frame.midY - 60,
            width: 300,
            height: 120
        )
        let png = try solidPNG()
        controller.show(content: .init(
            state: .rendered(png, text: ImageTranslationText("Old")),
            sourceRect: source
        ))
        let window = try XCTUnwrap(controller.window)
        let originalFrame = window.frame
        let originalCopy = try XCTUnwrap(copyView(in: window))
        var endedRects: [CGRect?] = []
        controller.onRegionInteractionEnded = { endedRects.append($0) }

        let bottomRight = try regionHandleView(.bottomRight, in: controller)
        let start = CGPoint(x: source.maxX, y: source.minY)
        bottomRight.onPressed?(start)
        bottomRight.onDragged?(CGPoint(x: start.x + 2, y: start.y - 2))
        XCTAssertTrue(controller.cancelActiveRegionInteraction())
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertTrue(endedRects.isEmpty)

        let end = CGPoint(x: start.x + 24, y: start.y - 12)
        bottomRight.onPressed?(start)
        bottomRight.onDragged?(end)
        XCTAssertTrue(controller.isDraggingRegion)
        XCTAssertNil(originalCopy.window)

        controller.show(content: .init(
            state: .rendered(png, text: ImageTranslationText("Updated")),
            sourceRect: source
        ))
        XCTAssertTrue(controller.isDraggingRegion)
        XCTAssertTrue(window.ignoresMouseEvents)
        let draggedRect = CGRect(
            x: source.minX,
            y: source.minY - 12,
            width: source.width + 24,
            height: source.height + 12
        )
        XCTAssertEqual(window.frame, dragPanelFrame(for: draggedRect, on: screen))

        XCTAssertTrue(controller.cancelActiveRegionInteraction())
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertEqual(endedRects.count, 1)
        XCTAssertNil(endedRects[0])
        XCTAssertEqual(controller.visibleFrame, source)
        XCTAssertEqual(window.frame, originalFrame)
        XCTAssertFalse(window.ignoresMouseEvents)
        let restoredCopy = try XCTUnwrap(copyView(in: window))
        XCTAssertEqual(restoredCopy.accessibilityValue() as? String, "Updated")

        bottomRight.onReleased?(end)
        XCTAssertEqual(endedRects.count, 1)

        let move = try regionHandleView(.move, in: controller)
        let moveStart = CGPoint(x: source.midX, y: source.maxY)
        let moveEnd = CGPoint(x: moveStart.x + 20, y: moveStart.y + 10)
        move.onPressed?(moveStart)
        move.onDragged?(moveEnd)
        XCTAssertTrue(controller.isDraggingRegion)
        let replacementRect = source.offsetBy(dx: 50, dy: -20)
        controller.show(content: .init(state: .loading, sourceRect: replacementRect))
        XCTAssertFalse(controller.isDraggingRegion)
        XCTAssertEqual(endedRects.count, 2)
        XCTAssertNil(endedRects[1])
        XCTAssertEqual(controller.visibleFrame, replacementRect)
        XCTAssertTrue(window.ignoresMouseEvents)
        XCTAssertEqual(
            window.frame,
            ImageTranslationOverlayLayout(
                sourceRect: replacementRect,
                screenFrame: screen.frame,
                visibleFrame: screen.visibleFrame
            ).panelFrame
        )
        for handle in ImageTranslationRegionHandle.allCases {
            XCTAssertTrue(try XCTUnwrap(controller.handleWindow(for: handle)).isVisible, "\(handle)")
        }
    }

    @MainActor
    func testInteractiveRegionFrameProtectsHandlesFromOutsideClickDismissal() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        let controller = InPlaceImageTranslationWindowController(pasteboard: pasteboard)
        defer {
            controller.hide()
            pasteboard.releaseGlobally()
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let source = CGRect(
            x: screen.frame.midX - 150,
            y: screen.frame.midY - 60,
            width: 300,
            height: 120
        )
        let png = try solidPNG()
        controller.show(content: .init(
            state: .rendered(png, text: ImageTranslationText("Region")),
            sourceRect: source
        ))
        let interactive = try XCTUnwrap(controller.interactiveFrame)
        let frames = ImageTranslationRegionGeometry.handleFrames(
            in: source,
            screenFrame: screen.frame
        )
        XCTAssertEqual(interactive.union(source), interactive)
        for frame in frames.values {
            XCTAssertEqual(interactive.union(frame), interactive)
        }
        let topLeft = try XCTUnwrap(frames[.topLeft])
        let handlePoint = CGPoint(x: topLeft.minX + 0.25, y: topLeft.maxY - 0.25)
        XCTAssertFalse(try XCTUnwrap(controller.visibleFrame).insetBy(dx: -8, dy: -8).contains(handlePoint))
        XCTAssertFalse(ParagraphOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: handlePoint,
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [interactive]
        ))
        XCTAssertTrue(ParagraphOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: handlePoint,
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [controller.visibleFrame]
        ))
    }
}

@MainActor
@discardableResult
private func sendMouse(_ type: NSEvent.EventType, at point: CGPoint, to window: NSWindow) throws -> NSEvent {
    let event = try XCTUnwrap(NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
    ))
    window.sendEvent(event)
    return event
}

@MainActor
private func copyKeyEvent(in window: NSWindow, flags: NSEvent.ModifierFlags = .command) throws -> NSEvent {
    try XCTUnwrap(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: window.windowNumber, context: nil,
        characters: "c", charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8
    ))
}

@MainActor
private func regionHandleView(
    _ handle: ImageTranslationRegionHandle,
    in controller: InPlaceImageTranslationWindowController,
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> ImageTranslationRegionHandleView {
    let window = try XCTUnwrap(controller.handleWindow(for: handle), file: file, line: line)
    return try XCTUnwrap(window.contentView as? ImageTranslationRegionHandleView, file: file, line: line)
}

@MainActor
private func copyView(in window: NSWindow) -> ImageTranslationCopyView? {
    window.contentView?.subviews.compactMap { $0 as? ImageTranslationCopyView }.first
}

@MainActor
private func dragPanelFrame(for rect: CGRect, on screen: NSScreen) -> CGRect {
    ImageTranslationOverlayLayout(
        sourceRect: rect,
        screenFrame: screen.frame,
        visibleFrame: screen.visibleFrame,
        reservesStatus: false
    ).panelFrame
}

private func solidPNG() throws -> Data {
    try XCTUnwrap(NSBitmapImageRep(cgImage: makeSolidImage(red: 0, green: 1, blue: 0))
        .representation(using: .png, properties: [:]))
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

    private func decodedPixels(_ rendered: LocalImageRenderer.Output, original image: CGImage) throws -> (Int, Int) -> Pixel {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(rendered.data as CFData, nil))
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
    func testRenderedTextRequiresExplicitCopyAndUsesTextCursorAtRetinaScale() throws {
        let input = try image { x, y in
            (140..<150).contains(x) && (16..<32).contains(y % 48) ? self.white : self.black
        }
        let heading = "显示原文"
        let body = "这里👩🏻‍💻发生"
        let rendered = try XCTUnwrap(LocalImageRenderer.render(image: input, blocks: [
            .init(lineRects: [upper], translation: heading),
            .init(lineRects: [lower], translation: body),
        ]))
        let pasteboard = NSPasteboard.withUniqueName()
        let controller = InPlaceImageTranslationWindowController(pasteboard: pasteboard)
        defer {
            controller.hide()
            pasteboard.releaseGlobally()
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let rect = CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 96, height: 48)
        let state = InPlaceImageTranslationState.rendered(rendered.data, text: rendered.text)
        controller.show(content: .init(state: state, sourceRect: rect))
        let window = try XCTUnwrap(controller.window)
        let origin = window.convertPoint(fromScreen: rect.origin)
        let first = CGPoint(x: origin.x + 16, y: origin.y + 12)
        let view = try XCTUnwrap(window.contentView?.hitTest(first) as? ImageTranslationCopyView)
        let count = pasteboard.changeCount
        let blank = CGPoint(x: origin.x + 80, y: origin.y + 36)
        try sendMouse(.mouseMoved, at: first, to: window)
        XCTAssertEqual(NSCursor.current, .iBeam)
        XCTAssertNil(view.selectedRange)
        try sendMouse(.mouseMoved, at: blank, to: window)
        XCTAssertEqual(NSCursor.current, .arrow)
        try sendMouse(.leftMouseDown, at: blank, to: window)
        try sendMouse(.leftMouseUp, at: blank, to: window)
        XCTAssertNil(view.selectedRange)
        XCTAssertEqual(pasteboard.changeCount, count)

        let event = try sendMouse(.leftMouseDown, at: first, to: window)
        XCTAssertEqual(pasteboard.changeCount, count)
        try sendMouse(.leftMouseUp, at: first, to: window)
        XCTAssertNil(view.selectedRange)
        XCTAssertEqual(pasteboard.changeCount, count)
        XCTAssertFalse(try view.performKeyEquivalent(with: copyKeyEvent(in: window)))
        let contents = rendered.text.string as NSString
        func center(of character: String) throws -> CGPoint {
            let index = contents.range(of: character).location
            let box = try XCTUnwrap(rendered.text.boxes.first { NSLocationInRange(index, $0.range) })
            return CGPoint(x: origin.x + box.rect.midX / 2, y: origin.y + box.rect.midY / 2)
        }
        let start = try center(of: "发")
        let end = try center(of: "里")
        try sendMouse(.leftMouseDown, at: start, to: window)
        try sendMouse(.leftMouseDragged, at: end, to: window)
        let selection = contents.range(of: "里👩🏻‍💻发")
        XCTAssertEqual(view.selectedRange, selection)
        try sendMouse(.leftMouseUp, at: end, to: window)
        try sendMouse(.mouseMoved, at: blank, to: window)
        XCTAssertEqual(view.selectedRange, selection)
        XCTAssertEqual(NSCursor.current, .arrow)
        XCTAssertTrue(controller.hasFocusedSelection)
        XCTAssertFalse(try view.performKeyEquivalent(with: copyKeyEvent(in: window, flags: [.command, .shift])))
        XCTAssertFalse(try view.performKeyEquivalent(with: copyKeyEvent(in: window, flags: [])))
        XCTAssertEqual(pasteboard.changeCount, count)
        NSApp.sendEvent(try copyKeyEvent(in: window))
        XCTAssertEqual(pasteboard.string(forType: .string), "里👩🏻‍💻发")
        XCTAssertEqual(view.selectedRange, selection)
        let firstCopy = pasteboard.changeCount
        NSApp.sendEvent(try copyKeyEvent(in: window))
        XCTAssertGreaterThan(pasteboard.changeCount, firstCopy)

        let afterCopy = pasteboard.changeCount
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(controller.hasFocusedSelection)
        XCTAssertFalse(try view.performKeyEquivalent(with: copyKeyEvent(in: window)))
        view.copy(nil)
        XCTAssertEqual(pasteboard.changeCount, afterCopy)

        let emoji = try center(of: "👩🏻‍💻")
        let emojiStart = CGPoint(x: emoji.x - 2, y: emoji.y)
        let emojiEnd = CGPoint(x: emoji.x + 2, y: emoji.y)
        try sendMouse(.leftMouseDown, at: emojiStart, to: window)
        try sendMouse(.leftMouseDragged, at: emojiEnd, to: window)
        try sendMouse(.leftMouseUp, at: emojiEnd, to: window)
        XCTAssertEqual(view.selectedRange, contents.range(of: "👩🏻‍💻"))
        XCTAssertEqual(pasteboard.changeCount, afterCopy)
        NSApp.sendEvent(try copyKeyEvent(in: window))
        XCTAssertEqual(pasteboard.string(forType: .string), "👩🏻‍💻")

        let top = try center(of: "原")
        try sendMouse(.leftMouseDown, at: top, to: window)
        try sendMouse(.leftMouseDragged, at: end, to: window)
        try sendMouse(.leftMouseUp, at: end, to: window)
        XCTAssertEqual(pasteboard.string(forType: .string), "👩🏻‍💻")
        NSApp.sendEvent(try copyKeyEvent(in: window))
        XCTAssertEqual(pasteboard.string(forType: .string), "原文\n这里")
        let selectionMenu = try XCTUnwrap(view.menu(for: event))
        XCTAssertEqual(selectionMenu.items.map(\.title), [L("Copy"), L("Copy All Translations")])
        pasteboard.clearContents()
        selectionMenu.performActionForItem(at: 0)
        XCTAssertEqual(pasteboard.string(forType: .string), "原文\n这里")
        try sendMouse(.leftMouseDown, at: first, to: window)
        try sendMouse(.leftMouseUp, at: first, to: window)
        XCTAssertNil(view.selectedRange)
        XCTAssertEqual(pasteboard.string(forType: .string), "原文\n这里")
        let menu = try XCTUnwrap(view.menu(for: event))
        XCTAssertEqual(menu.items.map(\.title), [L("Copy Translation"), L("Copy All Translations")])
        menu.performActionForItem(at: 0)
        XCTAssertEqual(pasteboard.string(forType: .string), body)
        menu.performActionForItem(at: 1)
        XCTAssertEqual(pasteboard.string(forType: .string), "\(heading)\n\(body)")
        try sendMouse(.leftMouseDown, at: start, to: window)
        try sendMouse(.leftMouseDragged, at: end, to: window)
        let copyEvent = try copyKeyEvent(in: window)
        controller.hide()
        view.mouseUp(with: event)
        XCTAssertNil(view.selectedRange)
        XCTAssertFalse(view.performKeyEquivalent(with: copyEvent))
        XCTAssertEqual(pasteboard.string(forType: .string), "\(heading)\n\(body)")
    }

    @MainActor
    func testDraggingPastAShortLineStopsAtItsLastCharacter() throws {
        let input = try image { x, y in
            (140..<150).contains(x) && (16..<32).contains(y % 48) ? self.white : self.black
        }
        let output = try XCTUnwrap(LocalImageRenderer.render(image: input, blocks: [
            .init(lineRects: [upper], translation: "从印地语翻译"),
            .init(lineRects: [lower], translation: "译文。"),
        ]))
        let pasteboard = NSPasteboard.withUniqueName()
        let controller = InPlaceImageTranslationWindowController(pasteboard: pasteboard)
        defer {
            controller.hide()
            pasteboard.releaseGlobally()
        }
        let screen = try XCTUnwrap(NSScreen.main)
        let rect = CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 192, height: 96)
        let state = InPlaceImageTranslationState.rendered(output.data, text: output.text)
        controller.show(content: .init(state: state, sourceRect: rect))
        let window = try XCTUnwrap(controller.window)
        let origin = window.convertPoint(fromScreen: rect.origin)
        let start = CGPoint(x: origin.x + 55, y: origin.y + 24)
        let end = CGPoint(x: origin.x + 180, y: origin.y + 24)
        try sendMouse(.leftMouseDown, at: start, to: window)
        try sendMouse(.leftMouseDragged, at: end, to: window)
        try sendMouse(.leftMouseUp, at: end, to: window)
        XCTAssertNil(pasteboard.string(forType: .string))
        XCTAssertEqual(copyView(in: window)?.selectedRange, (output.text.string as NSString).range(of: "文。"))

        let view = try XCTUnwrap(window.contentView)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "Image translation text selection"
        attachment.lifetime = .keepAlways
        add(attachment)
        NSApp.sendEvent(try copyKeyEvent(in: window))
        XCTAssertEqual(pasteboard.string(forType: .string), "文。")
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
        XCTAssertEqual(png.text.string, "见@t3详情")
        XCTAssertTrue(png.text.boxes.allSatisfy { $0.rect.minY >= 60 })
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
        let translation = "请调整字号并检查换行"
        let rendered = try XCTUnwrap(LocalImageRenderer.render(
            image: input, blocks: [.init(lineRects: [upper, lower], translation: translation)]
        ))
        XCTAssertEqual(rendered.text.string, translation)
        XCTAssertEqual(rendered.text.boxes.map(\.range.location), Array(0..<translation.utf16.count))
        XCTAssertTrue(rendered.text.boxes.allSatisfy { $0.block == NSRange(location: 0, length: translation.utf16.count) })
        let color = try decodedPixels(rendered, original: input)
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
        XCTAssertEqual(data.text.string, block.translation)
        XCTAssertTrue(data.text.boxes.contains { $0.rect.midX > 48 && $0.rect.midY < 32 })
        XCTAssertTrue(data.text.boxes.allSatisfy { $0.rect.minX >= 16 && $0.rect.maxY <= 84 })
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
        XCTAssertEqual(data.text.string, "OK")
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
        XCTAssertEqual(data.text.string, "OK")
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
            XCTAssertEqual(data.text.string, "韩语\n原文\n谢谢！")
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
