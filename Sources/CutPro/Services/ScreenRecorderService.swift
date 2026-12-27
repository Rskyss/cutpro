import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// 区域录屏输出格式
enum RecordingFormat: String, CaseIterable, Identifiable {
    case mp4 = "MP4"
    case gif = "GIF"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .mp4: return "mp4"
        case .gif: return "gif"
        }
    }

    var defaultFPS: Int {
        switch self {
        case .mp4: return 30
        case .gif: return 12
        }
    }
}

enum ScreenRecorderError: LocalizedError {
    case displayNotFound
    case writerInitFailed(String)
    case noFramesCaptured
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .displayNotFound:
            return tr("未找到录屏目标显示器", "Target display not found")
        case .writerInitFailed(let msg):
            return tr("无法初始化视频写入器：\(msg)", "Failed to initialize video writer: \(msg)")
        case .noFramesCaptured:
            return tr("未采集到有效画面帧，请录制更长时间后重试", "No video frames captured — try recording a bit longer")
        case .exportFailed(let msg):
            return tr("导出失败：\(msg)", "Export failed: \(msg)")
        }
    }
}

/// 区域录屏与 GIF 录制核心引擎（基于 ScreenCaptureKit + AVAssetWriter + ImageIO，零外部依赖）
final class ScreenRecorderEngine: NSObject, SCStreamOutput, SCStreamDelegate {
    private let captureQueue = DispatchQueue(label: "com.cutpro.recorder.frames", qos: .userInitiated)
    private let ciContext = CIContext(options: nil)

    private var stream: SCStream?
    private var format: RecordingFormat = .mp4
    private var outputURL: URL?
    private var targetFPS: Int = 30

    // MP4 写入器组件
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var hasStartedSession = false
    private var firstFramePTS: CMTime = .invalid
    private var totalPausedOffset: CMTime = .zero
    private var pauseStartPTS: CMTime = .invalid
    private var lastWrittenPTS: CMTime = .invalid

    // GIF 帧缓存（限制最长边与最大帧数，保证轻量与稳定）
    private var gifFrames: [CGImage] = []
    private var gifFrameDelay: Double = 1.0 / 12.0
    private var lastGifSampleTime: CFAbsoluteTime = 0
    private let maxGifFrames = 600

    private var isPausedFlag = false
    private var isStoppingFlag = false
    private var frameCount = 0

    var onRuntimeError: ((String) -> Void)?

