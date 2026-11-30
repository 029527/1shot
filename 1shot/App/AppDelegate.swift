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
                || PinManager.shared.count > 0 || hasWindow
        }
        UpdateService.shared.start()

        Log.app.notice("1shot 已启动，屏幕录制权限：\(PermissionChecker.hasScreenRecordingAccess, privacy: .public)")

        // 第一次打开：显示使用指南（权限、快捷键、基本操作）。
        onboarding.showAtLaunchIfNeeded()
    }

    /// 在启动台、Finder、Spotlight 等处再次打开 1shot：打开设置窗口。
    /// 菜单栏图标被隐藏或被刘海挤掉时，这是找回入口的办法（与 Rectangle、Maccy 的做法一致）。
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow.show()
        return true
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
        guard !isCapturing else {
            Log.capture.notice("截图进行中，忽略快捷键")
            return
        }

        let stopwatch = Stopwatch()

        guard PermissionChecker.hasScreenRecordingAccess else {
            // 没有权限：打开使用指南，里面有实时的权限状态、直达系统设置和重新启动的按钮。
            onboarding.show()
            return
        }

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

    /// 快速贴图：截图进行中时贴当前选区，否则贴剪贴板内容（或最近一次截图）。
    func pinClipboard() {
        if overlay.isPresenting {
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
