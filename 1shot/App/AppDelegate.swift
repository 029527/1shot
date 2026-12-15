import AppKit
import KeyboardShortcuts

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let captureService = CaptureService()
    private let overlay = OverlayController()
    private let settingsWindow = SettingsWindowController()
    private let historyWindow = HistoryWindowController()
    private let onboarding = OnboardingWindowController()
    private var statusBar: StatusBarController?

    /// 截图流程进行中（从按下快捷键到遮罩关闭）。
    private var isCapturing = false

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isRunningTests else { return }

        Preferences.registerDefaults()
        NSApp.mainMenu = MainMenu.make()

        statusBar = StatusBarController(actions: .init(
            capture: { [weak self] in self?.startCapture() },
            captureAndCopy: { [weak self] in self?.startCapture(mode: .quickCopy) },
            captureInstant: { [weak self] in self?.startInstantCapture($0) },
            captureDelayed: { [weak self] in self?.startDelayedCapture() },
            pinClipboard: { [weak self] in self?.pinClipboard() },
            checkForUpdates: { Task { await UpdateService.shared.check(userInitiated: true) } },
            openSaveDirectory: { [weak self] in self?.openSaveDirectory() },
            openHistory: { [weak self] in self?.historyWindow.show() },
            openGuide: { [weak self] in self?.onboarding.show() },
            openSettings: { [weak self] in self?.settingsWindow.show() }
        ))

        KeyboardShortcuts.onKeyDown(for: .captureScreen) { [weak self] in
            self?.startCapture()
        }
        KeyboardShortcuts.onKeyDown(for: .captureAndCopy) { [weak self] in
            self?.startCapture(mode: .quickCopy)
        }
        KeyboardShortcuts.onKeyDown(for: .pinClipboard) { [weak self] in
            self?.pinClipboard()
        }
        KeyboardShortcuts.onKeyDown(for: .captureFullScreen) { [weak self] in
            self?.startInstantCapture(.fullScreen)
        }
        KeyboardShortcuts.onKeyDown(for: .captureWindow) { [weak self] in
            self?.startInstantCapture(.frontWindow)
        }
        KeyboardShortcuts.onKeyDown(for: .captureLastRegion) { [weak self] in
            self?.startInstantCapture(.lastRegion)
        }
        KeyboardShortcuts.onKeyDown(for: .captureDelayed) { [weak self] in
            self?.startDelayedCapture()
        }

        settingsWindow.openHistory = { [weak self] in self?.historyWindow.show() }
        settingsWindow.openGuide = { [weak self] in self?.onboarding.show() }
        onboarding.onTryCapture = { [weak self] in
            // 等指南窗口关掉再截，免得把它截进去。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self?.startCapture() }
        }
        overlay.captureService = captureService
        overlay.onDismiss = { [weak self] in
            self?.isCapturing = false
        }
        overlay.preparePanels()

        // 有权限时才预取，避免一启动就触发系统授权弹窗。
        if PermissionChecker.hasScreenRecordingAccess {
            captureService.refreshContent()
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        UpdateService.shared.isBusy = { [weak self] in
            guard let self else { return true }
            let hasWindow = NSApp.windows.contains { $0.isVisible && $0.level == .normal }
            return isCapturing || overlay.isPresenting || LongScreenshotController.shared.isActive
                || AirDropShare.shared.isSharing || PinManager.shared.count > 0 || hasWindow
        }
        UpdateService.shared.start()

        Log.app.notice("1shot 已启动，屏幕录制权限：\(PermissionChecker.hasScreenRecordingAccess, privacy: .public)")

        // 第一次打开：显示使用指南（权限、快捷键、基本操作）。
        let showingGuide = onboarding.showAtLaunchIfNeeded()

        // 用户自己打开、并且关掉了菜单栏图标：直接显示设置窗口，不然找不到入口。
        let relaunched = AppRelauncher.consumeRelaunchMarker()
        let entry = OpenEntry.onLaunch(showsIcon: Preferences.showMenuBarIcon, launchedAtLogin: Self.launchedAtLogin,
                                       relaunched: relaunched, showingGuide: showingGuide)
        Log.app.notice("启动入口：\(String(describing: entry), privacy: .public)（开机启动 \(Self.launchedAtLogin, privacy: .public)，自动重启 \(relaunched, privacy: .public)）")
        if entry == .settings { settingsWindow.show(pane: .general) }
    }

    /// 在启动台、Finder、Spotlight 等处再次打开 1shot：
    /// 菜单栏图标能用时展开它的菜单；图标关掉了或被挤掉看不见时打开设置窗口（找回入口的办法）。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let entry = OpenEntry.onReopen(showsIcon: statusBar?.isIconVisible ?? false,
                                       iconObscured: MenuBarIconStatus.shared.isObscured)
        Log.app.notice("再次打开：\(String(describing: entry), privacy: .public)")
        switch entry {
        case .menuBarMenu: statusBar?.showMenu()
        case .settings: settingsWindow.show()
        case .none: break
        }
        return true
    }

    /// 本次启动是不是开机时的登录项自动启动（系统在启动事件里带上 `keyAELaunchedAsLogInItem`）。
    /// 只在 applicationDidFinishLaunching 期间有效。
    private static var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == kAEOpenApplication else { return false }
        return event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationWillTerminate(_ notification: Notification) {
        // 有下载好的更新：退出时替换。
        UpdateService.shared.installOnQuit()
    }

    // MARK: 截图

    func startCapture(mode: CaptureMode = .annotate) {
        // 长截图进行中：再按快捷键 = 完成长截图。
        if LongScreenshotController.shared.isActive {
            LongScreenshotController.shared.finish()
            return
        }
        CaptureCountdown.shared.cancel()
        guard !isCapturing, !AirDropShare.shared.isSharing else {
            Log.capture.notice("截图进行中，忽略快捷键")
            return
        }

        let stopwatch = Stopwatch()

        guard PermissionChecker.hasScreenRecordingAccess else {
            // 没有权限：打开使用指南，里面有实时的权限状态、直达系统设置和重新启动的按钮。
            onboarding.show()
            return
        }

        CaptureThumbnail.shared.dismiss(animated: false)
        isCapturing = true
        Task { @MainActor in
            do {
                let result = try await captureService.captureAllScreens()
                // 等待截图期间用户可能已经插拔了显示器。
                guard isCapturing else { return }
                overlay.present(result, mode: mode, stopwatch: stopwatch)
            } catch {
                isCapturing = false
                Log.capture.error("截图失败：\(error.localizedDescription, privacy: .public)")
                presentError(error)
            }
        }
    }

    /// 不框选、直接完成的截图：整块屏幕、当前窗口、上次的区域。按设置复制 / 保存。
    func startInstantCapture(_ kind: InstantCapture) {
        guard !LongScreenshotController.shared.isActive, !isCapturing, !overlay.isPresenting else {
            Log.capture.notice("截图进行中，忽略快捷键")
            return
        }
        guard PermissionChecker.hasScreenRecordingAccess else {
            onboarding.show()
            return
        }
        CaptureCountdown.shared.cancel()
        CaptureThumbnail.shared.dismiss(animated: false)

        // 快捷键不会切换前台 App：此刻最前面的就是用户正在用的那个。
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let mouse = NSEvent.mouseLocation
        isCapturing = true
        Task { @MainActor in
            defer { isCapturing = false }
            do {
                let result = try await captureService.captureAllScreens()
                let dockLevel = Int(CGWindowLevelForKey(.dockWindow))
                let windows = result.windows.windows
                    .filter { $0.layer >= 0 && $0.layer < dockLevel }
                    .map { (frame: result.converter.appKitRect(fromCG: $0.frame), pid: $0.ownerPID) }
                let target = InstantCapture.target(
                    for: kind, screens: result.displays.map(\.geometry.frame), windows: windows,
                    frontPID: frontPID, mouse: mouse, lastRegion: Preferences.lastRegion
                )
                guard let target, result.displays.indices.contains(target.screen) else {
                    Toast.shared.show(kind.failureMessage, near: CGRect(origin: mouse, size: .zero))
                    return
                }
                let display = result.displays[target.screen]
                let local = display.geometry.localRect(fromGlobal: target.rect)
                guard let image = ImageExporter.compose(image: display.image, geometry: display.geometry, selection: local)
                else { return }
                Log.capture.notice("直接截图：\(image.width, privacy: .public) × \(image.height, privacy: .public) px")
                OutputPipeline.deliver(image, anchor: target.rect, scale: display.geometry.scale)
            } catch {
                Log.capture.error("截图失败：\(error.localizedDescription, privacy: .public)")
                presentError(error)
            }
        }
    }

    /// 延时截图：倒计时结束后开始普通截图；倒计时期间再按一次取消。
    func startDelayedCapture() {
        if CaptureCountdown.shared.isRunning {
            CaptureCountdown.shared.cancel()
            return
        }
        guard !LongScreenshotController.shared.isActive, !isCapturing, !overlay.isPresenting else { return }
        guard PermissionChecker.hasScreenRecordingAccess else {
            onboarding.show()
            return
        }
        CaptureCountdown.shared.start(seconds: Preferences.captureDelay) { [weak self] in
            self?.startCapture()
        }
    }

    /// 快速贴图：截图进行中时贴当前选区，否则贴剪贴板内容（或最近一次截图）。
    func pinClipboard() {
        if overlay.isPresenting {
            guard !AirDropShare.shared.isSharing else { return }
            if overlay.activeSelection != nil { overlay.pinToDesktop() }
            return
        }
        guard !isCapturing else { return }
        QuickPin.run()
    }

    @objc private func screenParametersChanged() {
        Log.app.notice("显示器配置变化，刷新缓存")
        if overlay.isPresenting {
            overlay.dismiss()
        }
        overlay.preparePanels()
        if PermissionChecker.hasScreenRecordingAccess {
            captureService.refreshContent()
        }
    }

    // MARK: 菜单动作

    private func openSaveDirectory() {
        do {
            let url = try Preferences.ensureSaveDirectory()
            NSWorkspace.shared.open(url)
        } catch {
            presentError(error)
        }
    }

    private func presentError(_ error: Error) {
        NSApp.activate()
        let alert = NSAlert(error: error)
        alert.runModal()
    }
}
