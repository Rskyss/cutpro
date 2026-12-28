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

/// 录屏双音源开关的纯展示状态（供悬浮控制胶囊与单元测试共用）
struct RecorderAudioToggleState: Equatable {
    let isInteractive: Bool
    let isActive: Bool
    let iconName: String
    let tooltip: String

    static func systemAudio(format: RecordingFormat, enabled: Bool) -> RecorderAudioToggleState {
        guard format == .mp4 else {
            return RecorderAudioToggleState(
                isInteractive: false,
                isActive: false,
                iconName: "speaker.slash.fill",
                tooltip: tr("GIF 动图不支持录制声音", "Audio is not supported in GIF recordings")
            )
        }
        return RecorderAudioToggleState(
            isInteractive: true,
            isActive: enabled,
            iconName: enabled ? "speaker.wave.2.fill" : "speaker.slash.fill",
            tooltip: enabled
                ? tr("电脑声音：已开启（点击静音）", "System audio: On (click to mute)")
                : tr("电脑声音：已静音（点击开启）", "System audio: Muted (click to enable)")
        )
    }

    static func microphone(format: RecordingFormat, enabled: Bool) -> RecorderAudioToggleState {
        guard format == .mp4 else {
            return RecorderAudioToggleState(
                isInteractive: false,
                isActive: false,
                iconName: "mic.slash.fill",
                tooltip: tr("GIF 动图不支持录制声音", "Audio is not supported in GIF recordings")
            )
        }
        return RecorderAudioToggleState(
            isInteractive: true,
            isActive: enabled,
            iconName: enabled ? "mic.fill" : "mic.slash.fill",
            tooltip: enabled
                ? tr("麦克风：已开启（点击闭麦）", "Microphone: On (click to mute)")
                : tr("麦克风：已关闭（点击开启）", "Microphone: Off (click to enable)")
        )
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

/// 区域录屏与 GIF 录制核心引擎（基于 ScreenCaptureKit + AVCaptureSession + AVAssetWriter + ImageIO，零外部依赖）
/// 全部可变状态严格隔离在 captureQueue 与 micQueue 两个串行队列上访问。
final class ScreenRecorderEngine: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let captureQueue = DispatchQueue(label: "com.cutpro.recorder.frames", qos: .userInitiated)
    /// 麦克风会话必须放在独立串行队列，绝不阻塞主线程或视频帧队列
    private let micQueue = DispatchQueue(label: "com.cutpro.recorder.mic", qos: .userInitiated)
    private let ciContext = CIContext(options: nil)

    private var stream: SCStream?
    private var format: RecordingFormat = .mp4
    private var outputURL: URL?
    private var targetFPS: Int = 30

    // MP4 写入器组件（视频 H.264 + 唯一一条 48kHz 立体声 AAC 音轨）
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var pcmBufferBuilder: PCMSampleBufferBuilder?
    private let audioMixer = LiveAudioMixer()

    private var hasStartedSession = false
    private var firstFramePTS: CMTime = .invalid
    private var totalPausedOffset: CMTime = .zero
    private var pauseStartPTS: CMTime = .invalid
    private var lastWrittenPTS: CMTime = .invalid
    private var lastAppendedAudioFrame: Int64 = -1
    private var lastVideoPixelBuffer: CVPixelBuffer?

    // 动态音源状态（在 captureQueue 上读写）
    private var systemAudioEnabled = true
    private var microphoneAudioEnabled = false

    // 麦克风采集会话（仅在 micQueue 上读写）
    private var micSession: AVCaptureSession?
    private var micOutput: AVCaptureAudioDataOutput?
    private var micObservers: [NSObjectProtocol] = []
    private var micSyncClock: CMClock?
    /// 100ms 音频时间轴心跳（仅在 captureQueue 上访问）：防止静止画面且无声超过 2 秒后突然发声被误拦截
    private var audioHeartbeatTimer: DispatchSourceTimer?

    // GIF 帧缓存（限制最长边与最大帧数，保证轻量与稳定）
    private var gifFrames: [CGImage] = []
    private var gifFrameDelay: Double = 1.0 / 12.0
    private var lastGifSampleTime: CFAbsoluteTime = 0
    private let maxGifFrames = 600

    private var isPausedFlag = false
    private var isStoppingFlag = false
    private var isStartCancelled = false
    private var frameCount = 0

    var onRuntimeError: ((String) -> Void)?
    var onMicrophoneUnavailable: ((String) -> Void)?

    deinit {
        audioHeartbeatTimer?.cancel()
        audioHeartbeatTimer = nil
        for observer in micObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        micObservers.removeAll()
        micOutput?.setSampleBufferDelegate(nil, queue: nil)
        micOutput = nil
        if let session = micSession, session.isRunning {
            session.stopRunning()
        }
        micSession = nil
    }

    private func startAudioHeartbeatLocked() {
        stopAudioHeartbeatLocked()
        let timer = DispatchSource.makeTimerSource(queue: captureQueue)
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self,
                  !self.isStoppingFlag,
                  !self.isPausedFlag,
                  self.format == .mp4,
                  self.hasStartedSession,
                  self.firstFramePTS.isValid else {
                return
            }
            let nowHost = CMClockGetTime(CMClockGetHostTimeClock())
            let elapsed = CMTimeSubtract(CMTimeSubtract(nowHost, self.firstFramePTS), self.totalPausedOffset)
            guard elapsed >= .zero else { return }
            self.audioMixer.advanceTimeline(toSeconds: CMTimeGetSeconds(elapsed))
            self.drainReadyAudioChunks()
        }
        self.audioHeartbeatTimer = timer
        timer.resume()
    }

