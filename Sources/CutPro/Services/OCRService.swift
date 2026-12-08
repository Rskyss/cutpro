import AppKit
import Vision

/// Apple 原生离线文字识别服务（基于 Vision 框架）
enum OCRService {
    /// 识别图像中的全部文本块与拼接纯文本
    static func recognizeText(in image: NSImage) async -> (fullText: String, blocks: [OCRTextBlock]) {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return ("", [])
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP"]

                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                do {
                    try handler.perform([request])
                    let observations = request.results ?? []
                    var blocks: [OCRTextBlock] = []
                    var lines: [String] = []
                    for obs in observations {
                        guard let candidate = obs.topCandidates(1).first else { continue }
                        let str = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !str.isEmpty else { continue }
                        lines.append(str)
                        let box = obs.boundingBox // 左下角原点 0...1
                        let topLeftRect = CGRect(
                            x: box.origin.x,
                            y: 1.0 - box.origin.y - box.size.height,
                            width: box.size.width,
                            height: box.size.height
                        )
                        blocks.append(OCRTextBlock(text: str, normalizedTopLeftRect: topLeftRect))
                    }
                    continuation.resume(returning: (lines.joined(separator: "\n"), blocks))
                } catch {
                    continuation.resume(returning: ("", []))
                }
            }
        }
    }
}
