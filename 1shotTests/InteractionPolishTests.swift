import AppKit
import XCTest
@testable import OneShot

/// 引导、悬停提示、完成提示位置、贴图恢复。
@MainActor
final class InteractionPolishTests: XCTestCase {
    // MARK: 使用指南

    func testOnboardingShowsForNewUsersOnly() {
        typealias Controller = OnboardingWindowController
        XCTAssertTrue(Controller.shouldShowAtLaunch(stage: .notShown, hasScreenRecordingAccess: false), "新装：显示")
        XCTAssertFalse(Controller.shouldShowAtLaunch(stage: .notShown, hasScreenRecordingAccess: true), "老用户升级：不打扰")
        XCTAssertTrue(Controller.shouldShowAtLaunch(stage: .shown, hasScreenRecordingAccess: true), "授权后重启：接着显示")
        XCTAssertFalse(Controller.shouldShowAtLaunch(stage: .done, hasScreenRecordingAccess: false))
    }

    // MARK: 悬停提示

    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let tipSize = CGSize(width: 80, height: 24)

    func testTipGoesBelowBarByDefault() {
        let bar = CGRect(x: 400, y: 300, width: 600, height: 40)
        let button = CGRect(x: 500, y: 305, width: 30, height: 30)
        let frame = HoverTip.frame(size: tipSize, button: button, bar: bar, siblings: [], screen: screen)
        XCTAssertEqual(frame.maxY, bar.minY - 6)
        XCTAssertEqual(frame.midX, button.midX)
    }

    func testTipAvoidsStylePanelBelowToolbar() {
        let bar = CGRect(x: 400, y: 300, width: 600, height: 40)
        let stylePanel = CGRect(x: 400, y: 258, width: 300, height: 36)
        let button = CGRect(x: 500, y: 305, width: 30, height: 30)
        let frame = HoverTip.frame(size: tipSize, button: button, bar: bar, siblings: [stylePanel], screen: screen)
        XCTAssertEqual(frame.minY, bar.maxY + 6, "下方是属性条：提示放到上方")
    }

    func testTipFlipsAboveAtScreenBottomAndStaysOnScreen() {
        let bar = CGRect(x: 0, y: 4, width: 600, height: 40)
        let button = CGRect(x: 5, y: 9, width: 30, height: 30)
        let frame = HoverTip.frame(size: tipSize, button: button, bar: bar, siblings: [], screen: screen)
        XCTAssertEqual(frame.minY, bar.maxY + 6)
        XCTAssertGreaterThanOrEqual(frame.minX, screen.minX)
    }

    func testToolbarButtonsCarryInstantTips() {
        let toolbar = ToolbarView(groups: [[.rectangle, .done]])
        XCTAssertEqual(toolbar.tip(for: .rectangle), ToolbarItem.rectangle.toolTip)
        toolbar.setToolTip("关闭贴图", for: .done)
        XCTAssertEqual(toolbar.tip(for: .done), "关闭贴图")
    }

    // MARK: 滚轮调粗细

    func testWheelStepsOneLevelPerNotchInPhysicalDirection() {
        var stepper = ScrollStepper()
        XCTAssertEqual(stepper.steps(deltaY: 1, precise: false, invertedFromDevice: false), 1, "往上滚：变粗")
        XCTAssertEqual(stepper.steps(deltaY: -1, precise: false, invertedFromDevice: false), -1)
        XCTAssertEqual(stepper.steps(deltaY: -1, precise: false, invertedFromDevice: true), 1, "自然滚动：方向按物理方向")
        XCTAssertEqual(stepper.steps(deltaY: 9, precise: false, invertedFromDevice: false), 1, "带加速的一格也只走一档")
    }

    func testTrackpadAccumulatesBeforeStepping() {
        var stepper = ScrollStepper()
        var total = 0
        for _ in 0..<5 { total += stepper.steps(deltaY: 10, precise: true, invertedFromDevice: false) }
        XCTAssertEqual(total, 1, "滑过 50pt：只走一档")
        XCTAssertEqual(stepper.steps(deltaY: -25, precise: true, invertedFromDevice: false), 0, "换方向从头累计")
        XCTAssertEqual(stepper.steps(deltaY: -10, precise: true, invertedFromDevice: false), -1)
    }