    private func stopAudioHeartbeatLocked() {
        audioHeartbeatTimer?.cancel()
        audioHeartbeatTimer = nil
    }

    /// 供 UI 在异步启动录制途中按下 ESC / 关窗时立即取消，防止采集流或半截文件泄漏
    func cancelPendingStart() {
        captureQueue.sync {
            self.isStartCancelled = true
            self.isStoppingFlag = true
            self.stopAudioHeartbeatLocked()
        }
    }

    /// 清理启动途中被取消产生的写入器与临时文件
    private func cleanupAbortedStart(url: URL?, stream: SCStream? = nil) async {
        if let stream {
            try? await stream.stopCapture()
        }
        let writer = captureQueue.sync { () -> AVAssetWriter? in
            self.stopAudioHeartbeatLocked()
            let w = self.assetWriter
            self.assetWriter = nil
            self.videoInput = nil
            self.audioInput = nil
            self.pixelBufferAdaptor = nil
            self.pcmBufferBuilder = nil
            self.lastVideoPixelBuffer = nil
            self.stream = nil
            return w
        }
        if let writer, writer.status == .writing {
            writer.cancelWriting()
        }
        if let url {
            try? FileManager.default.removeItem(at: url)
        }
        micQueue.sync {
            self.stopMicrophoneCapture()
        }
    }

    /// 启动选区录屏（MP4 支持电脑声音与麦克风实时单轨混音；GIF 保持纯画面无声）
    func startRecording(
        screen: NSScreen,
        localSelectionBottomLeft: CGRect,
        format: RecordingFormat,
        fps: Int,
        showsCursor: Bool,
        recordSystemAudio: Bool,
        recordMicrophone: Bool,
        saveDirectoryPath: String
    ) async throws -> URL {
        guard let displayNum = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            throw ScreenRecorderError.displayNotFound
        }
        captureQueue.sync {
            self.isStartCancelled = false
        }
        let displayID = CGDirectDisplayID(displayNum.uint32Value)
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        if captureQueue.sync(execute: { self.isStartCancelled }) {
            throw CancellationError()
        }
        guard let scDisplay = content.displays.first(where: { $0.displayID == displayID }) else {
            throw ScreenRecorderError.displayNotFound
        }

