import AppKit
import XCTest
@testable import SnapTra_Translator

@MainActor
final class PermissionGuideTests: XCTestCase {
    func testGuidanceMatchesSystemVersion() {
        let screen = PermissionGuideTarget.screenRecording
        let selection = PermissionGuideTarget.accessibility
        for major in [14, 15, 26] {
            let version = OperatingSystemVersion(majorVersion: major, minorVersion: 0, patchVersion: 0)
            XCTAssertEqual(screen.destination(on: version), .recordingList)
            XCTAssertEqual(selection.destination(on: version), .accessibility)
        }
        let prior = OperatingSystemVersion(majorVersion: 27, minorVersion: 2, patchVersion: 1)
        XCTAssertEqual(screen.destination(on: prior), .recordingList)
        XCTAssertEqual(selection.destination(on: prior), .deviceControl)
        for version in [
            OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0),
            OperatingSystemVersion(majorVersion: 28, minorVersion: 0, patchVersion: 0),
        ] {
            XCTAssertEqual(screen.destination(on: version), .recordingPicker)
            XCTAssertEqual(selection.destination(on: version), .appSelection)
        }
    }

    func testWindowFilterUsesOnlySettingsPIDAndIgnoresSmallPanelsAndOtherLayers() {
        func window(_ pid: pid_t, _ rect: CGRect, layer: Int = 0, alpha: Double = 1) -> [String: Any] {
            [
                kCGWindowOwnerPID as String: NSNumber(value: pid),
                kCGWindowLayer as String: layer,
                kCGWindowAlpha as String: alpha,
                kCGWindowBounds as String: rect.dictionaryRepresentation,
            ]
        }
        let main = CGRect(x: -750, y: 120, width: 720, height: 680)
        let other = CGRect(x: 0, y: 0, width: 1440, height: 960)
        let unrelated = [
            window(200, other), window(100, other, layer: 3), window(100, other, alpha: 0),
            window(100, CGRect(x: 0, y: 0, width: 190, height: 90)),
        ]
        XCTAssertNil(PermissionGuide.mainWindowBounds(in: unrelated, pid: 100))
        let sheet = window(100, CGRect(x: -600, y: 130, width: 450, height: 320))
        let windows = unrelated + [sheet, window(100, main)]
        XCTAssertEqual(PermissionGuide.mainWindowBounds(in: windows, pid: 100), main)
    }

    func testDropProvidesRunningBundleFileURLInsteadOfOnlyAnImage() {
        let frame = CGRect(x: 0, y: 0, width: 52, height: 52)
        let item = PermissionDragSource.draggingItem(image: NSImage(size: frame.size), frame: frame)
        XCTAssertEqual(item.item as? URL, Bundle.main.bundleURL)
        XCTAssertTrue((item.item as? URL)?.isFileURL == true)
        XCTAssertEqual(item.draggingFrame, frame)
        XCTAssertTrue(PermissionDragSource().acceptsFirstMouse(for: nil))
    }

    func testGrantEndsOnlyTheCurrentGuideAndPublishesOnce() async {
        let granted = expectation(description: "active target granted")
        let guide = PermissionGuide { $0 == .accessibility }
        guide.start(.screenRecording) { XCTFail("superseded request") }
        guide.start(.accessibility) {
            XCTAssertNil(guide.target)
            granted.fulfill()
        }
        await fulfillment(of: [granted], timeout: 2)
        XCTAssertNil(guide.target)
    }

    func testDismissalCancelsPendingCheck() async {
        let guide = PermissionGuide { _ in
            XCTFail("no preflight after dismissal")
            return false
        }
        guide.start(.accessibility) { XCTFail("dismissal must not grant permission") }
        guide.stop()
        await Task.yield()
        XCTAssertNil(guide.target)
    }

    func testOtherPermissionDoesNotDismissGuide() {
        let screenOnly = PermissionStatus(screenRecording: true, accessibility: false)
        let selectionOnly = PermissionStatus(screenRecording: false, accessibility: true)
        XCTAssertTrue(PermissionGuideTarget.screenRecording.isGranted(in: screenOnly))
        XCTAssertFalse(PermissionGuideTarget.accessibility.isGranted(in: screenOnly))
        XCTAssertTrue(PermissionGuideTarget.accessibility.isGranted(in: selectionOnly))
        XCTAssertFalse(PermissionGuideTarget.screenRecording.isGranted(in: selectionOnly))
    }

    func testPanelDoesNotActivateOrJoinEverySpace() {
        let panel = PermissionGuidePanel(destination: .recordingList, close: {})
        let number = panel.windowNumber
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertTrue(CaptureExclusionRegistry.shared.snapshot().windowNumbers.contains(number))
        panel.close()
        XCTAssertFalse(CaptureExclusionRegistry.shared.snapshot().windowNumbers.contains(number))
    }

    func testPanelFollowsWindowAndIconReceivesFirstDrag() throws {
        let panel = PermissionGuidePanel(destination: .recordingList, close: {})
        defer { panel.close() }
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let settings = CGRect(x: 300, y: 300, width: 700, height: 550)
        panel.follow(settings, visibleFrames: [screen])
        let initial = panel.frame
        XCTAssertEqual(initial.midX, settings.midX, accuracy: 1)
        XCTAssertEqual(initial.maxY, settings.minY - 8, accuracy: 1)
        panel.follow(settings.offsetBy(dx: 120, dy: -50), visibleFrames: [screen])
        XCTAssertEqual(panel.frame, initial.offsetBy(dx: 120, dy: -50))

        let view = try XCTUnwrap(panel.contentView)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.acceptsFirstMouse(for: nil))
        let hit = view.hitTest(CGPoint(x: 40, y: view.bounds.midY))
        XCTAssertTrue(hit is PermissionDragSource)

        panel.follow(screen, visibleFrames: [screen])
        XCTAssertFalse(panel.isVisible)
    }
}
