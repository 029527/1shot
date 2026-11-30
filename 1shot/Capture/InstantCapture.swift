import AppKit

/// 不经过框选、按下快捷键就直接完成的截图方式。
enum InstantCapture: Equatable {
    /// 光标所在的整块屏幕。
    case fullScreen
    /// 当前（最前面的）窗口。
    case frontWindow
    /// 上一次框选的区域。
    case lastRegion

    /// 截不了时的提示。
    var failureMessage: String {
        switch self {
        case .fullScreen: return String(localized: "没有找到可以截取的屏幕")
        case .frontWindow: return String(localized: "没有找到可以截取的窗口")
        case .lastRegion: return String(localized: "还没有可以重复的区域，先框选截一次图")
        }
    }

    /// 要截的区域（AppKit 全局坐标）和它所在的屏幕序号。纯逻辑，可单元测试。
    ///
    /// - Parameters:
    ///   - screens: 各屏幕的 frame（AppKit 全局坐标）。
    ///   - windows: 普通窗口的 frame 和所属进程，从前到后。
    ///   - frontPID: 按下快捷键时最前面的 App。
    static func target(for kind: InstantCapture, screens: [CGRect], windows: [(frame: CGRect, pid: pid_t)],
                       frontPID: pid_t?, mouse: CGPoint, lastRegion: CGRect?) -> (screen: Int, rect: CGRect)? {
        guard !screens.isEmpty else { return nil }
        switch kind {
        case .fullScreen:
            let index = screens.firstIndex { $0.contains(mouse) } ?? nearestScreen(to: mouse, in: screens)
            return (index, screens[index])
        case .frontWindow:
            // 最前面那个 App 的第一个窗口；找不到（比如桌面在最前）就取最上面的窗口。
            let window = windows.first { $0.pid == frontPID } ?? windows.first
            return window.flatMap { clipped($0.frame, to: screens) }
        case .lastRegion:
            return lastRegion.flatMap { clipped($0, to: screens) }
        }
    }

    /// 截图只能在一块屏幕内：取重叠面积最大的那块，并裁到它的范围里。
    static func clipped(_ rect: CGRect, to screens: [CGRect]) -> (screen: Int, rect: CGRect)? {
        var best: (screen: Int, rect: CGRect, area: CGFloat)?
        for (index, screen) in screens.enumerated() {
            let part = rect.intersection(screen)
            guard !part.isNull, part.width >= 1, part.height >= 1 else { continue }
            let area = part.width * part.height
            if area > (best?.area ?? 0) { best = (index, part, area) }
        }
        return best.map { ($0.screen, $0.rect) }
    }

    private static func nearestScreen(to point: CGPoint, in screens: [CGRect]) -> Int {
        func distance(_ rect: CGRect) -> CGFloat {
            hypot(max(rect.minX - point.x, 0, point.x - rect.maxX), max(rect.minY - point.y, 0, point.y - rect.maxY))
        }
        return screens.indices.min { distance(screens[$0]) < distance(screens[$1]) } ?? 0
    }
}

/// 延时截图的倒计时：屏幕底部居中显示剩余秒数，到点后开始截图。
///
/// 用来截鼠标悬停、菜单展开这类一按快捷键就会消失的画面。不抢焦点；再按一次快捷键取消。
@MainActor
final class CaptureCountdown {
    static let shared = CaptureCountdown()

    /// 设置里可选的秒数。
    static let choices = [3, 5, 10]
    static let defaultSeconds = 3

    private var panel: NSPanel?
    private let number = NSTextField(labelWithString: "")
    private let caption = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var remaining = 0
    private var completion: (() -> Void)?

    var isRunning: Bool { timer != nil }

    func start(seconds: Int, completion: @escaping () -> Void) {
        cancel()
        remaining = max(1, seconds)
        self.completion = completion
        let panel = self.panel ?? makePanel()
        self.panel = panel
        update()

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        panel.setFrame(Toast.frame(size: panel.frame.size, visibleFrame: visible), display: true)
        panel.orderFrontRegardless()

        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        Log.capture.notice("延时截图：\(seconds, privacy: .public) 秒")
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        completion = nil
        panel?.orderOut(nil)
    }

    private func tick() {
        remaining -= 1
        guard remaining <= 0 else {
            update()
            return
        }
        let completion = self.completion
        cancel()
        // 等倒计时窗口真正消失再截。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { completion?() }
    }

    private func update() {
        number.stringValue = "\(remaining)"
    }

    private func makePanel() -> NSPanel {
        let size = CGSize(width: 250, height: 64)
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

        let background = NSView(frame: CGRect(origin: .zero, size: size))
        background.wantsLayer = true
        background.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.88).cgColor
        background.layer?.cornerRadius = 12
        panel.contentView = background

        number.font = .monospacedDigitSystemFont(ofSize: 34, weight: .semibold)
        number.textColor = .white
        number.alignment = .center
        number.frame = CGRect(x: 10, y: 10, width: 56, height: 44)
        background.addSubview(number)

        caption.stringValue = String(localized: "秒后截图\n再按一次快捷键取消")
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = NSColor(white: 1, alpha: 0.8)
        caption.maximumNumberOfLines = 2
        caption.frame = CGRect(x: 72, y: 14, width: size.width - 84, height: 36)
        background.addSubview(caption)
        return panel
    }
}
