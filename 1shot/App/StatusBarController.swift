import AppKit
import Combine
import KeyboardShortcuts

/// 菜单栏图标的实际显示情况，供设置页提示用户。
@MainActor
final class MenuBarIconStatus: ObservableObject {
    static let shared = MenuBarIconStatus()

    /// 最近一次其他 App 在前台时，图标被刘海或其他菜单栏图标挤得看不见。
    ///
    /// 菜单栏右侧放不下所有图标时，系统会直接隐藏最靠左的那些，而且不通知 App；
    /// 1shot 自己在前台时左侧没有菜单，空间变大，图标又会出现。
    /// 所以只在其他 App 在前台时更新这个值。
    @Published fileprivate(set) var isObscured = false
}

/// 用户打开 1shot 时（启动台、访达、Spotlight、程序坞）该给什么入口。
///
/// 菜单栏图标是平时的入口；用户关掉了图标、或者图标被系统挤掉看不见时，打开 1shot 就直接显示设置窗口，
/// 免得没有任何地方可以进设置。开机自动启动、更新或切换语言后的自动重启不算「用户打开」，不弹窗口。
enum OpenEntry: Equatable {
    /// 什么都不显示（开机启动、自动重启，或者使用指南已经在显示）。
    case none
    /// 打开设置窗口。
    case settings
    /// 展开菜单栏图标的菜单，告诉用户入口在这里。
    case menuBarMenu

    /// 已经在运行时再次打开 1shot。
    static func onReopen(showsIcon: Bool, iconObscured: Bool) -> OpenEntry {
        showsIcon && !iconObscured ? .menuBarMenu : .settings
    }

    /// 1shot 刚启动。
    static func onLaunch(showsIcon: Bool, launchedAtLogin: Bool, relaunched: Bool, showingGuide: Bool) -> OpenEntry {
        guard !launchedAtLogin, !relaunched, !showingGuide else { return .none }
        // 图标显示着：启动后它就在菜单栏里，不用额外提示。
        return showsIcon ? .none : .settings
    }
}

/// 菜单栏图标与菜单：截图、截图并复制、贴图、截图历史、打开保存目录、设置…、退出。
///
/// 显示规则参考 Maccy、Rectangle 等开源菜单栏 App：
/// - 是否显示以设置项 `showMenuBarIcon` 为准，设置页开关、按住 ⌘ 拖出菜单栏两条路径互相同步；
/// - 隐藏后再次打开 1shot（启动台、Finder、Spotlight）会打开设置窗口，从那里恢复；
/// - 图标被刘海或其他图标挤掉时，在设置页提示原因和解决办法。
@MainActor
final class StatusBarController: NSObject {
    struct Actions {
        var capture: () -> Void
        var captureAndCopy: () -> Void
        var captureInstant: (InstantCapture) -> Void
        var captureDelayed: () -> Void
        var pinClipboard: () -> Void
        var checkForUpdates: () -> Void
        var openSaveDirectory: () -> Void
        var openHistory: () -> Void
        var openGuide: () -> Void
        var openSettings: () -> Void
    }

    private let statusItem: NSStatusItem
    private let actions: Actions
    private var visibilityObservation: NSKeyValueObservation?
    private var cancellables: Set<AnyCancellable> = []
    /// 最近一次按设置项给 `isVisible` 赋的值。用它区分「设置页关掉」和「用户拖出菜单栏」。
    private var appliedVisibility: Bool
    private var obscuredCheck: DispatchWorkItem?

    init(actions: Actions) {
        self.actions = actions
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        appliedVisibility = Preferences.showMenuBarIcon
        super.init()

        // 允许按住 ⌘ 把图标拖出菜单栏移除。autosaveName 让系统记住用户拖到的位置。
        statusItem.autosaveName = "1shotStatusItem"
        statusItem.behavior = .removalAllowed
        // 以本 App 的设置为准：系统按 autosaveName 记下的「已隐藏」可能来自旧版本或误操作。
        statusItem.isVisible = appliedVisibility

        if let button = statusItem.button {
            let image = NSImage(named: "MenuBarIcon")
            image?.isTemplate = true
            image?.accessibilityDescription = "1shot"
            button.image = image
            button.toolTip = String(localized: "1shot 截图")
        }
        statusItem.menu = makeMenu()

        // 拖出菜单栏发生在主线程，这里同步记下，避免随后的 UserDefaults 通知把图标又显示回来。
        visibilityObservation = statusItem.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            guard change.newValue == false else { return }
            MainActor.assumeIsolated { self?.visibilityBecameFalse() }
        }

