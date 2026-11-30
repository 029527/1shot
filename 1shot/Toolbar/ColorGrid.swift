import AppKit

/// 「更多颜色」面板：属性条上最后一个色块点开的颜色网格。
///
/// 用独立的小窗口（层级比宿主窗口高一级）而不是系统的颜色面板 / 弹出框：
/// 那些窗口的层级比截图遮罩低，会被压在下面。
@MainActor
final class ColorGridPopup {
    static let shared = ColorGridPopup()

    private var panel: NSPanel?
    private let grid = ColorGridView()
    private weak var anchor: NSView?
    private var monitor: Any?

    var isVisible: Bool { panel?.isVisible == true }

    /// 在 `anchor`（属性条上的色块）旁边显示；再点一次色块收起。
    func toggle(for anchor: NSView, selected: PaletteColor?, onPick: @escaping (PaletteColor) -> Void) {
        if isVisible, self.anchor === anchor {
            hide()
            return
        }
        show(for: anchor, selected: selected, onPick: onPick)
    }

    func show(for anchor: NSView, selected: PaletteColor?, onPick: @escaping (PaletteColor) -> Void) {
        guard let window = anchor.window else { return }
        hide()
        self.anchor = anchor
        let panel = self.panel ?? makePanel()
        self.panel = panel

        grid.selected = selected
        grid.onPick = { [weak self] color in
            onPick(color)
            self?.hide()
        }
        panel.appearance = window.effectiveAppearance
        grid.needsDisplay = true

        let button = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let bar = anchor.superview.map { window.convertToScreen($0.convert($0.bounds, to: nil)) } ?? button
        let screen = window.screen?.frame ?? NSScreen.main?.frame ?? bar
        panel.level = NSWindow.Level(rawValue: window.level.rawValue + 1)
        panel.setFrame(Self.frame(size: ColorGridView.size, button: button, bar: bar, screen: screen), display: true)
        panel.orderFrontRegardless()

        // 点面板以外的地方、按任意键、滚动：收起（事件照常传下去；Esc 只收起面板）。
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) ?? event }
        }
    }

    func hide() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        anchor = nil
        grid.onPick = nil
        panel?.orderOut(nil)
    }

    /// 属性条被隐藏、换了工具时调用。
    func hide(ifAnchoredIn view: NSView) {
        guard let anchor, anchor === view || anchor.isDescendant(of: view) else { return }
        hide()
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        if event.window === panel { return event }
        if event.type == .keyDown {
            hide()
            return event.keyCode == KeyCode.escape ? nil : event
        }
        // 点的是色块本身：交给它自己收起。
        if let anchor, event.window === anchor.window,
           anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) {
            return event
        }
        hide()
        return event
    }

    /// 面板位置（屏幕坐标）：在属性条下方、左边对齐色块；下方放不下放上方。
    nonisolated static func frame(size: CGSize, button: CGRect, bar: CGRect, screen: CGRect) -> CGRect {
        let gap: CGFloat = 6
        var origin = CGPoint(x: button.maxX - size.width, y: bar.minY - gap - size.height)
        if origin.y < screen.minY + 4 { origin.y = bar.maxY + gap }
        origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
        origin.y = min(max(origin.y, screen.minY + 4), screen.maxY - size.height - 4)
        return CGRect(origin: origin, size: size)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: ColorGridView.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        grid.frame = CGRect(origin: .zero, size: ColorGridView.size)
        panel.contentView = grid
        return panel
    }
}

/// 颜色网格：每格一个颜色，悬停放大描边，点击选中。
final class ColorGridView: NSView {
    static let cell: CGFloat = 20
    static let gap: CGFloat = 3
    static let padding: CGFloat = 8
    static let columns = Palette.extendedColumns
    static var rows: Int { (Palette.extended.count + columns - 1) / columns }
    static var size: CGSize {
        CGSize(width: padding * 2 + CGFloat(columns) * cell + CGFloat(columns - 1) * gap,
               height: padding * 2 + CGFloat(rows) * cell + CGFloat(rows - 1) * gap)
    }

    var selected: PaletteColor?
    var onPick: ((PaletteColor) -> Void)?
    private var hoveredIndex: Int? {
        didSet { if oldValue != hoveredIndex { needsDisplay = true } }
    }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// 第 `index` 个色块的位置（第一行在最上面）。
    static func cellFrame(at index: Int) -> CGRect {
        let column = index % columns, row = index / columns
        return CGRect(x: padding + CGFloat(column) * (cell + gap), y: padding + CGFloat(row) * (cell + gap),
                      width: cell, height: cell)
    }

    /// 点（视图坐标）落在哪个色块上；格子之间的空隙算最近的那格。
    static func index(at point: CGPoint) -> Int? {
        let column = Int((point.x - padding + gap / 2) / (cell + gap))
        let row = Int((point.y - padding + gap / 2) / (cell + gap))
        guard point.x >= padding - gap / 2, point.y >= padding - gap / 2,
              (0..<columns).contains(column), (0..<rows).contains(row) else { return nil }
        let index = row * columns + column
        return index < Palette.extended.count ? index : nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let background = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 8, yRadius: 8)
        ControlTheme.barBackground.setFill()
        background.fill()
        ControlTheme.barBorder.setStroke()
        background.lineWidth = 0.5
        background.stroke()

        for (index, color) in Palette.extended.enumerated() {
            let frame = Self.cellFrame(at: index)
            let path = NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4)
            color.nsColor.setFill()
            path.fill()
            ControlTheme.swatchBorder.setStroke()
            path.lineWidth = 0.5
            path.stroke()
            if color == selected || index == hoveredIndex {
                let ring = NSBezierPath(roundedRect: frame.insetBy(dx: -2, dy: -2), xRadius: 5.5, yRadius: 5.5)
                (color == selected ? OverlayView.accentColor : ControlTheme.icon).setStroke()
                ring.lineWidth = 1.5
                ring.stroke()
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        hoveredIndex = Self.index(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) { hoveredIndex = nil }

    override func mouseDown(with event: NSEvent) {
        guard let index = Self.index(at: convert(event.locationInWindow, from: nil)) else { return }
        onPick?(Palette.extended[index])
    }
}
