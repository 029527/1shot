import AppKit
import XCTest
@testable import OneShot

final class MenuBarIconTests: XCTestCase {
    /// 14 英寸 MacBook Pro：1512 宽，刘海两侧可用区域各 663.5。
    private let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
    private let left = NSRect(x: 0, y: 950, width: 663.5, height: 32)
    private let right = NSRect(x: 848.5, y: 950, width: 663.5, height: 32)

    private func obscured(x: CGFloat, orderedIn: Bool = true, notch: Bool = true) -> Bool {
        StatusBarController.isObscured(windowFrame: NSRect(x: x, y: 950, width: 32, height: 32),
                                       isOrderedIn: orderedIn, screenFrame: screen,
                                       topLeftArea: notch ? left : nil, topRightArea: notch ? right : nil)
    }

    func testIconRightOfNotchIsVisible() {
        XCTAssertFalse(obscured(x: 1200))
    }

    func testIconBehindNotchIsObscured() {
        XCTAssertTrue(obscured(x: 740))
        XCTAssertFalse(obscured(x: 740, notch: false))
    }

    func testIconOffScreenOrOrderedOutIsObscured() {
        XCTAssertTrue(obscured(x: -100))
        XCTAssertTrue(obscured(x: 1200, orderedIn: false))
        XCTAssertTrue(StatusBarController.isObscured(windowFrame: nil, isOrderedIn: true, screenFrame: screen,
                                                     topLeftArea: left, topRightArea: right))
    }
}
