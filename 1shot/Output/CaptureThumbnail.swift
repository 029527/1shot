import AppKit

/// 截图完成后在屏幕右下角停留几秒的缩略图（和 macOS 自带截图一样）。
///
/// - 单击：把这张图贴回原位置并打开标注工具栏，继续编辑。
/// - 拖动：把图片文件拖到其他 App（聊天窗口、文档、访达）。
/// - 右键：复制、贴到桌面、在访达中显示。
/// - 光标停在上面时不会消失；左上角的 ✕ 立即关闭。
///
/// 它同时是「已复制并保存」的完成提示，所以显示它时不再弹文字提示。
@MainActor
final class CaptureThumbnail: NSObject {
    static let shared = CaptureThumbnail()

    struct Item {
        /// 实际输出的图片（可能带圆角阴影）：显示和拖出用。
        let output: CGImage
        /// 原图：继续编辑、贴图用。
        let original: CGImage
        /// 截图时的选区（AppKit 全局坐标）。
        let anchor: CGRect
        /// 像素 / pt。
        let scale: CGFloat
        /// 图片文件：自动保存的那一份；没开自动保存时是临时文件。
        let fileURL: URL?
        /// 文件在保存目录里（可以「在访达中显示」）。
        let isSaved: Bool
        /// 「已复制并保存」之类的说明。
        let message: String?
    }

    /// 停留时间。
    static let duration: TimeInterval = 5
    /// 缩略图最大尺寸（pt）。
    static let maxImageSize = CGSize(width: 200, height: 130)
    static let minImageSize = CGSize(width: 72, height: 48)
    static let padding: CGFloat = 6
    static let captionHeight: CGFloat = 20
    /// 距离屏幕可用区域右下角。
    static let margin: CGFloat = 16

    private var panel: NSPanel?
    private var view: ThumbnailView?
    private var hideWork: DispatchWorkItem?
    private(set) var item: Item?

    var isVisible: Bool { panel?.isVisible == true }