        // 设置页的开关改的是 UserDefaults，这里跟着显示 / 隐藏。
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.applyPreference() } }
            .store(in: &cancellables)

        // 前台 App 变化、显示器变化都会让菜单栏重新排布。
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.scheduleObscuredCheck() } }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.scheduleObscuredCheck() } }
            .store(in: &cancellables)
        scheduleObscuredCheck()
    }

    // MARK: 显示 / 隐藏

    /// 图标在设置里是打开的（是否被挤掉看 `MenuBarIconStatus`）。
    var isIconVisible: Bool { statusItem.isVisible }

    /// 展开图标的菜单（再次打开 1shot 时用，告诉用户入口在菜单栏）。
    func showMenu() {
        guard statusItem.isVisible, let button = statusItem.button else { return }
        // 等「打开 App」这次激活处理完再展开，否则菜单会立即收起。
        DispatchQueue.main.async { button.performClick(nil) }
    }

    private func applyPreference() {
        let shouldShow = Preferences.showMenuBarIcon
        guard shouldShow != appliedVisibility else { return }
        appliedVisibility = shouldShow
        statusItem.isVisible = shouldShow
        Log.app.notice("菜单栏图标\(shouldShow ? "显示" : "隐藏", privacy: .public)")
        scheduleObscuredCheck()
    }

    private func visibilityBecameFalse() {
        // 是设置页关掉的，不是用户拖出。
        guard appliedVisibility else { return }
        appliedVisibility = false
        Preferences.showMenuBarIcon = false
        MenuBarIconStatus.shared.isObscured = false
        Log.app.notice("用户把菜单栏图标拖出了菜单栏")
        // 等拖动结束再弹窗。
        DispatchQueue.main.async { [weak self] in self?.explainRemoval() }
    }

    /// 告诉用户快捷键仍可用，以及怎么找回图标。
    private func explainRemoval() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = String(localized: "菜单栏图标已隐藏")
        alert.informativeText = String(localized: "1shot 仍在后台运行，截图快捷键照常可用。要恢复图标，再次打开 1shot，在设置里打开「在菜单栏显示图标」。")
        alert.addButton(withTitle: String(localized: "好"))
        alert.addButton(withTitle: String(localized: "恢复图标"))
        if alert.runModal() == .alertSecondButtonReturn {
            Preferences.showMenuBarIcon = true
        }
    }

    // MARK: 被挤掉检测

    private func scheduleObscuredCheck() {
        obscuredCheck?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.updateObscuredState() } }
        obscuredCheck = work
        // 等系统重新排布完菜单栏。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func updateObscuredState() {
        let status = MenuBarIconStatus.shared
        guard statusItem.isVisible else {
            status.isObscured = false
            return
        }
        // 1shot 自己在前台时菜单栏左侧是空的，图标总能放下，此时的结果没有参考价值。
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return }

        let obscured = Self.isObscured(statusItem.button?.window)
        if obscured != status.isObscured {
            Log.app.notice("菜单栏图标\(obscured ? "被挤掉" : "可见", privacy: .public)（前台：\(front.localizedName ?? "?", privacy: .public)）")
        }
        status.isObscured = obscured
    }

    /// 图标所在的窗口是否没有真正显示出来：被系统收起、移出屏幕，或落在刘海后面。
    nonisolated static func isObscured(windowFrame: NSRect?, isOrderedIn: Bool, screenFrame: NSRect?,
                                       topLeftArea: NSRect?, topRightArea: NSRect?) -> Bool {
        guard let frame = windowFrame, isOrderedIn, let screenFrame, frame.width > 0 else { return true }
        let visiblePart = frame.intersection(screenFrame)
        guard visiblePart.width >= frame.width / 2 else { return true }
        // 刘海区域：屏幕宽度减去左右两块可用区域。
        if let left = topLeftArea, let right = topRightArea {
            let notchMinX = screenFrame.minX + left.width
            let notchMaxX = screenFrame.maxX - right.width
            if notchMaxX > notchMinX, frame.midX > notchMinX, frame.midX < notchMaxX { return true }
        }
        return false
    }

    private static func isObscured(_ window: NSWindow?) -> Bool {
        let screen = window?.screen
        return isObscured(windowFrame: window?.frame, isOrderedIn: window?.isVisible ?? false,
                          screenFrame: screen?.frame,
                          topLeftArea: screen?.auxiliaryTopLeftArea, topRightArea: screen?.auxiliaryTopRightArea)
    }

    private func makeMenu() -> NSMenu {
        let menu = NSMenu()

        let capture = NSMenuItem(title: String(localized: "截图"), action: #selector(captureClicked), keyEquivalent: "")
        capture.target = self
        capture.setShortcut(for: .captureScreen)
        menu.addItem(capture)

        let quick = NSMenuItem(title: String(localized: "截图并复制"), action: #selector(captureAndCopyClicked), keyEquivalent: "")
        quick.target = self
        quick.setShortcut(for: .captureAndCopy)
        menu.addItem(quick)

        let fullScreen = NSMenuItem(title: String(localized: "截取整个屏幕"), action: #selector(fullScreenClicked), keyEquivalent: "")
        fullScreen.target = self
        fullScreen.setShortcut(for: .captureFullScreen)
        menu.addItem(fullScreen)

        let window = NSMenuItem(title: String(localized: "截取当前窗口"), action: #selector(windowClicked), keyEquivalent: "")
        window.target = self
        window.setShortcut(for: .captureWindow)
        menu.addItem(window)

        let lastRegion = NSMenuItem(title: String(localized: "重复上次区域"), action: #selector(lastRegionClicked), keyEquivalent: "")
        lastRegion.target = self
        lastRegion.setShortcut(for: .captureLastRegion)
        menu.addItem(lastRegion)

        let delayed = NSMenuItem(title: String(localized: "延时截图"), action: #selector(delayedClicked), keyEquivalent: "")
        delayed.target = self
        delayed.setShortcut(for: .captureDelayed)
        menu.addItem(delayed)

        menu.addItem(.separator())

        let pin = NSMenuItem(title: String(localized: "贴图（剪贴板）"), action: #selector(pinClicked), keyEquivalent: "")
        pin.target = self
        pin.setShortcut(for: .pinClipboard)
        menu.addItem(pin)

        // 贴图很容易被双击、Esc 误关：最近关闭的可以找回来（没有可恢复的时候是灰的）。
        let restore = NSMenuItem(title: String(localized: "恢复关闭的贴图"), action: #selector(restorePinClicked), keyEquivalent: "")
        restore.target = self
        menu.addItem(restore)

        menu.addItem(.separator())

        let history = NSMenuItem(title: String(localized: "截图历史…"), action: #selector(historyClicked), keyEquivalent: "")
        history.target = self
        menu.addItem(history)

        let update = NSMenuItem(title: String(localized: "检查更新…"), action: #selector(checkForUpdatesClicked), keyEquivalent: "")
        update.target = self
        menu.addItem(update)

        let open = NSMenuItem(title: String(localized: "打开保存目录"), action: #selector(openSaveDirectoryClicked), keyEquivalent: "")
        open.target = self
        menu.addItem(open)

        menu.addItem(.separator())

        let settings = NSMenuItem(title: String(localized: "设置…"), action: #selector(settingsClicked), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        let guide = NSMenuItem(title: String(localized: "使用指南…"), action: #selector(guideClicked), keyEquivalent: "")
        guide.target = self
        menu.addItem(guide)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: String(localized: "退出 1shot"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        return menu
    }

    @objc private func captureClicked() {
        // 等菜单完全收起后再截图。
        DispatchQueue.main.async { [actions] in actions.capture() }
    }

    @objc private func captureAndCopyClicked() {
        DispatchQueue.main.async { [actions] in actions.captureAndCopy() }
    }

    // 等菜单完全收起后再截，免得把菜单截进去；「当前窗口」此时也已经回到用户原来的 App。
    @objc private func fullScreenClicked() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [actions] in actions.captureInstant(.fullScreen) }
    }

    @objc private func windowClicked() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [actions] in actions.captureInstant(.frontWindow) }
    }

    @objc private func lastRegionClicked() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [actions] in actions.captureInstant(.lastRegion) }
    }

    @objc private func delayedClicked() {
        DispatchQueue.main.async { [actions] in actions.captureDelayed() }
    }

    @objc private func pinClicked() {
        // 等菜单完全收起后再执行：菜单还在收起时激活 App 会失败，窗口会被压在其他 App 后面。
        DispatchQueue.main.async { [actions] in actions.pinClipboard() }
    }

    @objc private func historyClicked() {
        // 等菜单完全收起后再执行：菜单还在收起时激活 App 会失败，窗口会被压在其他 App 后面。
        DispatchQueue.main.async { [actions] in actions.openHistory() }
    }

    @objc private func openSaveDirectoryClicked() {
        // 等菜单完全收起后再执行：菜单还在收起时激活 App 会失败，窗口会被压在其他 App 后面。
        DispatchQueue.main.async { [actions] in actions.openSaveDirectory() }
    }

    @objc private func checkForUpdatesClicked() {
        DispatchQueue.main.async { [actions] in actions.checkForUpdates() }
    }

    @objc private func restorePinClicked() {
        DispatchQueue.main.async { PinManager.shared.restoreLastClosed() }
    }

    @objc private func guideClicked() {
        // 等菜单完全收起后再执行：菜单还在收起时激活 App 会失败，窗口会被压在其他 App 后面。
        DispatchQueue.main.async { [actions] in actions.openGuide() }
    }

    @objc private func settingsClicked() {
        // 等菜单完全收起后再执行：菜单还在收起时激活 App 会失败，窗口会被压在其他 App 后面。
        DispatchQueue.main.async { [actions] in actions.openSettings() }
    }
}

extension StatusBarController: NSMenuItemValidation {
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(restorePinClicked) {
            return PinManager.shared.canRestoreClosed
        }
        if menuItem.action == #selector(lastRegionClicked) {
            return Preferences.lastRegion != nil
        }
        return true
    }
}
