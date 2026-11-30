import AppKit
import CoreGraphics

/// 屏幕录制权限检查。引导界面见 `OnboardingWindowController`。
enum PermissionChecker {
    static var hasScreenRecordingAccess: Bool {
        CGPreflightScreenCaptureAccess()
    }

    private static let screenRecordingSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
    )!

    /// 打开「系统设置 › 隐私与安全性 › 屏幕录制」。
    static func openScreenRecordingSettings() {
        _ = CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(screenRecordingSettingsURL)
    }
}