    func testSizeLevelSteppingStopsAtEnds() {
        XCTAssertEqual(SizeLevel.medium.stepped(by: 1), .large)
        XCTAssertEqual(SizeLevel.large.stepped(by: 1), .large)
        XCTAssertEqual(SizeLevel.small.stepped(by: -1), .small)
    }

    func testScrollChangesSizeOfToolAndSelectedShape() throws {
        let testDefaults = TestDefaults()
        defer { testDefaults.cleanUp() }
        let controller = AnnotationController(styles: StyleStore(defaults: testDefaults.defaults))
        defer { controller.reset() }
        XCTAssertFalse(controller.stepSize(by: 1), "没选工具：不处理")
        controller.toggle(.rectangle)
        XCTAssertTrue(controller.stepSize(by: 1))
        XCTAssertEqual(controller.currentStyle?.size, .large)
        XCTAssertFalse(controller.stepSize(by: 1), "已经最粗")
        controller.toggle(.spotlight)
        XCTAssertFalse(controller.stepSize(by: -1), "高亮没有粗细")
    }

    // MARK: 更多颜色

    func testCustomColorRoundTripsThroughStyleAndStore() {
        let testDefaults = TestDefaults()
        defer { testDefaults.cleanUp() }
        let store = StyleStore(defaults: testDefaults.defaults)
        var style = store.style(for: .arrow)
        XCTAssertNil(style.customColor)
        let teal = PaletteColor(0x1ABC9C)
        style.setColor(teal)
        XCTAssertEqual(style.colorIndex, Palette.customIndex)
        XCTAssertEqual(style.color, teal)
        store.setStyle(style, for: .arrow)
        XCTAssertEqual(store.style(for: .arrow).color, teal)

        // 换回预设颜色：自定义的那个还记着。
        style.setColor(Palette.colors[4])
        XCTAssertEqual(style.colorIndex, 4)
        XCTAssertEqual(style.customColor, teal)

        // 图形反推样式：不在预设里的颜色算「更多颜色」。
        let shape = RectangleShape(rect: CGRect(x: 0, y: 0, width: 10, height: 10), color: teal, lineWidth: 4)
        XCTAssertEqual(shape.style.colorIndex, Palette.customIndex)
        XCTAssertEqual(shape.restyled(shape.style).style.color, teal)
    }

    func testPickingCustomColorAppliesToToolAndSelectedShape() throws {
        let testDefaults = TestDefaults()
        defer { testDefaults.cleanUp() }
        let controller = AnnotationController(styles: StyleStore(defaults: testDefaults.defaults))
        defer { controller.reset() }
        let pink = Palette.extended[9]
        controller.toggle(.rectangle)
        controller.stylePanel(controller.stylePanel, didSelectCustomColor: pink)
        XCTAssertEqual(controller.currentStyle?.color, pink)
    }

    func testExtendedPaletteAndGridHitTesting() {
        XCTAssertEqual(Palette.extended.count, 50)
        XCTAssertEqual(Set(Palette.extended).count, 50, "没有重复的颜色")
        XCTAssertEqual(PaletteColor(Palette.extended[13].hex), Palette.extended[13], "可以按 0xRRGGBB 存取")
        for index in [0, 9, 10, 49] {
            let frame = ColorGridView.cellFrame(at: index)
            XCTAssertEqual(ColorGridView.index(at: CGPoint(x: frame.midX, y: frame.midY)), index)
        }
        XCTAssertNil(ColorGridView.index(at: CGPoint(x: 1, y: 1)), "边距里不算")
        XCTAssertNil(ColorGridView.index(at: CGPoint(x: ColorGridView.size.width + 5, y: 20)))
    }

