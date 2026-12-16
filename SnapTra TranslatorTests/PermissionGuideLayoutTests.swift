import CoreGraphics
import XCTest
@testable import SnapTra_Translator

final class PermissionGuideLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 40, width: 1200, height: 800)
    private let panel = CGSize(width: 300, height: 100)

    func testCentersBelowAtExactVisibleFrameBoundary() {
        let settings = CGRect(x: 300, y: 148, width: 600, height: 540)
        let frame = PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: [screen])
        XCTAssertEqual(frame, CGRect(x: 450, y: 40, width: 300, height: 100))
    }

    func testUsesAvailableSideWhenBottomWouldCoverDock() {
        for x: CGFloat in [100, 500] {
            let settings = CGRect(x: x, y: 147, width: 600, height: 540)
            let frame = PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: [screen])
            let expectedX = x == 100 ? settings.maxX + 8 : settings.minX - panel.width - 8
            XCTAssertEqual(frame, CGRect(x: expectedX, y: 367, width: 300, height: 100))
        }
    }

    func testUsesTopWhenNeitherSideFits() {
        let settings = CGRect(x: 300, y: 70, width: 600, height: 540)
        let frame = PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: [screen])
        XCTAssertEqual(frame, CGRect(x: 450, y: 618, width: 300, height: 100))
    }

    func testStraddlingWindowPrefersLargerIntersectionAndClampsToNegativeDisplay() {
        let external = CGRect(x: -1440, y: -250, width: 1440, height: 1050)
        let settings = CGRect(x: -360, y: 80, width: 600, height: 540)
        let frame = PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: [screen, external])
        XCTAssertEqual(frame, CGRect(x: -300, y: -28, width: 300, height: 100))
    }

    func testStraddlingWindowCanUseSecondDisplayWhenFirstIsFull() {
        let external = CGRect(x: -1440, y: -250, width: 1440, height: 1050)
        let settings = CGRect(x: -200, y: 40, width: 1200, height: 800)
        let frame = PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: [screen, external])
        XCTAssertEqual(frame, CGRect(x: -300, y: -68, width: 300, height: 100))
    }

    func testDoesNotCoverSettingsOrMoveToUnrelatedDisplay() {
        let other = CGRect(x: 1200, y: 0, width: 1200, height: 800)
        let small = CGRect(x: 0, y: 0, width: 280, height: 800)
        let settings = CGRect(x: 0, y: 300, width: 280, height: 300)
        XCTAssertNil(PermissionGuideLayout.frame(for: screen, panelSize: panel, visibleFrames: [screen, other]))
        XCTAssertNil(PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: [small]))
        XCTAssertNil(PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: [other]))
        XCTAssertNil(PermissionGuideLayout.frame(for: settings, panelSize: panel, visibleFrames: []))
    }
}
