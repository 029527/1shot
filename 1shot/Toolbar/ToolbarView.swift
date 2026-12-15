import AppKit

/// 工具栏上的按钮。
enum ToolbarItem: CaseIterable, Hashable {
    case rectangle, ellipse, arrow, pen, highlighter, text, counter, mosaic, spotlight, watermark
    case undo, redo
    case longScreenshot, ocr, translate, pin
    case airDrop, save, cancel, done

    var symbolName: String {
        switch self {
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .arrow: return "arrow.up.right"
        case .pen: return "scribble"
        case .highlighter: return "highlighter"
        case .counter: return "1.circle"
        case .text: return "t.square"
        case .mosaic: return "checkerboard.rectangle"
        case .spotlight: return "circle.square"
        case .watermark: return "watermark" // 自绘，见 `ToolbarButton.image(for:)`
        case .longScreenshot: return "arrow.up.and.down.text.horizontal"
        case .ocr: return "text.viewfinder"
        case .translate: return "translate"
        case .pin: return "pin"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .airDrop: return "airdrop" // 自绘
        case .save: return "square.and.arrow.down"
        case .cancel: return "xmark"
        case .done: return "checkmark"
        }
    }

    var title: String {
        switch self {
        case .rectangle: return String(localized: "矩形")
        case .ellipse: return String(localized: "椭圆")
        case .arrow: return String(localized: "箭头")
        case .pen: return String(localized: "画笔")
        case .highlighter: return String(localized: "荧光笔")
        case .counter: return String(localized: "序号")
        case .text: return String(localized: "文字")
        case .mosaic: return String(localized: "马赛克")
        case .spotlight: return String(localized: "高亮")
        case .watermark: return String(localized: "水印")
        case .longScreenshot: return String(localized: "长截图")
        case .ocr: return String(localized: "识别文字")
        case .translate: return String(localized: "翻译")
        case .pin: return String(localized: "贴图到桌面")
        case .undo: return String(localized: "撤销")
        case .redo: return String(localized: "重做")
        case .airDrop: return String(localized: "通过 AirDrop 发送")
        case .save: return String(localized: "保存")
        case .cancel: return String(localized: "取消")
        case .done: return String(localized: "完成")
        }
    }

    /// 悬停提示里显示的快捷键。
    var shortcutHint: String {
        switch self {
        case .rectangle: return "R"
        case .ellipse: return "O"
        case .arrow: return "A"
        case .pen: return "P"
        case .highlighter: return "H"
        case .counter: return "N"
        case .text: return "T"
        case .mosaic: return "M"
        case .spotlight: return "S"
        case .watermark: return "W"
        case .longScreenshot: return "⌘L"
        case .ocr: return "⌘R"
        case .translate: return "⇧⌘R"
        case .pin: return "⌘T"
        case .undo: return "⌘Z"
        case .redo: return "⇧⌘Z"
        case .airDrop: return ""
        case .save: return "⌘S"
        case .cancel: return "Esc"
        case .done: return "Enter"
        }
    }

    static var recognitionItems: [ToolbarItem] {
        if #available(macOS 15.0, *) { return [.ocr, .translate] }
        return [.ocr]
    }

    var toolTip: String { shortcutHint.isEmpty ? title : String(localized: "\(title)（\(shortcutHint)）") }

    var isDrawingTool: Bool {
        switch self {
        case .rectangle, .ellipse, .arrow, .pen, .highlighter, .text, .counter, .mosaic, .spotlight, .watermark:
            return true
        default: return false
        }
    }
}

@MainActor
protocol ToolbarViewDelegate: AnyObject {
    func toolbar(_ toolbar: ToolbarView, didClick item: ToolbarItem)
}

/// 选区下方的工具栏。
final class ToolbarView: NSView {
    static let buttonSize: CGFloat = 30
    static let padding: CGFloat = 5
    static let separatorWidth: CGFloat = 11

    weak var delegate: ToolbarViewDelegate?

    private var buttons: [ToolbarItem: ToolbarButton] = [:]
    private var separatorLines: [NSView] = []

    /// 当前选中的绘图工具。
    var selectedTool: ToolbarItem? {
        didSet {
            for (item, button) in buttons where item.isDrawingTool {
                button.isSelectedTool = item == selectedTool
            }
        }
    }

    init(groups: [[ToolbarItem]]) {
        var x = Self.padding
        var layout: [(ToolbarItem, CGFloat)] = []
        var separators: [CGFloat] = []
        for (index, group) in groups.enumerated() {
            if index > 0 {
                separators.append(x + Self.separatorWidth / 2)
                x += Self.separatorWidth
            }
            for item in group {
                layout.append((item, x))
                x += Self.buttonSize
            }
        }
        let size = CGSize(width: x + Self.padding, height: Self.buttonSize + Self.padding * 2)
        super.init(frame: CGRect(origin: .zero, size: size))

        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 0.5
        shadow = {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
            shadow.shadowBlurRadius = 8
            shadow.shadowOffset = CGSize(width: 0, height: -2)
            return shadow
        }()

        for (item, buttonX) in layout {
            let button = ToolbarButton(item: item)
            button.frame = CGRect(x: buttonX, y: Self.padding, width: Self.buttonSize, height: Self.buttonSize)
            button.target = self
            button.action = #selector(buttonClicked(_:))
            addSubview(button)
            buttons[item] = button
        }

        for sx in separators {
            let line = NSView(frame: CGRect(x: sx - 0.5, y: Self.padding + 6, width: 1, height: Self.buttonSize - 12))
            line.wantsLayer = true
            addSubview(line)
            separatorLines.append(line)
        }
        applyTheme()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyTheme()
    }

