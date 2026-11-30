import AppKit

/// 工具栏、属性条的颜色：跟随系统的浅色 / 深色外观。
enum ControlTheme {
    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    /// 工具栏 / 属性条的底色。
    static let barBackground = dynamic(light: NSColor(white: 0.98, alpha: 0.97), dark: NSColor(white: 0.17, alpha: 0.97))
    static let barBorder = dynamic(light: NSColor(white: 0, alpha: 0.12), dark: NSColor(white: 1, alpha: 0.16))
    static let separator = dynamic(light: NSColor(white: 0, alpha: 0.15), dark: NSColor(white: 1, alpha: 0.18))

    /// 图标、粗细圆点。
    static let icon = dynamic(light: NSColor(white: 0.2, alpha: 1), dark: NSColor(white: 0.9, alpha: 1))
    static let disabledIcon = dynamic(light: NSColor(white: 0, alpha: 0.25), dark: NSColor(white: 1, alpha: 0.28))
    /// 属性条上的文字（「不透明度」「50%」）。
    static let label = dynamic(light: NSColor(white: 0.25, alpha: 1), dark: NSColor(white: 0.85, alpha: 1))
    /// 悬停时的按钮底色。
    static let hover = dynamic(light: NSColor(white: 0, alpha: 0.07), dark: NSColor(white: 1, alpha: 0.12))
    /// 颜色块的描边（深色底上黑色块也要看得见）。
    static let swatchBorder = dynamic(light: NSColor(white: 0, alpha: 0.2), dark: NSColor(white: 1, alpha: 0.35))

    static let done = dynamic(light: NSColor(srgbRed: 0.1, green: 0.65, blue: 0.3, alpha: 1),
                              dark: NSColor(srgbRed: 0.25, green: 0.82, blue: 0.42, alpha: 1))
    static let cancel = dynamic(light: NSColor(srgbRed: 0.85, green: 0.2, blue: 0.2, alpha: 1),
                                dark: NSColor(srgbRed: 1, green: 0.42, blue: 0.4, alpha: 1))

    /// 图层颜色不会自己跟随外观：在视图当前的外观下取出 CGColor。
    @MainActor
    static func cgColor(_ color: NSColor, for view: NSView) -> CGColor {
        var resolved = color.cgColor
        view.effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        return resolved
    }
}

/// 即时的悬停提示：光标停到按钮上很快显示名称和快捷键，在按钮之间移动时不再等待。
///
/// 不用系统的 `toolTip`：它要等一秒多；截图遮罩的窗口层级很高，系统提示窗口也可能被压在下面。
@MainActor
final class HoverTip {
    static let shared = HoverTip()

    /// 第一次显示前的等待。
    static let delay: TimeInterval = 0.3
    /// 刚隐藏不久又移到另一个按钮上：立即显示。
    static let graceInterval: TimeInterval = 0.5

    private var panel: NSPanel?
    private let label = NSTextField(labelWithString: "")
    private weak var owner: NSView?
    private var pending: DispatchWorkItem?
    private var lastHidden = Date.distantPast

    var isVisible: Bool { panel?.isVisible == true }

    func show(_ text: String, for view: NSView) {
        guard !text.isEmpty else { return }
        pending?.cancel()
        owner = view
        let immediately = isVisible || Date().timeIntervalSince(lastHidden) < Self.graceInterval
        let work = DispatchWorkItem { [weak self, weak view] in
            MainActor.assumeIsolated {
                guard let self, let view, self.owner === view else { return }
                self.present(text, for: view)
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (immediately ? 0 : Self.delay), execute: work)
    }

    /// 光标离开、按下、按钮被隐藏时调用。
    func hide(for view: NSView) {
        guard owner === view else { return }
        hide()
    }

    func hide() {
        owner = nil
        pending?.cancel()
        pending = nil
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        lastHidden = Date()
    }

    private func present(_ text: String, for view: NSView) {
        guard let window = view.window, window.isVisible, !view.isHiddenOrHasHiddenAncestor else { return }
        let panel = self.panel ?? makePanel()
        self.panel = panel

        label.stringValue = text
        label.sizeToFit()
        let size = CGSize(width: ceil(label.frame.width) + 16, height: ceil(label.frame.height) + 8)
        label.frame.origin = CGPoint(x: 8, y: 4)

        let button = window.convertToScreen(view.convert(view.bounds, to: nil))
        let bar = view.superview.map { window.convertToScreen($0.convert($0.bounds, to: nil)) } ?? button
        // 同一层里的其他条（工具栏下面的属性条等）：提示放到没有它们的那一侧。
        let siblings: [CGRect] = view.superview?.superview?.subviews
            .filter { $0 !== view.superview && !$0.isHidden }
            .map { window.convertToScreen($0.convert($0.bounds, to: nil)) } ?? []
        let screen = window.screen?.frame ?? NSScreen.main?.frame ?? bar
        let frame = Self.frame(size: size, button: button, bar: bar, siblings: siblings, screen: screen)

        panel.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    /// 提示的位置（屏幕坐标）：水平对准按钮；默认在按钮所在的条下方，
    /// 下方有别的条或放不下时放到上方。
    nonisolated static func frame(size: CGSize, button: CGRect, bar: CGRect, siblings: [CGRect], screen: CGRect) -> CGRect {
        let gap: CGFloat = 6
        let below = CGRect(x: button.midX - size.width / 2, y: bar.minY - gap - size.height,
                           width: size.width, height: size.height)
        let above = CGRect(x: below.minX, y: bar.maxY + gap, width: size.width, height: size.height)
        func isFree(_ rect: CGRect) -> Bool {
            rect.minY >= screen.minY && rect.maxY <= screen.maxY && !siblings.contains { $0.intersects(rect) }
        }
        var result = isFree(below) || !isFree(above) ? below : above
        result.origin.x = min(max(result.minX, screen.minX + 4), screen.maxX - size.width - 4)
        result.origin.y = min(max(result.minY, screen.minY + 4), screen.maxY - size.height - 4)
        return result
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

        let background = NSView()
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.94).cgColor
        background.layer?.cornerRadius = 5
        background.layer?.borderWidth = 0.5
        background.layer?.borderColor = NSColor(white: 1, alpha: 0.18).cgColor
        label.font = .systemFont(ofSize: 12)
        label.textColor = .white
        background.addSubview(label)
        panel.contentView = background
        return panel
    }
}

/// 带即时悬停提示的按钮（工具栏、属性条、贴图上的小按钮共用）。
class TipButton: NSButton {
    /// 悬停时显示的文字。
    var tip: String? {
        didSet { setAccessibilityHelp(tip) }
    }

    private(set) var isHovered = false {
        didSet { if oldValue != isHovered { hoverChanged() } }
    }

    /// 悬停状态变化：子类用来刷新外观。
    func hoverChanged() {}

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        if let tip { HoverTip.shared.show(tip, for: self) }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        HoverTip.shared.hide(for: self)
    }

    override func mouseDown(with event: NSEvent) {
        HoverTip.shared.hide(for: self)
        super.mouseDown(with: event)
    }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
        HoverTip.shared.hide(for: self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            isHovered = false
            HoverTip.shared.hide(for: self)
        }
    }
}