    func testColorGridOpensBelowBarOrFlipsAbove() {
        let size = ColorGridView.size
        let bar = CGRect(x: 400, y: 300, width: 300, height: 36)
        let button = CGRect(x: 660, y: 305, width: 26, height: 26)
        XCTAssertEqual(ColorGridPopup.frame(size: size, button: button, bar: bar, screen: screen).maxY, bar.minY - 6)
        let low = CGRect(x: 400, y: 20, width: 300, height: 36)
        XCTAssertEqual(ColorGridPopup.frame(size: size, button: button, bar: low, screen: screen).minY, low.maxY + 6)
    }

    // MARK: 历史预览

    func testSpaceTogglesPreviewOfHoveredItem() {
        let state = HistoryPreviewState()
        XCTAssertFalse(state.togglePreview(), "光标下没有截图：不处理")
        let url = URL(fileURLWithPath: "/tmp/a.png")
        state.hoveredURL = url
        XCTAssertTrue(state.togglePreview())
        XCTAssertEqual(state.previewURL, url)
        state.hoveredURL = nil
        XCTAssertTrue(state.togglePreview(), "正在预览：再按空格关闭")
        XCTAssertNil(state.previewURL)
    }

    // MARK: 完成提示

    func testToastSitsAtBottomCenterOfVisibleFrame() {
        let visible = CGRect(x: 1440, y: 80, width: 1920, height: 1000)
        let frame = Toast.frame(size: CGSize(width: 200, height: 40), visibleFrame: visible)
        XCTAssertEqual(frame.midX, visible.midX)
        XCTAssertEqual(frame.minY, visible.minY + Toast.bottomMargin)
    }

    // MARK: 贴图恢复

    private func image(width: Int, height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    func testClosedPinReportsItsStateOnce() throws {
        let pin = PinWindow(image: image(width: 400, height: 240), frame: CGRect(x: 300, y: 300, width: 200, height: 120))
        var closed: [PinManager.ClosedPin] = []
        pin.onClose = { closed.append($0) }
        pin.setZoom(2, anchor: .zero)
        pin.close()
        pin.close()
        XCTAssertEqual(closed.count, 1, "重复关闭只回调一次")
        let record = try XCTUnwrap(closed.first)
        XCTAssertEqual(record.size, CGSize(width: 200, height: 120))
        XCTAssertEqual(record.zoom, 2)
        XCTAssertEqual(record.frame, CGRect(x: 300, y: 300, width: 400, height: 240))
        XCTAssertFalse(record.wasAnnotated)
    }

    func testAnnotatedPinKeepsAnnotationsWhenClosed() throws {
        let original = image(width: 400, height: 240)
        let pin = PinWindow(image: original, frame: CGRect(x: 300, y: 300, width: 200, height: 120))
        var closed: PinManager.ClosedPin?
        pin.onClose = { closed = $0 }
        pin.text = "原文"
        pin.toggleEditor()
        let editor = try XCTUnwrap(pin.editor)
        editor.annotations.debugAppend(RectangleShape(rect: CGRect(x: 20, y: 20, width: 100, height: 60),
                                                      color: Palette.colors[0], lineWidth: 4))
        pin.close()
        let record = try XCTUnwrap(closed)
        XCTAssertTrue(record.wasAnnotated)
        XCTAssertFalse(record.image === original, "关闭时的图片已经合成了标注")
        XCTAssertNil(record.text, "有标注后复制的是图片，不再是原文字")
    }

    func testHoverButtonsHiddenUntilPointerIsInside() {
        let pin = PinWindow(image: image(width: 400, height: 240), frame: CGRect(x: 300, y: 300, width: 200, height: 120))
        defer { pin.close() }
        XCTAssertTrue(pin.pinView.hoverBar.isHidden)
        XCTAssertEqual(pin.pinView.hoverBar.frame.maxX, pin.pinView.bounds.maxX - PinHoverBar.inset)
        XCTAssertEqual(pin.pinView.hoverBar.frame.maxY, pin.pinView.bounds.maxY - PinHoverBar.inset)
    }
}
