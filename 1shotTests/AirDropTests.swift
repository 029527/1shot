import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import OneShot

@MainActor
final class AirDropTests: XCTestCase {
    private func makePin() -> PinWindow {
        let image = ImageExporterTests.solidImage(width: 400, height: 200, color: CGColor(gray: 1, alpha: 1))
        return PinWindow(image: image, frame: CGRect(x: 10, y: 10, width: 200, height: 100))
    }

    func testButtonsAndMenu() throws {
        let pin = makePin()
        defer { pin.close() }
        let bar = pin.pinView.hoverBar
        let button = bar.airDropButton
        XCTAssertTrue(button.target === pin)
        XCTAssertEqual(button.action, #selector(PinWindow.airDropImage(_:)))
        XCTAssertNotNil(button.image)
        XCTAssertEqual(button.tip, "通过 AirDrop 发送")
        XCTAssertLessThanOrEqual(bar.frame.width + 2 * PinHoverBar.inset, PinHoverBar.minimumPinSize.width)
        XCTAssertTrue(pin.makeContextMenu().items.contains { $0.action == button.action && $0.target === pin })

        pin.toggleEditor()
        let editor = try XCTUnwrap(pin.editor)
        for toolbar in [OverlayController().toolbar, editor.toolbar] {
            XCTAssertEqual(toolbar.tip(for: .airDrop), button.tip)
            let item = try XCTUnwrap(toolbar.subviews.compactMap { $0 as? ToolbarButton }.first { $0.item == .airDrop })
            XCTAssertTrue(item.image?.isTemplate == true)
            XCTAssertFalse(item.item.isDrawingTool)
        }
    }

    func testCancellationReleasesServiceAndAllowsRetry() {
        let share = AirDropShare()
        let service = TestService(title: "Test", image: NSImage(size: .zero), alternateImage: nil) {}
        let pin = makePin()
        defer { pin.close() }
        var results: [Bool] = []
        share.share(pin.image, near: pin.frame, service: service) { results.append($0) }
        XCTAssertTrue(share.isSharing)
        XCTAssertTrue(service.delegate === share)
        XCTAssertTrue(service.items.first is NSItemProvider)
        share.sharingService(service, didFailToShareItems: service.items, error: CocoaError(.userCancelled))
        XCTAssertEqual(results, [false])
        XCTAssertFalse(share.isSharing)
        XCTAssertNil(service.delegate)

        share.share(pin.image, near: pin.frame, service: service) { results.append($0) }
        share.sharingService(service, didShareItems: service.items)
        XCTAssertEqual(results, [false, true])
        XCTAssertFalse(share.isSharing)
    }

    func testShareItemKeepsAnnotationAtOriginalResolution() async throws {
        let pin = makePin()
        defer { pin.close() }
        pin.toggleEditor()
        let editor = try XCTUnwrap(pin.editor)
        editor.annotations.debugAppend(RectangleShape(rect: CGRect(x: 20, y: 15, width: 100, height: 60),
                                                      color: PaletteColor(0xFF0000), lineWidth: 4))
        pin.toggleEditor()
        pin.setZoom(0.5)
        let item = AirDropShare.item(for: try XCTUnwrap(pin.composedImage))
        XCTAssertEqual(item.registeredTypeIdentifiers, [UTType.png.identifier])
        XCTAssertTrue(item.suggestedName?.hasSuffix(".png") == true)
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            item.loadDataRepresentation(forTypeIdentifier: UTType.png.identifier) { data, error in
                if let data { continuation.resume(returning: data) }
                else { continuation.resume(throwing: error ?? FileSaverError.encodingFailed) }
            }
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(rep.pixelsWide, 400)
        XCTAssertEqual(rep.pixelsHigh, 200)
        let edge = try XCTUnwrap(rep.colorAt(x: 40, y: 100)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(edge.redComponent, 0.8)
        XCTAssertLessThan(edge.greenComponent, 0.2)
    }
}

/// 截住系统调用，测试不会弹出选择器或向附近设备发送内容。
private final class TestService: NSSharingService {
    var items: [Any] = []
    override func canPerform(withItems items: [Any]?) -> Bool { true }
    override func perform(withItems items: [Any]) { self.items = items }
}
