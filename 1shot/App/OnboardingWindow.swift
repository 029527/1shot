import AppKit
import KeyboardShortcuts
import SwiftUI

/// 使用指南：第一次打开 1shot 时显示，之后可以从菜单栏「使用指南…」或设置里再打开。
///
/// 1shot 没有主窗口也没有程序坞图标，刚装好时用户不知道权限在哪开、快捷键是什么、怎么操作，
/// 这个窗口把三件事放在一起：屏幕录制权限（实时状态 + 直达按钮）、截图快捷键（当场可改）、基本操作。
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    /// 引导进行到哪一步（存在 UserDefaults 里）。
    enum Stage: Int {
        /// 还没显示过。
        case notShown
        /// 显示过但没看完（比如授权后重新启动了）：下次启动接着显示。
        case shown
        case done
    }

    /// 「试截一张」。
    var onTryCapture: () -> Void = {}
    private var window: NSWindow?

    /// 启动时是否要显示。已经有屏幕录制权限又从没显示过，说明是老用户升级上来的，不打扰。
    nonisolated static func shouldShowAtLaunch(stage: Stage, hasScreenRecordingAccess: Bool) -> Bool {
        switch stage {
        case .done: return false
        case .shown: return true
        case .notShown: return !hasScreenRecordingAccess
        }
    }

    /// 返回是否显示了。
    @discardableResult
    func showAtLaunchIfNeeded() -> Bool {
        if Self.shouldShowAtLaunch(stage: Preferences.onboardingStage,
                                   hasScreenRecordingAccess: PermissionChecker.hasScreenRecordingAccess) {
            show()
            return true
        }
        Preferences.onboardingStage = .done
        return false
    }

    func show() {
        if Preferences.onboardingStage == .notShown { Preferences.onboardingStage = .shown }
        if window == nil {
            let hosting = NSHostingController(rootView: OnboardingView(
                onTryCapture: { [weak self] in
                    self?.close()
                    self?.onTryCapture()
                },
                onDone: { [weak self] in self?.close() }
            ))
            hosting.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "1shot 使用指南")
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        window?.bringToFront()
    }

    private func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        Preferences.onboardingStage = .done
        window = nil
    }
}

private struct OnboardingView: View {
    var onTryCapture: () -> Void
    var onDone: () -> Void

    @State private var hasAccess = PermissionChecker.hasScreenRecordingAccess
    /// 点过「打开系统设置」：之后提示可以重新启动。
    @State private var didOpenSystemSettings = false

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            permissionCard
            shortcutCard
            basicsCard
            footer
        }
        .padding(.horizontal, 24)
        .padding(.top, 10)
        .padding(.bottom, 20)
        .frame(width: 540)
        .onReceive(timer) { _ in
            hasAccess = PermissionChecker.hasScreenRecordingAccess
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(String(localized: "欢迎使用 1shot"))
                    .font(.title2.weight(.semibold))
                Text(String(localized: "1shot 待在菜单栏里，没有程序坞图标。按快捷键就能截图、标注、贴图。"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: 权限

    private var permissionCard: some View {
        Card(number: 1, title: String(localized: "允许屏幕录制")) {
            if hasAccess {
                Label(String(localized: "已允许"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button(String(localized: "打开系统设置")) {
                    didOpenSystemSettings = true
                    PermissionChecker.openScreenRecordingSettings()
                }
                .keyboardShortcut(.defaultAction)
            }
        } content: {
            Text(String(localized: "截图必需。截图只保存在你的电脑上，不会上传。"))
            if !hasAccess {
                Text(String(localized: "点「打开系统设置」会直接跳到「隐私与安全性 › 屏幕录制」，在列表里打开 1shot 的开关。"))
                if didOpenSystemSettings {
                    HStack {
                        Label(String(localized: "打开开关后需要重新启动 1shot 才能生效。"), systemImage: "arrow.clockwise.circle")
                            .foregroundStyle(.orange)
                        Spacer()
                        Button(String(localized: "重新启动 1shot")) { AppRelauncher.relaunch() }
                    }
                }
            }
        }
    }

    // MARK: 快捷键

    private var shortcutCard: some View {
        Card(number: 2, title: String(localized: "截图快捷键")) {
            KeyboardShortcuts.Recorder(for: .captureScreen)
        } content: {
            Text(String(localized: "在任何 App 里按下它开始截图。点右边的框可以改成你习惯的按键。"))
            Text(String(localized: "「截图并复制」「贴图」的快捷键在设置 › 快捷键里。"))
        }
    }

    // MARK: 基本操作

    private var basicsCard: some View {
        Card(number: 3, title: String(localized: "基本操作")) {
            EmptyView()
        } content: {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                ForEach(Self.basics, id: \.0) { keys, text in
                    GridRow {
                        Text(keys)
                            .font(.system(.callout, design: .rounded).weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.primary.opacity(0.07)))
                            .gridColumnAlignment(.trailing)
                        Text(text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(String(localized: "选好区域后下方会出现工具栏：标注、贴图、识别文字、长截图。光标停在按钮上会显示名称和快捷键。"))
                .padding(.top, 2)
        }
    }

    private static let basics: [(String, String)] = [
        (String(localized: "单击"), String(localized: "截取光标下高亮的窗口")),
        (String(localized: "拖动"), String(localized: "框选任意区域（按住 ⇧ 是正方形，按住空格可以挪动），松开后还能拖边角调整")),
        (String(localized: "Enter / 双击"), String(localized: "完成：复制到剪贴板并保存")),
        ("Esc", String(localized: "取消截图")),
        (String(localized: "右键"), String(localized: "退回上一步：取消选区，再按一次退出")),
    ]

    private var footer: some View {
        HStack {
            Text(String(localized: "以后可以从菜单栏图标 ›「使用指南…」再打开这个窗口。"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if hasAccess {
                Button(String(localized: "试截一张"), action: onTryCapture)
                Button(String(localized: "开始使用"), action: onDone)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button(String(localized: "稍后再说"), action: onDone)
            }
        }
        .padding(.top, 2)
    }
}

/// 带序号的一块：标题 + 右侧控件 + 下面的说明。
private struct Card<Trailing: View, Content: View>: View {
    var number: Int
    var title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(verbatim: "\(number)")
                    .font(.system(.caption, design: .rounded).weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Color.accentColor))
                Text(title)
                    .font(.headline)
                Spacer()
                trailing
            }
            VStack(alignment: .leading, spacing: 4) {
                content
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(.leading, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }
}