        // 排除 CutPro 自身进程，保证虚线录屏框、控制条与提示音绝不入镜入声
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

        let wantSystemAudio = (format == .mp4) && recordSystemAudio
        let wantMicAudio = (format == .mp4) && recordMicrophone

        // 若上次异常残留有旧流，先安全停掉避免重复挂载
        if let existingStream = stream {
            try? await existingStream.stopCapture()
            stream = nil
        }

        // 重置内部状态
        let abortedBeforeWriter = captureQueue.sync { () -> Bool in
            guard !self.isStartCancelled else { return true }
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
            self.lastAppendedAudioFrame = -1
            self.lastVideoPixelBuffer = nil
            self.isPausedFlag = false
            self.isStoppingFlag = false
            self.frameCount = 0
            self.assetWriter = nil
            self.videoInput = nil
            self.audioInput = nil
            self.pixelBufferAdaptor = nil
            self.pcmBufferBuilder = nil
            self.systemAudioEnabled = wantSystemAudio
            self.microphoneAudioEnabled = wantMicAudio
            self.audioMixer.reset(systemEnabled: wantSystemAudio, micEnabled: wantMicAudio)
            return false
        }
        if abortedBeforeWriter {
            throw CancellationError()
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
        config.queueDepth = 5

        if format == .mp4 {
            // MP4 模式常驻开启系统音频流，便于用户录制中途随时点开/静音电脑声音而无需重启采集流
            config.capturesAudio = true
            config.excludesCurrentProcessAudio = true
            config.sampleRate = Int(RecorderAudioFormat.sampleRateInt)
            config.channelCount = RecorderAudioFormat.channels
        } else {
            config.capturesAudio = false
        }

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)
        do {
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: captureQueue)
            if format == .mp4 {
                try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: captureQueue)
            }
            self.stream = scStream
            try await scStream.startCapture()
        } catch {
            await cleanupAbortedStart(url: fileURL, stream: nil)
            throw error
        }

        // 若用户在异步启动期间取消关窗，立刻清理采集流与临时文件且绝不启动麦克风
        if captureQueue.sync(execute: { self.isStartCancelled || self.isStoppingFlag }) {
            await cleanupAbortedStart(url: fileURL, stream: scStream)
            throw CancellationError()
        }

        if format == .mp4 {
            captureQueue.sync {
                self.startAudioHeartbeatLocked()
            }
        }

        // 严格遵守隐私与蓝牙音质原则：仅当麦克风开关仍开启时才启动硬件会话
        if wantMicAudio {
            micQueue.async { [weak self] in
                guard let self else { return }
                let shouldStart = self.captureQueue.sync {
                    !self.isStoppingFlag && !self.isStartCancelled && self.format == .mp4 && self.microphoneAudioEnabled
                }
                guard shouldStart else { return }
                self.startMicrophoneCaptureIfNeeded()
            }
        }
        return fileURL
    }

    /// 录制进行中实时切换「电脑声音」静音/恢复
    func setSystemAudioEnabled(_ enabled: Bool) {
        captureQueue.async {
            guard !self.isStoppingFlag, self.format == .mp4 else { return }
            self.systemAudioEnabled = enabled
            self.audioMixer.setSystemEnabled(enabled)
        }
    }

    /// 录制进行中实时切换「麦克风」开启/闭麦（关闭时立即释放麦克风硬件、熄灭橙点）
    func setMicrophoneEnabled(_ enabled: Bool) {
        captureQueue.async {
            guard !self.isStoppingFlag, self.format == .mp4 else { return }
            self.microphoneAudioEnabled = enabled
            self.audioMixer.setMicEnabled(enabled)
        }
        micQueue.async { [weak self] in
            guard let self else { return }
            if enabled {
                // 再次确认状态仍要求开启，避免快速「开麦 -> 关麦」触发无意义的启停闪现
                let shouldStart = self.captureQueue.sync {
                    !self.isStoppingFlag && self.format == .mp4 && self.microphoneAudioEnabled
                }
                guard shouldStart else { return }
                self.startMicrophoneCaptureIfNeeded()
            } else {
                self.stopMicrophoneCapture()
            }
        }
    }

    func setPaused(_ paused: Bool) {
        let nowHost = CMClockGetTime(CMClockGetHostTimeClock())
        captureQueue.async {
            guard !self.isStoppingFlag, self.isPausedFlag != paused else { return }
            self.isPausedFlag = paused
            if paused {
                if self.hasStartedSession && !self.pauseStartPTS.isValid {
                    self.pauseStartPTS = nowHost
                }
            } else {
                if self.pauseStartPTS.isValid {
                    let delta = CMTimeSubtract(nowHost, self.pauseStartPTS)
                    if delta > .zero {
                        self.totalPausedOffset = CMTimeAdd(self.totalPausedOffset, delta)
                    }
                    self.pauseStartPTS = .invalid
                }
                self.audioMixer.notifyResumedAfterPause()
            }
        }
    }

    /// 停止录制并完成文件导出（discard = true 时直接丢弃文件）
    func stopRecording(discard: Bool = false) async throws -> URL? {
        let stopHostTime = CMClockGetTime(CMClockGetHostTimeClock())
        captureQueue.sync {
            self.isStoppingFlag = true
            self.stopAudioHeartbeatLocked()
        }

        // 并行安全停掉系统流与麦克风硬件
        if let scStream = stream {
            try? await scStream.stopCapture()
            self.stream = nil
        }
        micQueue.sync {
            self.stopMicrophoneCapture()
        }

        // 在串行队列中整理收尾状态
        let (finalFormat, finalURL, framesCollected, collectedGifFrames, frameDelay, writer, vInput, _, finalAdjustedPTS) = captureQueue.sync {
            () -> (RecordingFormat, URL?, Int, [CGImage], Double, AVAssetWriter?, AVAssetWriterInput?, AVAssetWriterInput?, CMTime) in
            let endPTS: CMTime
            if self.hasStartedSession && self.firstFramePTS.isValid {
                let effectiveNow = self.isPausedFlag && self.pauseStartPTS.isValid ? self.pauseStartPTS : stopHostTime
                let computed = CMTimeSubtract(CMTimeSubtract(effectiveNow, self.firstFramePTS), self.totalPausedOffset)
                if self.lastWrittenPTS.isValid && self.lastWrittenPTS > computed {
                    endPTS = self.lastWrittenPTS
                } else {
                    endPTS = max(.zero, computed)
                }
            } else {
                endPTS = max(.zero, self.lastWrittenPTS.isValid ? self.lastWrittenPTS : .zero)
            }
            return (
                self.format,
                self.outputURL,
                self.frameCount,
                self.gifFrames,
                self.gifFrameDelay,
                self.assetWriter,
                self.videoInput,
                self.audioInput,
                endPTS
            )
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
                self.audioInput = nil
                self.pixelBufferAdaptor = nil
                self.pcmBufferBuilder = nil
                self.lastVideoPixelBuffer = nil
                self.audioMixer.reset(systemEnabled: false, micEnabled: false)
            }
            return nil
        }

        guard let finalURL else {
            throw ScreenRecorderError.exportFailed(tr("缺少输出文件路径", "Missing output file path"))
        }

        if finalFormat == .mp4 {
            guard framesCollected > 0, let writer, let vInput else {
                writer?.cancelWriting()
                try? FileManager.default.removeItem(at: finalURL)
                throw ScreenRecorderError.noFramesCaptured
            }

            // 静止画面讲解收尾：若音轨比最后一帧画面更长，补写一帧静止尾帧保证音画时长对齐
            captureQueue.sync {
                let gapThreshold = CMTime(value: 1, timescale: 30)
                if let lastPB = self.lastVideoPixelBuffer,
                   let adaptor = self.pixelBufferAdaptor,
                   writer.status == .writing,
                   vInput.isReadyForMoreMediaData,
                   self.lastWrittenPTS.isValid,
                   CMTimeSubtract(finalAdjustedPTS, self.lastWrittenPTS) > gapThreshold {
                    if adaptor.append(lastPB, withPresentationTime: finalAdjustedPTS) {
                        self.lastWrittenPTS = finalAdjustedPTS
                        self.frameCount += 1
                    }
                }
            }

            // 刷出剩余 100ms 前瞻缓冲中的全部混音音频块（所有 AVAssetWriterInput 操作 100% 在 captureQueue 串行执行）
            let pendingChunks = captureQueue.sync {
                self.audioMixer.popReadyChunks(flushAllUpToSeconds: CMTimeGetSeconds(finalAdjustedPTS))
            }
            if !pendingChunks.isEmpty {
                enum FlushStepResult {
                    case done
                    case notReady
                    case aborted
                }
                flushLoop: for chunk in pendingChunks {
                    var retries = 0
                    while retries < 25 {
                        let result = captureQueue.sync { () -> FlushStepResult in
                            guard let w = self.assetWriter,
                                  let aIn = self.audioInput,
                                  let builder = self.pcmBufferBuilder,
                                  w.status == .writing,
                                  self.hasStartedSession else {
                                return .aborted
                            }
                            guard chunk.startFrame > self.lastAppendedAudioFrame else {
                                return .done
                            }
                            guard aIn.isReadyForMoreMediaData else {
                                return .notReady
                            }
                            if let sb = builder.makeSampleBuffer(
                                startFrame: chunk.startFrame,
                                frameCount: chunk.frameCount,
                                stereoSamples: chunk.stereoSamples
                            ), aIn.append(sb) {
                                self.lastAppendedAudioFrame = chunk.startFrame
                            }
                            return .done
                        }
                        if result == .notReady {
                            retries += 1
                            try? await Task.sleep(nanoseconds: 5_000_000)
                            continue
                        }
                        if result == .aborted {
                            break flushLoop
                        }
                        break
                    }
                }
            }

            // 统一在 captureQueue 内串行标记音视频轨道写入完成
            captureQueue.sync {
                if self.hasStartedSession {
                    self.videoInput?.markAsFinished()
                    self.audioInput?.markAsFinished()
                }
            }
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
                self.audioInput = nil
                self.pixelBufferAdaptor = nil
                self.pcmBufferBuilder = nil
                self.lastVideoPixelBuffer = nil
                self.audioMixer.reset(systemEnabled: false, micEnabled: false)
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

    // MARK: - SCStreamOutput 回调（视频帧 & 电脑系统声音）

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !isStoppingFlag, sampleBuffer.isValid else { return }

        switch type {
        case .screen:
            handleScreenSampleBuffer(sampleBuffer)
        case .audio:
            handleSystemAudioSampleBuffer(sampleBuffer)
        default:
            break
        }
    }

    private func handleScreenSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        // 检查 ScreenCaptureKit 帧状态，过滤非完整帧（如空闲心跳帧）
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
           let statusRaw = attachments.first?[.status] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid, !isPausedFlag else { return }

        if format == .mp4 {
            appendMP4Frame(pixelBuffer: pixelBuffer, rawPTS: rawPTS)
        } else {
            appendGIFFrame(pixelBuffer: pixelBuffer)
        }
    }

    private func handleSystemAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard format == .mp4, hasStartedSession, !isPausedFlag, firstFramePTS.isValid else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }
        let adjustedPTS = CMTimeSubtract(CMTimeSubtract(rawPTS, firstFramePTS), totalPausedOffset)
        guard adjustedPTS >= .zero else { return }

        guard let stereo = PCMAudioExtractor.extractStereo48kFloat(from: sampleBuffer) else { return }
        audioMixer.appendSystemAudio(adjustedStartSeconds: CMTimeGetSeconds(adjustedPTS), stereoSamples: stereo)
        drainReadyAudioChunks()
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        let msg = error.localizedDescription
        DispatchQueue.main.async { [weak self] in
            self?.onRuntimeError?(msg)
        }
    }

    // MARK: - AVCaptureAudioDataOutputSampleBufferDelegate 回调（麦克风）

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard sampleBuffer.isValid else { return }
        let rawPTS = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        guard rawPTS.isValid else { return }
        // 统一将麦克风硬件时钟转换至系统 Host Time Clock，消除外接 USB/蓝牙麦时钟源差异导致的音画漂移
        let hostClock = CMClockGetHostTimeClock()
        let hostPTS: CMTime
        if let syncClock = self.micSession?.synchronizationClock ?? self.micSyncClock {
            hostPTS = CMSyncConvertTime(rawPTS, from: syncClock, to: hostClock)
        } else {
            hostPTS = rawPTS
        }
        guard hostPTS.isValid else { return }

        // 在 micQueue 上完成轻量 PCM 转换与重采样，再异步投递到 captureQueue 混音
        guard let stereo = PCMAudioExtractor.extractStereo48kFloat(from: sampleBuffer) else { return }
        captureQueue.async { [weak self] in
            guard let self,
                  !self.isStoppingFlag,
                  self.format == .mp4,
                  self.hasStartedSession,
                  !self.isPausedFlag,
                  self.firstFramePTS.isValid else {
                return
            }
            let adjustedPTS = CMTimeSubtract(CMTimeSubtract(hostPTS, self.firstFramePTS), self.totalPausedOffset)
            guard adjustedPTS >= .zero else { return }
            self.audioMixer.appendMicAudio(adjustedStartSeconds: CMTimeGetSeconds(adjustedPTS), stereoSamples: stereo)
            self.drainReadyAudioChunks()
        }
    }

    // MARK: - 麦克风硬件会话按需启停（仅在 micQueue 上执行）

    private func startMicrophoneCaptureIfNeeded() {
        guard micSession == nil else { return }
        guard let device = AVCaptureDevice.default(for: .audio) else {
            notifyMicUnavailable(tr("未检测到可用麦克风设备，已自动关闭麦克风", "No microphone found — microphone turned off"))
            return
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            notifyMicUnavailable(tr("未开启麦克风权限，已自动关闭麦克风", "Microphone access not granted — turned off"))
            return
        }

        do {
            let session = AVCaptureSession()
            session.beginConfiguration()
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                session.commitConfiguration()
                notifyMicUnavailable(tr("无法连接麦克风输入，已继续录制画面与电脑声音", "Cannot connect microphone — continuing without mic"))
                return
            }
            session.addInput(input)

            let output = AVCaptureAudioDataOutput()
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: RecorderAudioFormat.sampleRate,
                AVNumberOfChannelsKey: RecorderAudioFormat.channels,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false
            ]
            output.setSampleBufferDelegate(self, queue: micQueue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                notifyMicUnavailable(tr("无法初始化麦克风音频输出，已自动关闭麦克风", "Cannot initialize microphone output — turned off"))
                return
            }
            session.addOutput(output)
            session.commitConfiguration()

            let errObserver = NotificationCenter.default.addObserver(
                forName: .AVCaptureSessionRuntimeError,
                object: session,
                queue: nil
            ) { [weak self, weak session] _ in
                self?.micQueue.async { [weak self, weak session] in
                    guard let self, let session, self.micSession === session else { return }
                    self.stopMicrophoneCapture()
                    self.notifyMicUnavailable(tr("麦克风已断开，已继续录制画面与电脑声音", "Microphone disconnected — continuing recording"))
                }
            }

            let disconnectObserver = NotificationCenter.default.addObserver(
                forName: .AVCaptureDeviceWasDisconnected,
                object: device,
                queue: nil
            ) { [weak self, weak session] _ in
                self?.micQueue.async { [weak self, weak session] in
                    guard let self, let session, self.micSession === session else { return }
                    self.stopMicrophoneCapture()
                    self.notifyMicUnavailable(tr("麦克风已拔出，已继续录制画面与电脑声音", "Microphone unplugged — continuing recording"))
                }
            }

            session.startRunning()
            self.micSession = session
            self.micOutput = output
            self.micSyncClock = session.synchronizationClock
            self.micObservers = [errObserver, disconnectObserver]
        } catch {
            notifyMicUnavailable(tr("麦克风启动失败，已继续录制画面与电脑声音", "Microphone failed to start — continuing recording"))
        }
    }

    private func stopMicrophoneCapture() {
        for observer in micObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        micObservers.removeAll()
        micOutput?.setSampleBufferDelegate(nil, queue: nil)
        micOutput = nil
        micSyncClock = nil
        if let session = micSession {
            if session.isRunning {
                session.stopRunning()
            }
            micSession = nil
        }
    }

    private func notifyMicUnavailable(_ message: String) {
        captureQueue.async { [weak self] in
            self?.microphoneAudioEnabled = false
            self?.audioMixer.setMicEnabled(false)
        }
        DispatchQueue.main.async { [weak self] in
            self?.onMicrophoneUnavailable?(message)
        }
    }

    // MARK: - MP4 与 GIF 写入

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

        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true

        let adaptorAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height
        ]
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: adaptorAttrs
        )

        guard writer.canAdd(vInput) else {
            throw ScreenRecorderError.writerInitFailed(tr("无法添加视频轨道", "Cannot add video track"))
        }
        writer.add(vInput)

        // 添加唯一一条标准 48kHz 立体声 AAC 音轨（确保微信/飞书/网页/手机全平台完整有声）
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: RecorderAudioFormat.sampleRate,
            AVNumberOfChannelsKey: RecorderAudioFormat.channels,
            AVEncoderBitRateKey: 128_000
        ]
        let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        aInput.expectsMediaDataInRealTime = true
        guard writer.canAdd(aInput) else {
            throw ScreenRecorderError.writerInitFailed(tr("无法添加音频轨道", "Cannot add audio track"))
        }
        writer.add(aInput)

        let builder: PCMSampleBufferBuilder
        do {
            builder = try PCMSampleBufferBuilder()
        } catch {
            throw ScreenRecorderError.writerInitFailed(error.localizedDescription)
        }

        guard writer.startWriting() else {
            throw ScreenRecorderError.writerInitFailed(writer.error?.localizedDescription ?? tr("启动写入失败", "Failed to start writing"))
        }

        captureQueue.sync {
            self.assetWriter = writer
            self.videoInput = vInput
            self.audioInput = aInput
            self.pixelBufferAdaptor = adaptor
            self.pcmBufferBuilder = builder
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
            lastVideoPixelBuffer = pixelBuffer
            frameCount += 1
            // 用视频帧同步推进混音时间轴：哪怕当前电脑无声且未开麦，也会平稳输出静音对齐帧
            audioMixer.advanceTimeline(toSeconds: CMTimeGetSeconds(adjustedPTS))
            drainReadyAudioChunks()
        }
    }

    private func drainReadyAudioChunks() {
        guard let writer = assetWriter,
              let aInput = audioInput,
              let builder = pcmBufferBuilder,
              writer.status == .writing,
              hasStartedSession else {
            return
        }
        let chunks = audioMixer.popReadyChunks()
        for chunk in chunks {
            guard writer.status == .writing, aInput.isReadyForMoreMediaData else { break }
            // 严格保证音频 PTS 单调递增，杜绝 AVAssetWriter 抛异常闪退
            guard chunk.startFrame > lastAppendedAudioFrame else { continue }
            if let sb = builder.makeSampleBuffer(
                startFrame: chunk.startFrame,
                frameCount: chunk.frameCount,
                stereoSamples: chunk.stereoSamples
            ), aInput.append(sb) {
                lastAppendedAudioFrame = chunk.startFrame
            }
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