    /// 图层颜色跟随浅色 / 深色外观。
    private func applyTheme() {
        layer?.backgroundColor = ControlTheme.cgColor(ControlTheme.barBackground, for: self)
        layer?.borderColor = ControlTheme.cgColor(ControlTheme.barBorder, for: self)
        for line in separatorLines {
            line.layer?.backgroundColor = ControlTheme.cgColor(ControlTheme.separator, for: self)
        }
        buttons.values.forEach { $0.updateAppearance() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// 换一个按钮的悬停提示（同一个按钮在不同场景含义不同，比如贴图里的 ✕ 是关闭贴图）。
    func setToolTip(_ toolTip: String, for item: ToolbarItem) {
        buttons[item]?.tip = toolTip
    }

    func tip(for item: ToolbarItem) -> String? { buttons[item]?.tip }

    func setEnabled(_ enabled: Bool, for item: ToolbarItem) {
        buttons[item]?.isEnabled = enabled
    }

    func showTranslationProgress(_ progress: NSView?, translated: Bool) {
        guard let button = buttons[.translate] else { return }
        button.isSelectedTool = translated
        button.image = progress == nil ? ToolbarButton.image(for: .translate) : nil
        if let progress {
            progress.setFrameOrigin(CGPoint(x: button.bounds.midX - progress.frame.width / 2,
                                            y: button.bounds.midY - progress.frame.height / 2))
            button.addSubview(progress)
            button.tip = String(localized: "翻译中，点按取消")
        } else {
            button.tip = translated ? String(localized: "显示原图（⇧⌘R）") : ToolbarItem.translate.toolTip
        }
    }

    @objc private func buttonClicked(_ sender: ToolbarButton) {
        delegate?.toolbar(self, didClick: sender.item)
    }

    // 吞掉工具栏空白处的点击，避免传给遮罩开始框选。
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// 工具栏按钮：SF Symbol 图标，选中时蓝底，悬停时灰底；悬停提示显示名称和快捷键。
final class ToolbarButton: TipButton {
    let item: ToolbarItem

    var isSelectedTool = false {
        didSet { updateAppearance() }
    }

    // 进度圈不拦截再次点击取消。
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return item == .translate && hit != nil ? self : hit
    }

    override func hoverChanged() { updateAppearance() }

    override var isEnabled: Bool {
        didSet { updateAppearance() }
    }

    init(item: ToolbarItem) {
        self.item = item
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        title = ""
        tip = item.toolTip
        refusesFirstResponder = true
        setAccessibilityLabel(item.title)
        image = Self.image(for: item)
        wantsLayer = true
        layer?.cornerRadius = 5
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// AirDrop 的同心圆图标，贴图小按钮和工具栏共用。
    static func airDropIcon(size: CGFloat) -> NSImage {
        let image = NSImage(size: CGSize(width: size, height: size), flipped: false) { rect in
            let center = CGPoint(x: rect.midX, y: rect.midY)
            NSColor.black.set()
            for radius in [0.18, 0.32, 0.46] {
                let ring = NSBezierPath()
                ring.lineWidth = size * 0.075
                ring.lineCapStyle = .round
                ring.appendArc(withCenter: center, radius: size * radius, startAngle: -60, endAngle: 240)
                ring.stroke()
            }
            NSBezierPath(ovalIn: rect.insetBy(dx: size * 0.43, dy: size * 0.43)).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = ToolbarItem.airDrop.title
        return image
    }

    /// SF Symbol 或自绘模板图，跟随按钮颜色。
    static func image(for item: ToolbarItem) -> NSImage? {
        if item == .airDrop { return airDropIcon(size: 18) }
        if item == .watermark {
            let image = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { rect in
                NSColor.black.setStroke()
                for offset in [-5.0, 0.0, 5.0] {
                    let path = NSBezierPath()
                    path.lineWidth = 1.6
                    path.lineCapStyle = .round
                    path.move(to: CGPoint(x: rect.midX - 4 + offset, y: rect.midY - 6))
                    path.line(to: CGPoint(x: rect.midX + 4 + offset, y: rect.midY + 6))
                    path.stroke()
                }
                return true
            }
            image.isTemplate = true
            image.accessibilityDescription = item.title
            return image
        }
        let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        return NSImage(systemSymbolName: item.symbolName, accessibilityDescription: item.title)?
            .withSymbolConfiguration(config)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func updateAppearance() {
        let accent = OverlayView.accentColor
        let tint: NSColor
        if !isEnabled {
            tint = ControlTheme.disabledIcon
        } else if isSelectedTool {
            tint = accent
        } else {
            switch item {
            case .done: tint = ControlTheme.done
            case .cancel: tint = ControlTheme.cancel
            default: tint = ControlTheme.icon
            }
        }
        contentTintColor = tint

        let background: NSColor
        if isSelectedTool {
            background = accent.withAlphaComponent(0.18)
        } else if isHovered, isEnabled {
            background = ControlTheme.hover
        } else {
            background = .clear
        }
        layer?.backgroundColor = ControlTheme.cgColor(background, for: self)
    }
}
