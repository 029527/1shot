import AppKit
import ImageIO
import QuickLook
import SwiftUI

/// 历史窗口里「光标下的那张」和「正在预览的那张」。空格键由窗口控制器监听（见 `HistoryWindowController`）。
@MainActor
final class HistoryPreviewState: ObservableObject {
    /// 光标悬停的截图。
    @Published var hoveredURL: URL?
    /// 正在用「快速查看」预览的截图（nil 表示没有在预览）。
    @Published var previewURL: URL?

    /// 空格：预览光标下的截图；已经在预览则关闭。返回是否处理了。
    func togglePreview() -> Bool {
        if previewURL != nil {
            previewURL = nil
            return true
        }
        guard let hoveredURL else { return false }
        previewURL = hoveredURL
        return true
    }
}

/// 截图历史窗口：缩略图网格，可预览（空格）、复制、贴图、拖到其他 App、在访达中显示、删除。
struct HistoryView: View {
    @ObservedObject var store: HistoryStore
    @ObservedObject var preview: HistoryPreviewState
    @State private var copiedID: UUID?

    private let columns = [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 14)]

    var body: some View {
        Group {
            if store.items.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text(String(localized: "还没有截图历史"))
                        .foregroundStyle(.secondary)
                    Text(String(localized: "完成、另存为、贴图和长截图都会记录在这里（最多 \(store.limit) 条）。"))
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(store.items) { item in
                            HistoryCard(item: item, url: store.url(for: item), copied: copiedID == item.id,
                                        onCopy: { copy(item) },
                                        onPreview: { preview.previewURL = store.url(for: item) },
                                        onHover: { inside in
                                            let url = store.url(for: item)
                                            if inside {
                                                preview.hoveredURL = url
                                            } else if preview.hoveredURL == url {
                                                preview.hoveredURL = nil
                                            }
                                        },
                                        onPin: { pin(item) },
                                        onReveal: { NSWorkspace.shared.activateFileViewerSelecting([store.url(for: item)]) },
                                        onDelete: { store.remove(item) })
                        }
                    }
                    .padding(16)
                }
            }
        }
        .frame(minWidth: 520, minHeight: 360)
        .quickLookPreview($preview.previewURL)
        .toolbar {
            SwiftUI.ToolbarItem(placement: .automatic) {
                Button(String(localized: "清空历史"), role: .destructive) { confirmClear() }
                    .disabled(store.items.isEmpty)
            }
        }
    }

    private func copy(_ item: HistoryItem) {
        guard let image = store.image(for: item) else { return }
        PasteboardWriter.write(image)
        copiedID = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if copiedID == item.id { copiedID = nil }
        }
    }

    private func pin(_ item: HistoryItem) {
        guard let image = store.image(for: item) else { return }
        PinManager.shared.pin(image, scale: CGFloat(item.scale))
    }

    private func confirmClear() {
        let alert = NSAlert()
        alert.messageText = String(localized: "清空全部截图历史？")
        alert.informativeText = String(localized: "将删除 \(store.items.count) 张历史截图，不影响保存目录里的文件。此操作无法撤销。")
        alert.addButton(withTitle: String(localized: "清空"))
        alert.addButton(withTitle: String(localized: "取消"))
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn {
            store.removeAll()
        }
    }
}

private struct HistoryCard: View {
    let item: HistoryItem
    let url: URL
    let copied: Bool
    let onCopy: () -> Void
    let onPreview: () -> Void
    let onHover: (Bool) -> Void
    let onPin: () -> Void
    let onReveal: () -> Void
    let onDelete: () -> Void

    @State private var thumbnail: NSImage?
    @State private var hovering = false

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        // 按界面语言的习惯排列（中文「11月22日 05:01:02」，英文「Nov 22, 05:01:02」）。
        formatter.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "zh-Hans")
        formatter.setLocalizedDateFormatFromTemplate("MMMdHHmmss")
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.3))
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(4)
                }
                if copied {
                    Text(String(localized: "已复制"))
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .frame(height: 140)
            .onTapGesture(count: 2, perform: onCopy)
            // 把缩略图拖到其他 App（聊天窗口、文档、访达）：拖过去的是原图文件。
            .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }

            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.dateFormatter.string(from: item.date))
                        .font(.callout)
                    Text(verbatim: "\(item.width) × \(item.height)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Spacer()
                iconButton("eye", String(localized: "预览（空格）"), onPreview)
                iconButton("doc.on.doc", String(localized: "复制（双击缩略图也可以）"), onCopy)
                iconButton("pin", String(localized: "贴图到桌面"), onPin)
                iconButton("folder", String(localized: "在访达中显示"), onReveal)
                iconButton("trash", String(localized: "删除"), onDelete)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor.opacity(hovering ? 0.6 : 0), lineWidth: 1.5))
        .onHover {
            hovering = $0
            onHover($0)
        }
        .contextMenu {
            Button(String(localized: "预览"), action: onPreview)
            Button(String(localized: "复制"), action: onCopy)
            Button(String(localized: "贴图到桌面"), action: onPin)
            Button(String(localized: "在访达中显示"), action: onReveal)
            Divider()
            Button(String(localized: "删除"), role: .destructive, action: onDelete)
        }
        .task(id: item.id) {
            thumbnail = await Self.loadThumbnail(url)
        }
    }

    private func iconButton(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private static func loadThumbnail(_ url: URL) async -> NSImage? {
        await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 520,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            return NSImage(cgImage: cgImage, size: .zero)
        }.value
    }
}

/// 历史窗口。
@MainActor
final class HistoryWindowController {
    private var window: NSWindow?
    private let preview = HistoryPreviewState()
    private var keyMonitor: Any?

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: HistoryView(store: .shared, preview: preview))
            let window = NSWindow(contentViewController: hosting)
            window.title = String(localized: "截图历史")
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.setContentSize(CGSize(width: 760, height: 540))
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
            // 空格：预览光标下的截图（和访达一样）。只在历史窗口是 key 窗口时处理。
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                MainActor.assumeIsolated {
                    guard let self, event.window === self.window, event.keyCode == KeyCode.space,
                          event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
                          self.preview.togglePreview() else { return event }
                    return nil
                }
            }
        }
        window?.bringToFront()
    }
}