    /// 启动选区录屏（MP4 或 GIF）
    func startRecording(
        screen: NSScreen,
        localSelectionBottomLeft: CGRect,
        format: RecordingFormat,
        fps: Int,
        showsCursor: Bool,
        saveDirectoryPath: String
    ) async throws -> URL {
        guard let displayNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw ScreenRecorderError.displayNotFound
        }
        let displayID = CGDirectDisplayID(displayNum.uint32Value)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenRecorderError.displayNotFound
        }

        // 排除 CutPro 自身进程，保证虚线录屏框和控制条绝不入镜
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = content.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: scDisplay, excludingApplications: excludedApps, exceptingWindows: [])

        // AppKit 局部左下角坐标 -> ScreenCaptureKit 左上角点坐标
        let sourceRect = CGRect(
            x: localSelectionBottomLeft.origin.x,
            y: screen.frame.height - localSelectionBottomLeft.maxY,
            width: localSelectionBottomLeft.width,
            height: localSelectionBottomLeft.height
        ).integral

        let scale = screen.backingScaleFactor
        let rawPixelW = max(32, Int((sourceRect.width * scale).rounded()))
        let rawPixelH = max(32, Int((sourceRect.height * scale).rounded()))

        let outW: Int
        let outH: Int
        if format == .gif {
            // GIF 自动控制最长边 <= 960px，兼顾清晰与轻量化体积
            let maxSide: Double = 960.0
            let ratio = min(1.0, maxSide / Double(max(rawPixelW, rawPixelH)))
            outW = Self.evenDimension(Int((Double(rawPixelW) * ratio).rounded()))
            outH = Self.evenDimension(Int((Double(rawPixelH) * ratio).rounded()))
        } else {
            // MP4 保持高清偶数分辨率（最高限制 3840 防止超大屏编码器过载）
            let maxSide: Double = 3840.0
            let ratio = min(1.0, maxSide / Double(max(rawPixelW, rawPixelH)))
            outW = Self.evenDimension(Int((Double(rawPixelW) * ratio).rounded()))
            outH = Self.evenDimension(Int((Double(rawPixelH) * ratio).rounded()))
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let prefix = (format == .gif) ? "CutPro_GIF" : "CutPro_Rec"
        let fileURL = URL(fileURLWithPath: saveDirectoryPath)
            .appendingPathComponent("\(prefix)_\(formatter.string(from: Date())).\(format.fileExtension)")
        try? FileManager.default.removeItem(at: fileURL)

        // 重置内部状态
        captureQueue.sync {
            self.format = format
            self.outputURL = fileURL
            self.targetFPS = max(6, fps)
            self.gifFrameDelay = 1.0 / Double(max(6, fps))
            self.gifFrames.removeAll()
            self.lastGifSampleTime = 0
            self.hasStartedSession = false
            self.firstFramePTS = .invalid
            self.totalPausedOffset = .zero
            self.pauseStartPTS = .invalid
            self.lastWrittenPTS = .invalid
            self.isPausedFlag = false
            self.isStoppingFlag = false
            self.frameCount = 0
            self.assetWriter = nil
            self.videoInput = nil
            self.pixelBufferAdaptor = nil
        }

        if format == .mp4 {
            try setupMP4Writer(url: fileURL, width: outW, height: outH, fps: fps)
        }

        let config = SCStreamConfiguration()
        config.sourceRect = sourceRect
        config.width = outW
        config.height = outH
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(6, fps)))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.showsCursor = showsCursor
        config.capturesAudio = false
        config.queueDepth = 5

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
        self.stream = scStream
        try await scStream.startCapture()
        return fileURL
    }

    func setPaused(_ paused: Bool) {
        captureQueue.async {
            guard !self.isStoppingFlag else { return }
            self.isPausedFlag = paused
        }
    }

    /// 停止录制并完成文件导出（discard = true 时直接丢弃文件）
    func stopRecording(discard: Bool = false) async throws -> URL? {
        captureQueue.sync {
            self.isStoppingFlag = true
        }

        if let scStream = stream {
            try? await scStream.stopCapture()
            self.stream = nil
        }

        // 等待帧队列中尚未处理完的帧自然结束
        let (finalFormat, finalURL, framesCollected, collectedGifFrames, frameDelay, writer, input) = captureQueue.sync {
            (self.format, self.outputURL, self.frameCount, self.gifFrames, self.gifFrameDelay, self.assetWriter, self.videoInput)
        }

        if discard {
            if let writer, writer.status == .writing {
                writer.cancelWriting()
            }
            if let finalURL {
                try? FileManager.default.removeItem(at: finalURL)
            }
            captureQueue.sync {
                self.gifFrames.removeAll()
                self.assetWriter = nil
                self.videoInput = nil
                self.pixelBufferAdaptor = nil
            }
            return nil
        }

        guard let finalURL else {
            throw ScreenRecorderError.exportFailed(tr("缺少输出文件路径", "Missing output file path"))
        }

        if finalFormat == .mp4 {
            guard framesCollected > 0, let writer, let input else {
                writer?.cancelWriting()
                try? FileManager.default.removeItem(at: finalURL)
                throw ScreenRecorderError.noFramesCaptured
            }
            input.markAsFinished()
            await withCheckedContinuation { continuation in
                writer.finishWriting {
                    continuation.resume()
                }
            }
            let status = writer.status
            let errMsg = writer.error?.localizedDescription
            captureQueue.sync {
                self.assetWriter = nil
                self.videoInput = nil
                self.pixelBufferAdaptor = nil
            }
            if status != .completed {
                throw ScreenRecorderError.exportFailed(errMsg ?? tr("视频封装未完成", "Video finalization failed"))
            }
            return finalURL
        } else {
            guard !collectedGifFrames.isEmpty else {
                throw ScreenRecorderError.noFramesCaptured
            }
            try Self.exportGIF(frames: collectedGifFrames, delayTime: frameDelay, to: finalURL)
            captureQueue.sync {
                self.gifFrames.removeAll()
            }
            return finalURL
        }
    }

    // MARK: - SCStreamOutput 回调

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, !isStoppingFlag, sampleBuffer.isValid else { return }

        // 检查 ScreenCaptureKit 帧状态，过滤非完整帧（如空闲心跳帧）
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }

        if isPausedFlag {
            if !pauseStartPTS.isValid {
                pauseStartPTS = rawPTS
            }
            return
        } else if pauseStartPTS.isValid {
            let delta = CMTimeSubtract(rawPTS, pauseStartPTS)
            if delta > .zero {
                totalPausedOffset = CMTimeAdd(totalPausedOffset, delta)
            }
            pauseStartPTS = .invalid
        }

        if format == .mp4 {
            appendMP4Frame(pixelBuffer: pixelBuffer, rawPTS: rawPTS)
        } else {
            appendGIFFrame(pixelBuffer: pixelBuffer)
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let msg = error.localizedDescription
        DispatchQueue.main.async { [weak self] in
            self?.onRuntimeError?(msg)
        }
    }

    // MARK: - MP4 与 GIF 帧处理

    private func setupMP4Writer(url: URL, width: Int, height: Int, fps: Int) throws {
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        } catch {
            throw ScreenRecorderError.writerInitFailed(error.localizedDescription)
        }

        let bitRate = max(2_500_000, width * height * 4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitRate,
                AVVideoExpectedSourceFrameRateKey: fps,
                AVVideoMaxKeyFrameIntervalKey: fps * 2,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true

        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: adaptorAttrs
        )

        guard writer.canAdd(input) else {
            throw ScreenRecorderError.writerInitFailed(tr("无法添加视频轨道", "Cannot add video track"))
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw ScreenRecorderError.writerInitFailed(writer.error?.localizedDescription ?? tr("启动写入失败", "Failed to start writing"))
        }

        captureQueue.sync {
            self.assetWriter = writer
            self.videoInput = input
            self.pixelBufferAdaptor = adaptor
        }
    }

    private func appendMP4Frame(pixelBuffer: CVPixelBuffer, rawPTS: CMTime) {
        guard let writer = assetWriter,
              let input = videoInput,
              let adaptor = pixelBufferAdaptor,
              writer.status == .writing,
              input.isReadyForMoreMediaData else {
            return
        }

        if !hasStartedSession {
            firstFramePTS = rawPTS
            writer.startSession(atSourceTime: .zero)
            hasStartedSession = true
        }

        let adjustedPTS = CMTimeSubtract(CMTimeSubtract(rawPTS, firstFramePTS), totalPausedOffset)
        guard adjustedPTS >= .zero else { return }
        if lastWrittenPTS.isValid && adjustedPTS <= lastWrittenPTS {
            return
        }

        if adaptor.append(pixelBuffer, withPresentationTime: adjustedPTS) {
            lastWrittenPTS = adjustedPTS
            frameCount += 1
        }
    }

    private func appendGIFFrame(pixelBuffer: CVPixelBuffer) {
        guard gifFrames.count < maxGifFrames else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if lastGifSampleTime > 0 && (now - lastGifSampleTime) < gifFrameDelay * 0.85 {
            return
        }
        lastGifSampleTime = now

        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = CGRect(
            x: 0,
            y: 0,
            width: CVPixelBufferGetWidth(pixelBuffer),
            height: CVPixelBufferGetHeight(pixelBuffer)
        )
        if let cg = ciContext.createCGImage(ciImage, from: extent) {
            gifFrames.append(cg)
            frameCount += 1
        }
    }

    /// 导出标准循环播放 GIF 文件
    static func exportGIF(frames: [CGImage], delayTime: Double, to url: URL) throws {
        guard !frames.isEmpty else {
            throw ScreenRecorderError.noFramesCaptured
        }
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.gif.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw ScreenRecorderError.exportFailed(tr("无法创建 GIF 文件", "Failed to create GIF file"))
        }

        let fileProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFLoopCount: 0
            ]
        ]
        CGImageDestinationSetProperties(dest, fileProps as CFDictionary)

        let clampedDelay = max(0.04, min(delayTime, 0.5))
        let frameProps: [CFString: Any] = [
            kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: clampedDelay,
                kCGImagePropertyGIFUnclampedDelayTime: clampedDelay
            ]
        ]
        for cg in frames {
            CGImageDestinationAddImage(dest, cg, frameProps as CFDictionary)
        }
        guard CGImageDestinationFinalize(dest) else {
            throw ScreenRecorderError.exportFailed(tr("GIF 写入未完成", "Failed to finalize GIF"))
        }
    }

    static func evenDimension(_ raw: Int) -> Int {
        let clamped = max(16, raw)
        return clamped % 2 == 0 ? clamped : (clamped - 1)
    }
}
