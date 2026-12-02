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

    // MARK: 打开 1shot 时的入口

    func testReopenUsesMenuBarOnlyWhenIconIsUsable() {
        XCTAssertEqual(OpenEntry.onReopen(showsIcon: true, iconObscured: false), .menuBarMenu)
        XCTAssertEqual(OpenEntry.onReopen(showsIcon: false, iconObscured: false), .settings, "图标关掉了：打开设置")
        XCTAssertEqual(OpenEntry.onReopen(showsIcon: true, iconObscured: true), .settings, "图标被挤掉看不见：打开设置")
    }

    func testLaunchShowsSettingsOnlyWhenUserOpensWithIconHidden() {
        XCTAssertEqual(OpenEntry.onLaunch(showsIcon: false, launchedAtLogin: false, relaunched: false, showingGuide: false), .settings)
        XCTAssertEqual(OpenEntry.onLaunch(showsIcon: true, launchedAtLogin: false, relaunched: false, showingGuide: false), .none)
        XCTAssertEqual(OpenEntry.onLaunch(showsIcon: false, launchedAtLogin: true, relaunched: false, showingGuide: false), .none,
                       "开机自动启动不弹窗口")
        XCTAssertEqual(OpenEntry.onLaunch(showsIcon: false, launchedAtLogin: false, relaunched: true, showingGuide: false), .none,
                       "更新、切换语言后的自动重启不弹窗口")
        XCTAssertEqual(OpenEntry.onLaunch(showsIcon: false, launchedAtLogin: false, relaunched: false, showingGuide: true), .none,
                       "使用指南已经在显示")
    }

    func testRelaunchMarkerIsConsumedOnceAndExpires() {
        let testDefaults = TestDefaults()
        defer { testDefaults.cleanUp() }
        let defaults = testDefaults.defaults
        let now = Date()
        XCTAssertFalse(AppRelauncher.consumeRelaunchMarker(defaults: defaults, now: now))
        AppRelauncher.markRelaunch(defaults: defaults, now: now)
        XCTAssertTrue(AppRelauncher.consumeRelaunchMarker(defaults: defaults, now: now.addingTimeInterval(3)))
        XCTAssertFalse(AppRelauncher.consumeRelaunchMarker(defaults: defaults, now: now.addingTimeInterval(4)), "只用一次")
        AppRelauncher.markRelaunch(defaults: defaults, now: now)
        XCTAssertFalse(AppRelauncher.consumeRelaunchMarker(defaults: defaults,
                                                           now: now.addingTimeInterval(AppRelauncher.markerLifetime + 1)),
                       "太久以前的标记（比如重启失败）不算")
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

    // MARK: 直接截图（整屏 / 当前窗口 / 上次区域）

    private let screens = [CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 1000, y: 0, width: 1920, height: 1080)]

    func testFullScreenUsesScreenUnderPointer() throws {
        let target = try XCTUnwrap(InstantCapture.target(for: .fullScreen, screens: screens, windows: [], frontPID: nil,
                                                         mouse: CGPoint(x: 1500, y: 300), lastRegion: nil))
        XCTAssertEqual(target.screen, 1)
        XCTAssertEqual(target.rect, screens[1])
        // 光标在所有屏幕外面（屏幕边缘）：取最近的一块。
        let near = try XCTUnwrap(InstantCapture.target(for: .fullScreen, screens: screens, windows: [], frontPID: nil,
                                                       mouse: CGPoint(x: -5, y: 900), lastRegion: nil))
        XCTAssertEqual(near.screen, 0)
    }

    func testFrontWindowPrefersFrontmostAppAndClipsToOneScreen() throws {
        let windows: [(frame: CGRect, pid: pid_t)] = [
            (CGRect(x: 50, y: 50, width: 100, height: 100), 7),      // 别的 App 的浮动面板在最上面
            (CGRect(x: 800, y: 100, width: 600, height: 400), 42),   // 当前 App 的窗口，跨两块屏
            (CGRect(x: 0, y: 0, width: 500, height: 500), 42),
        ]
        let target = try XCTUnwrap(InstantCapture.target(for: .frontWindow, screens: screens, windows: windows, frontPID: 42,
                                                         mouse: .zero, lastRegion: nil))
        XCTAssertEqual(target.screen, 1, "取重叠面积大的那块屏")
        XCTAssertEqual(target.rect, CGRect(x: 1000, y: 100, width: 400, height: 400))
        // 最前面的 App 没有窗口：取最上面的那个。
        let fallback = try XCTUnwrap(InstantCapture.target(for: .frontWindow, screens: screens, windows: windows, frontPID: 99,
                                                           mouse: .zero, lastRegion: nil))
        XCTAssertEqual(fallback.rect, windows[0].frame)
        XCTAssertNil(InstantCapture.target(for: .frontWindow, screens: screens, windows: [], frontPID: 42,
                                           mouse: .zero, lastRegion: nil))
    }

    func testLastRegionNeedsAPreviousSelectionStillOnScreen() throws {
        XCTAssertNil(InstantCapture.target(for: .lastRegion, screens: screens, windows: [], frontPID: nil,
                                           mouse: .zero, lastRegion: nil))
        let region = CGRect(x: 100, y: 100, width: 300, height: 200)
        let target = try XCTUnwrap(InstantCapture.target(for: .lastRegion, screens: screens, windows: [], frontPID: nil,
                                                         mouse: .zero, lastRegion: region))
        XCTAssertEqual(target.rect, region)
        // 上次的区域在已经拔掉的显示器上。
        XCTAssertNil(InstantCapture.target(for: .lastRegion, screens: [screens[0]], windows: [], frontPID: nil,
                                           mouse: .zero, lastRegion: CGRect(x: 2000, y: 100, width: 300, height: 200)))
    }

    func testLastRegionPreferenceRoundTrips() {
        let key = Preferences.Key.lastRegion
        let saved = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        Preferences.lastRegion = CGRect(x: 10.5, y: 20, width: 300, height: 200)
        XCTAssertEqual(Preferences.lastRegion, CGRect(x: 10.5, y: 20, width: 300, height: 200))
        Preferences.lastRegion = nil
        XCTAssertNil(Preferences.lastRegion)
    }

    // MARK: 角落缩略图

    func testThumbnailFitsImageAndSitsInBottomRightCorner() {
        // 大图：等比缩进最大尺寸。
        XCTAssertEqual(CaptureThumbnail.imageSize(for: CGSize(width: 1600, height: 1000)), CGSize(width: 200, height: 125))
        // 长截图：按高度缩，宽度不小于最小值。
        XCTAssertEqual(CaptureThumbnail.imageSize(for: CGSize(width: 400, height: 4000)),
                       CGSize(width: CaptureThumbnail.minImageSize.width, height: 130))
        // 很小的图不放大，但卡片不小于最小尺寸。
        XCTAssertEqual(CaptureThumbnail.imageSize(for: CGSize(width: 20, height: 10)), CaptureThumbnail.minImageSize)

        let card = CaptureThumbnail.cardSize(imageSize: CGSize(width: 200, height: 125), hasCaption: true)
        XCTAssertEqual(card, CGSize(width: 212, height: 157))
        let visible = CGRect(x: 1000, y: 70, width: 1920, height: 1000)
        let frame = CaptureThumbnail.frame(cardSize: card, visibleFrame: visible)
        XCTAssertEqual(frame.maxX, visible.maxX - CaptureThumbnail.margin)
        XCTAssertEqual(frame.minY, visible.minY + CaptureThumbnail.margin)
    }

    func testThumbnailShowsAndDismisses() {
        let image = image(width: 400, height: 240)
        CaptureThumbnail.shared.show(.init(output: image, original: image, anchor: CGRect(x: 300, y: 300, width: 200, height: 120),
                                           scale: 2, fileURL: nil, isSaved: false, message: "已复制"))
        XCTAssertTrue(CaptureThumbnail.shared.isVisible)
        XCTAssertNotNil(CaptureThumbnail.shared.item)
        CaptureThumbnail.shared.dismiss(animated: false)
        XCTAssertFalse(CaptureThumbnail.shared.isVisible)
        XCTAssertNil(CaptureThumbnail.shared.item)
    }

    func testTemporaryFileForDraggingKeepsOnlyLatest() throws {
        let first = try XCTUnwrap(CaptureThumbnail.writeTemporaryFile(png: Data([1, 2, 3]), date: Date(timeIntervalSince1970: 0)))
        let second = try XCTUnwrap(CaptureThumbnail.writeTemporaryFile(png: Data([4, 5]), date: Date(timeIntervalSince1970: 100)))
        defer { try? FileManager.default.removeItem(at: second.deletingLastPathComponent()) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: second), Data([4, 5]))
        XCTAssertEqual(second.pathExtension, "png")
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
