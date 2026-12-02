import AppKit

/// 重启本 App（切换界面语言、授权后、安装更新后用）。
///
/// 先退出、等进程结束后再打开：两个实例同时存在时，新实例注册不到全局快捷键（还被旧实例占着）。
@MainActor
enum AppRelauncher {
    private static let markerKey = "relaunchMarker"
    /// 标记的有效期：重启超过这个时间才完成，就当作用户自己打开的。
    static let markerLifetime: TimeInterval = 120

    /// 重启前调用：下次启动时知道是自动重启，不弹设置窗口。
    static func markRelaunch(defaults: UserDefaults = .standard, now: Date = Date()) {
        defaults.set(now, forKey: markerKey)
    }

    /// 启动时调用：读出并清除标记。返回这次启动是不是刚才的自动重启。
    static func consumeRelaunchMarker(defaults: UserDefaults = .standard, now: Date = Date()) -> Bool {
        guard let date = defaults.object(forKey: markerKey) as? Date else { return false }
        defaults.removeObject(forKey: markerKey)
        let age = now.timeIntervalSince(date)
        return age >= 0 && age < markerLifetime
    }

    static func relaunch() {
        markRelaunch()
        let pid = ProcessInfo.processInfo.processIdentifier
        let path = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // 路径和 PID 通过参数传入，不拼进脚本文本。
        process.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$1\"",
                             String(pid), path]
        do {
            try process.run()
        } catch {
            NSAlert(error: error).runModal()
            return
        }
        NSApp.terminate(nil)
    }
}