    /// 缩略图的大小：等比缩进最大尺寸，太小的图也不小于最小尺寸（居中显示）。
    nonisolated static func imageSize(for size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return minImageSize }
        let ratio = min(1, maxImageSize.width / size.width, maxImageSize.height / size.height)
        return CGSize(width: max(minImageSize.width, (size.width * ratio).rounded()),
                      height: max(minImageSize.height, (size.height * ratio).rounded()))
    }

    /// 整张卡片的大小：缩略图 + 四周留白 + 下面的说明文字。
    nonisolated static func cardSize(imageSize: CGSize, hasCaption: Bool) -> CGSize {
        CGSize(width: imageSize.width + padding * 2,
               height: imageSize.height + padding * 2 + (hasCaption ? captionHeight : 0))
    }

    /// 卡片位置：屏幕可用区域（去掉菜单栏和程序坞）的右下角。
    nonisolated static func frame(cardSize: CGSize, visibleFrame: CGRect) -> CGRect {
        CGRect(x: visibleFrame.maxX - margin - cardSize.width, y: visibleFrame.minY + margin,
               width: cardSize.width, height: cardSize.height)
    }

    func show(_ item: Item) {
        dismiss(animated: false)
        self.item = item

        let pointSize = CGSize(width: CGFloat(item.output.width) / max(item.scale, 1),
                               height: CGFloat(item.output.height) / max(item.scale, 1))
        let imageSize = Self.imageSize(for: pointSize)
        let cardSize = Self.cardSize(imageSize: imageSize, hasCaption: item.message != nil)

        let center = CGPoint(x: item.anchor.midX, y: item.anchor.midY)
        let screen = NSScreen.screens.first { $0.frame.contains(center) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = Self.frame(cardSize: cardSize, visibleFrame: visible)

        let panel = self.panel ?? makePanel()
        self.panel = panel
        let view = ThumbnailView(frame: CGRect(origin: .zero, size: cardSize), item: item, imageSize: imageSize)
        view.owner = self
        panel.contentView = view
        self.view = view

        // 从右边滑入。
        panel.setFrame(frame.offsetBy(dx: 24, dy: 0), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(frame, display: true)
        }
        scheduleHide(after: Self.duration)
    }

    func dismiss(animated: Bool = true) {
        hideWork?.cancel()
        hideWork = nil
        item = nil
        HoverTip.shared.hide()
        guard let panel, panel.isVisible else { return }
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                // 淡出期间可能又显示了新的一张。
                if self?.item == nil { panel.orderOut(nil) }
            }
        })
    }

    // MARK: 动作

    /// 继续编辑：贴回原位置并打开标注工具栏。
    func edit() {
        guard let item else { return }
        dismiss(animated: false)
        pin(item).toggleEditor()
    }

    func pinToDesktop() {
        guard let item else { return }
        dismiss(animated: false)
        pin(item)
    }

    /// 贴到截图时的位置；放不下（比如长截图）时等比缩小，放进屏幕可见区域。
    @discardableResult
    private func pin(_ item: Item) -> PinWindow {
        let size = CGSize(width: CGFloat(item.original.width) / max(item.scale, 1),
                          height: CGFloat(item.original.height) / max(item.scale, 1))
        return PinManager.shared.pin(item.original, size: size,
                                     around: CGPoint(x: item.anchor.midX, y: item.anchor.midY))
    }

    func copy() {
        guard let item else { return }
        PasteboardWriter.write(item.output)
        dismiss()
    }

    func revealInFinder() {
        guard let url = item?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        dismiss()
    }

    fileprivate func hoverChanged(_ hovered: Bool) {
        if hovered {
            hideWork?.cancel()
        } else {
            scheduleHide(after: 2)
        }
    }

    /// 拖到别处松手了：任务完成，收起。
    fileprivate func dragEnded(accepted: Bool) {
        if accepted { dismiss() } else { scheduleHide(after: 2) }
    }

    fileprivate func dragStarted() {
        hideWork?.cancel()
    }

    private func scheduleHide(after delay: TimeInterval) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        // 比贴图高、比菜单低：右键菜单能显示在它上面。
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        return panel
    }

    // MARK: 拖出用的临时文件

    /// 没开自动保存时，把图片写到临时目录供拖出（只保留最新的一张）。
    nonisolated static func writeTemporaryFile(png: Data, date: Date) -> URL? {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("1shot-thumbnail", isDirectory: true)
        try? FileManager.default.removeItem(at: directory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(FileNamer.fileName(for: date, fileExtension: "png"))
            try png.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// 缩略图卡片：图片 + 说明文字，悬停时左上角出现关闭按钮。
private final class ThumbnailView: NSView, NSDraggingSource {
    weak var owner: CaptureThumbnail?
    private let item: CaptureThumbnail.Item
    private let imageRect: CGRect
    private let closeButton = PinHoverButton(symbol: "xmark", tip: String(localized: "关闭"))
    /// 关闭按钮的深色圆底（按钮自己的底色随悬停变化）。
    private let closeBackground = NSView()
    private var pressLocation: CGPoint?
    private var isDragging = false

    init(frame: CGRect, item: CaptureThumbnail.Item, imageSize: CGSize) {
        self.item = item
        let padding = CaptureThumbnail.padding
        imageRect = CGRect(x: padding, y: frame.height - padding - imageSize.height,
                           width: imageSize.width, height: imageSize.height)
        super.init(frame: frame)
        wantsLayer = true

        if let message = item.message {
            let caption = NSTextField(labelWithString: message)
            caption.font = .systemFont(ofSize: 11)
            caption.textColor = ControlTheme.label
            caption.alignment = .center
            caption.lineBreakMode = .byTruncatingTail
            caption.frame = CGRect(x: padding, y: 5, width: frame.width - padding * 2, height: 15)
            addSubview(caption)
        }

        let side = PinHoverBar.buttonSize
        closeBackground.frame = CGRect(x: imageRect.minX + 4, y: imageRect.maxY - side - 4, width: side, height: side)
        closeBackground.wantsLayer = true
        closeBackground.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.72).cgColor
        closeBackground.layer?.cornerRadius = side / 2
        closeButton.frame = closeBackground.bounds
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeBackground.addSubview(closeButton)
        closeBackground.isHidden = true
        addSubview(closeBackground)

        setAccessibilityLabel(String(localized: "截图缩略图"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let card = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.25, dy: 0.25), xRadius: 9, yRadius: 9)
        ControlTheme.barBackground.setFill()
        card.fill()
        ControlTheme.barBorder.setStroke()
        card.lineWidth = 0.5
        card.stroke()

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        let clip = NSBezierPath(roundedRect: imageRect, xRadius: 5, yRadius: 5)
        clip.addClip()
        // 棋盘格太花：透明部分（圆角阴影的四周）用中性灰垫底。
        ControlTheme.hover.setFill()
        imageRect.fill()
        context.interpolationQuality = .high
        context.draw(item.output, in: fittedImageRect)
        context.restoreGState()
        ControlTheme.swatchBorder.setStroke()
        clip.lineWidth = 0.5
        clip.stroke()
    }

    /// 图片等比放进缩略图区域，居中（很小或很长的图不会被拉伸）。
    private var fittedImageRect: CGRect {
        let width = CGFloat(item.output.width), height = CGFloat(item.output.height)
        guard width > 0, height > 0 else { return imageRect }
        let ratio = min(imageRect.width / width, imageRect.height / height)
        let size = CGSize(width: width * ratio, height: height * ratio)
        return CGRect(x: imageRect.midX - size.width / 2, y: imageRect.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    // MARK: 悬停

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        closeBackground.isHidden = false
        owner?.hoverChanged(true)
    }

    override func mouseExited(with event: NSEvent) {
        closeBackground.isHidden = true
        if !isDragging { owner?.hoverChanged(false) }
    }

    // MARK: 单击 / 拖出

    override func mouseDown(with event: NSEvent) {
        pressLocation = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = pressLocation, !isDragging,
              hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) >= 4,
              let url = item.fileURL else { return }
        isDragging = true
        pressLocation = nil
        owner?.dragStarted()
        let dragItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        let preview = NSImage(cgImage: item.output, size: fittedImageRect.size)
        dragItem.setDraggingFrame(fittedImageRect, contents: preview)
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        // 没拖动就松开：单击，继续编辑。
        guard pressLocation != nil, !isDragging else { return }
        pressLocation = nil
        owner?.edit()
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        owner?.dragEnded(accepted: operation != [])
    }

    // MARK: 右键菜单

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: "")
            menuItem.target = self
            menu.addItem(menuItem)
        }
        add(String(localized: "编辑标注"), #selector(editClicked))
        add(String(localized: "贴图到桌面"), #selector(pinClicked))
        add(String(localized: "复制"), #selector(copyClicked))
        if item.isSaved, item.fileURL != nil {
            add(String(localized: "在访达中显示"), #selector(revealClicked))
        }
        menu.addItem(.separator())
        add(String(localized: "关闭"), #selector(closeClicked))
        owner?.dragStarted() // 菜单打开期间不要自动消失
        NSMenu.popUpContextMenu(menu, with: event, for: self)
        if owner?.item != nil { owner?.hoverChanged(false) }
    }

    @objc private func editClicked() { owner?.edit() }
    @objc private func pinClicked() { owner?.pinToDesktop() }
    @objc private func copyClicked() { owner?.copy() }
    @objc private func revealClicked() { owner?.revealInFinder() }
    @objc private func closeClicked() { owner?.dismiss() }
}
