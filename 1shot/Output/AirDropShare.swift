import AppKit
import UniformTypeIdentifiers

/// 直接打开系统的 AirDrop 设备选择器。保留服务和图片直到发送结束或用户取消。
@MainActor
final class AirDropShare: NSObject, NSSharingServiceDelegate {
    static let shared = AirDropShare()

    private var active: (service: NSSharingService, item: NSItemProvider, anchor: CGRect,
                         completion: (Bool) -> Void)?

    var isSharing: Bool { active != nil }

    /// 由系统按需读取原始像素的 PNG，不需要先保存文件或改动剪贴板。
    static func item(for image: CGImage) -> NSItemProvider {
        let item = NSItemProvider()
        item.suggestedName = FileNamer.fileName(for: Date(), fileExtension: "png")
        // 系统可能分别请求预览和原文件，只编码一次。
        let png = Task.detached(priority: .userInitiated) { ImageEncoder.data(for: image, format: .png) }
        item.registerDataRepresentation(for: .png, visibility: .all) { reply in
            Task {
                if let data = await png.value {
                    reply(data, nil)
                } else {
                    reply(nil, FileSaverError.encodingFailed)
                }
            }
            return nil
        }
        return item
    }

    func share(_ image: CGImage, near anchor: CGRect,
               service: NSSharingService? = NSSharingService(named: .sendViaAirDrop),
               completion: @escaping (Bool) -> Void = { _ in }) {
        let item = Self.item(for: image)
        guard !isSharing, let service, service.canPerform(withItems: [item]) else {
            completion(false)
            Toast.shared.show(String(localized: "AirDrop 暂时不可用"), near: anchor)
            return
        }
        active = (service, item, anchor, completion)
        service.delegate = self
        HoverTip.shared.hide()
        NSApp.activate()
        service.perform(withItems: [item])
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        finish(sharingService, error: nil)
    }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        finish(sharingService, error: error)
    }

    private func finish(_ service: NSSharingService, error: Error?) {
        guard let request = active, request.service === service else { return }
        active = nil
        service.delegate = nil
        request.completion(error == nil)
        if let error, (error as? CocoaError)?.code != .userCancelled {
            Toast.shared.show(String(localized: "AirDrop 发送失败"), near: request.anchor)
        }
    }
}
