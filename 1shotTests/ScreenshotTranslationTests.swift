import AppKit
import XCTest
@testable import OneShot

final class ScreenshotTranslationTests: XCTestCase {
    private let box = CGRect(x: 0.1, y: 0.65, width: 0.7, height: 0.25)

    func testDirectionAndPositionForMixedContent() throws {
        let english = RecognizedLine(text: "Save", box: box)
        let number = RecognizedLine(text: "123.45%", box: box)
        let chinese = RecognizedLine(text: "检查 API Key", box: CGRect(x: 0, y: 0, width: 0.5, height: 0.1))
        let mixed = try XCTUnwrap(ScreenshotTranslation([english, number, chinese]))
        XCTAssertFalse(mixed.fromChinese)
        XCTAssertEqual(mixed.lines, [english])
        let plan = try XCTUnwrap(ScreenshotTranslation([chinese, number]))
        XCTAssertTrue(plan.fromChinese)
        XCTAssertEqual(plan.lines, [chinese])
        XCTAssertNil(ScreenshotTranslation([number]))
        XCTAssertNil(ScreenshotTranslation([]))
    }

    func testRenderingKeepsTextInUpperBoxOnLightAndDarkBackgrounds() async throws {
        for shade in [0.0, 1.0] {
            let image = ImageExporterTests.solidImage(width: 200, height: 100, color: CGColor(gray: shade, alpha: 1))
            let lines = [RecognizedLine(text: "翻译", box: box)]
            let output = try await TranslationRenderer.render(image, lines: lines)
            XCTAssertEqual(output.width, image.width)
            XCTAssertEqual(output.height, image.height)
            let data = try XCTUnwrap(output.dataProvider?.data)
            let bytes = try XCTUnwrap(CFDataGetBytePtr(data))
            var contrastingPixels = 0
            for y in 0..<output.height {
                for x in 0..<output.width {
                    let value = bytes[y * output.bytesPerRow + x * 4]
                    if abs(Int(value) - Int(shade * 255)) > 128 {
                        XCTAssertTrue((10..<35).contains(y) && (20..<160).contains(x))
                        contrastingPixels += 1
                    }
                }
            }
            XCTAssertGreaterThan(contrastingPixels, 50)
        }
    }

    @MainActor
    func testButtonAndShortcut() throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command, .shift],
                                                  timestamp: 0, windowNumber: 0, context: nil, characters: "R",
                                                  charactersIgnoringModifiers: "R", isARepeat: false, keyCode: 15))
        let toolbar = OverlayController().toolbar
        toolbar.isHidden = false
        if #available(macOS 15.0, *) {
            XCTAssertEqual(OverlayCommand(keyEquivalent: event), .translate)
            XCTAssertNotNil(ToolbarButton.image(for: .translate))
            XCTAssertEqual(toolbar.tip(for: .translate), ToolbarItem.translate.toolTip)
            let progress = NSView(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
            toolbar.showTranslationProgress(progress, translated: false)
            let button = try XCTUnwrap(progress.superview as? ToolbarButton)
            XCTAssertTrue(button.hitTest(CGPoint(x: button.frame.midX, y: button.frame.midY)) === button)
            progress.removeFromSuperview()
            toolbar.showTranslationProgress(nil, translated: true)
            XCTAssertEqual(toolbar.tip(for: .translate), "显示原图（⇧⌘R）")
        } else {
            XCTAssertNil(OverlayCommand(keyEquivalent: event))
            XCTAssertNil(toolbar.tip(for: .translate))
        }
    }
}
