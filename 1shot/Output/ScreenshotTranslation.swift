import AppKit
import SwiftUI
import Translation

/// 一次只翻译一种源语言。按行保留 Vision 的位置，避免表格和菜单被拼成一段。
struct ScreenshotTranslation {
    let fromChinese: Bool
    let lines: [RecognizedLine]

    init?(_ observations: [RecognizedLine]) {
        var chinese: [RecognizedLine] = []
        var english: [RecognizedLine] = []
        for line in observations where !line.box.isEmpty {
            let scalars = line.text.unicodeScalars
            if scalars.contains(where: { $0.properties.isIdeographic }) {
                chinese.append(line)
            } else if scalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }) {
                english.append(line)
            }
        }
        guard !chinese.isEmpty || !english.isEmpty else { return nil }
        fromChinese = chinese.count > english.count
        lines = fromChinese ? chinese : english
    }

    @available(macOS 15.0, *)
    func translate(_ image: CGImage, using session: TranslationSession,
                   preview: @MainActor (CGImage) -> Void) async throws -> CGImage? {
        let requests = lines.enumerated().map { index, line in
            TranslationSession.Request(sourceText: line.text, clientIdentifier: String(index))
        }
        // 首行立即显示，其余分批更新，避免每返回一行都重画大图。
        var result: CGImage?
        var pending: [RecognizedLine] = []
        var lastPreview = ContinuousClock.now
        for try await response in session.translate(batch: requests) {
            try Task.checkCancellation()
            guard let key = response.clientIdentifier, let index = Int(key), lines.indices.contains(index) else { continue }
            let text = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text != lines[index].text else { continue }
            pending.append(RecognizedLine(text: text, box: lines[index].box))
            if result == nil || lastPreview.duration(to: .now) >= .milliseconds(400) {
                let frame = try await TranslationRenderer.render(result ?? image, lines: pending)
                try Task.checkCancellation()
                result = frame
                pending.removeAll()
                await preview(frame)
                lastPreview = .now
            }
        }
        if !pending.isEmpty {
            result = try await TranslationRenderer.render(result ?? image, lines: pending)
        }
        return result
    }
}

/// 进度圈挂在翻译按钮上。由 SwiftUI 管理会话和首次下载语言包的系统提示。
@available(macOS 15.0, *)
struct TranslationProgress: View {
    let image: CGImage
    let preview: @MainActor (CGImage) -> Void
    let completion: @MainActor (Result<CGImage, Failure>) -> Void
    @State private var batch: ScreenshotTranslation?

    enum Failure: LocalizedError {
        case noText, recognition, translation, unchanged

        var errorDescription: String? {
            switch self {
            case .noText: return String(localized: "没有识别到可翻译的中文或英文")
            case .recognition: return String(localized: "文字识别失败")
            case .translation: return String(localized: "翻译失败，请检查系统翻译语言包后重试")
            case .unchanged: return String(localized: "译文与原文相同")
            }
        }
    }

    var body: some View {
        if let batch {
            spinner.translationTask(
                source: Locale.Language(identifier: batch.fromChinese ? "zh-Hans" : "en"),
                target: Locale.Language(identifier: batch.fromChinese ? "en" : "zh-Hans")
            ) { session in
                do {
                    let result = try await batch.translate(image, using: session, preview: preview)
                    guard !Task.isCancelled else { return }
                    if let result { completion(.success(result)) }
                    else { completion(.failure(.unchanged)) }
                } catch {
                    if !Task.isCancelled { completion(.failure(.translation)) }
                }
            }
        } else {
            spinner.task {
                do {
                    let lines = try await TextRecognizer.recognize(image)
                    guard !Task.isCancelled else { return }
                    guard let plan = ScreenshotTranslation(lines) else { return completion(.failure(.noText)) }
                    batch = plan
                } catch {
                    if !Task.isCancelled { completion(.failure(.recognition)) }
                }
            }
        }
    }

    private var spinner: some View {
        ProgressView().controlSize(.small).frame(width: 20, height: 20)
    }
}

/// 在原始像素分辨率上绘制，预览和输出共用结果。Vision 和 CGContext 都以左下角为原点。
enum TranslationRenderer {
    enum RenderError: Error { case invalidBitmap }

    static func render(_ image: CGImage, lines: [RecognizedLine]) async throws -> CGImage {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { throw RenderError.invalidBitmap }
        context.draw(image, in: bounds)
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let scale = CGAffineTransform(scaleX: bounds.width, y: bounds.height)
        for line in lines {
            try Task.checkCancellation()
            let rect = line.box.applying(scale).integral.intersection(bounds)
            guard !rect.isEmpty, !line.text.isEmpty else { continue }
            let background = sampleBackground(rect, pixels: pixels, stride: context.bytesPerRow, height: image.height)
            let pad = max(1, rect.height * 0.06)
            context.setFillColor(background)
            context.fill(rect.insetBy(dx: -pad, dy: -pad).integral)
            draw(line.text, in: rect, on: background, context: context)
        }
        guard let output = context.makeImage() else { throw RenderError.invalidBitmap }
        return output
    }

    // 取文字框内均匀分布的样点，按通道取中位数，减少字形像素对底色的影响。
    private static func sampleBackground(_ rect: CGRect, pixels: UnsafePointer<UInt8>, stride: Int, height: Int) -> CGColor {
        var red: [UInt8] = [], green: [UInt8] = [], blue: [UInt8] = []
        for row in 0..<7 {
            let y = height - 1 - Int(rect.minY + rect.height * (CGFloat(row) + 0.5) / 7)
            for column in 0..<13 {
                let x = Int(rect.minX + rect.width * (CGFloat(column) + 0.5) / 13)
                let offset = y * stride + x * 4
                red.append(pixels[offset])
                green.append(pixels[offset + 1])
                blue.append(pixels[offset + 2])
            }
        }
        func median(_ values: [UInt8]) -> CGFloat { CGFloat(values.sorted()[values.count / 2]) / 255 }
        return CGColor(srgbRed: median(red), green: median(green), blue: median(blue), alpha: 1)
    }

    private static func draw(_ text: String, in rect: CGRect, on background: CGColor, context: CGContext) {
        let rgb = background.components!
        let luminance = rgb[0] * 0.299 + rgb[1] * 0.587 + rgb[2] * 0.114
        let string = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: rect.height),
            .foregroundColor: luminance > 0.54 ? NSColor.black : NSColor.white
        ])
        let line = CTLineCreateWithAttributedString(string)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !ink.isEmpty else { return }
        let factor = min(1, rect.width / ink.width, rect.height / ink.height)
        context.saveGState()
        context.clip(to: rect)
        context.translateBy(x: rect.minX - ink.minX * factor, y: rect.midY - ink.midY * factor)
        context.scaleBy(x: factor, y: factor)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }
}
