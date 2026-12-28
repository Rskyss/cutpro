import AVFoundation
import CoreMedia
import Foundation

/// 录屏音频统一输出规格：48kHz 立体声交错 Float32 PCM（最终由 AVAssetWriter 编码为唯一一条 AAC 音轨）
enum RecorderAudioFormat {
    static let sampleRate: Double = 48_000
    static let sampleRateInt: Int32 = 48_000
    static let channels: Int = 2
    static let chunkFrames: Int = 1024
    /// 混音对齐前瞻窗口（100ms）：等待双源回调同时到达后再合并输出，避免音画与双源微小先后差
    static let lookaheadFrames: Int64 = 4_800
    /// 连续流微抖动吸附阈值（±40ms）：吸收正负 ±15~20ms 对称抖动（最大跳变跨度 30~40ms），消除缝隙或爆音
    static let jitterToleranceFrames: Int64 = 1_920
    /// 重新接通音源时的微淡入帧数，防止阶跃杂音
    static let fadeInFrames: Int = 32
    /// 异常超前时钟跳变上限（2 秒）：防御个别外接声卡/蓝牙设备时钟故障造成缓冲暴涨或磁盘写爆
    static let maxFutureOffsetFrames: Int64 = 96_000
}

/// 从 ScreenCaptureKit（Planar 2ch Float32）或 AVCaptureSession（常见 Mono/Stereo Int16/Float32）提取统一 48kHz 立体声 Float32 采样
enum PCMAudioExtractor {
    static func extractStereo48kFloat(from sampleBuffer: CMSampleBuffer) -> [Float]? {
        guard sampleBuffer.isValid,
              let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc) else {
            return nil
        }
        let asbd = asbdPtr.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM,
              (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) == 0,
              asbd.mSampleRate >= 4_000,
              asbd.mSampleRate <= 384_000,
              asbd.mChannelsPerFrame >= 1,
              asbd.mChannelsPerFrame <= 32 else {
            return nil
        }

        let inputFrames = CMSampleBufferGetNumSamples(sampleBuffer)
        // 防御异常驱动上报超大单包帧数触发内存暴涨崩溃
        guard inputFrames > 0, inputFrames <= 480_000 else { return nil }

        // 关键防坑：ScreenCaptureKit .audio 输出为 2 声道非交错 Planar Float32（mNumberBuffers == 2），
        // 且 macOS CoreMedia 要求必须先探测精确的 bufferListSizeNeededOut，再用该精确大小分配与传入。
        var neededSize = 0
        let probeStatus = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &neededSize,
            bufferListOut: nil,
            bufferListSize: 0,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: nil
        )
        guard probeStatus == noErr, neededSize >= MemoryLayout<AudioBufferList>.size else { return nil }

        let rawABL = UnsafeMutableRawPointer.allocate(byteCount: neededSize, alignment: max(16, MemoryLayout<AudioBufferList>.alignment))
        defer { rawABL.deallocate() }
        let ablMutable = rawABL.assumingMemoryBound(to: AudioBufferList.self)

        var retainedBlockBuffer: CMBlockBuffer?
        let status = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer,
            bufferListSizeNeededOut: &neededSize,
            bufferListOut: ablMutable,
            bufferListSize: neededSize,
            blockBufferAllocator: kCFAllocatorDefault,
            blockBufferMemoryAllocator: kCFAllocatorDefault,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,
            blockBufferOut: &retainedBlockBuffer
        )
        let ablPtr = UnsafeMutableAudioBufferListPointer(ablMutable)
        guard status == noErr, ablPtr.count > 0 else { return nil }
        // 显式保活 retainedBlockBuffer 直至函数拷贝完采样
        return withExtendedLifetime(retainedBlockBuffer) {
            let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
            let isSignedInt = (asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger) != 0
            let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
            let bits = Int(asbd.mBitsPerChannel)
            let channelCount = Int(asbd.mChannelsPerFrame)

            var stereo = [Float](repeating: 0, count: inputFrames * 2)

            if isNonInterleaved || ablPtr.count >= 2 {
                // 非交错 Planar：每声道一个独立 AudioBuffer（空指针与字节长度严格成对绑定）
                guard let leftBuf = ablPtr[0].mData else { return nil }
                let leftByteLen = Int(ablPtr[0].mDataByteSize)
                let hasSecondBuffer = (ablPtr.count >= 2 && ablPtr[1].mData != nil)
                let rightBuf = hasSecondBuffer ? ablPtr[1].mData! : leftBuf
                let rightByteLen = hasSecondBuffer ? Int(ablPtr[1].mDataByteSize) : leftByteLen

                if isFloat && bits == 32 {
                    let avail = min(inputFrames, leftByteLen / MemoryLayout<Float>.size, rightByteLen / MemoryLayout<Float>.size)
                    let lp = leftBuf.assumingMemoryBound(to: Float.self)
                    let rp = rightBuf.assumingMemoryBound(to: Float.self)
                    for i in 0..<avail {
                        stereo[i * 2] = sanitizeSample(lp[i])
                        stereo[i * 2 + 1] = sanitizeSample(rp[i])
                    }
                } else if isSignedInt && bits == 16 {
                    let avail = min(inputFrames, leftByteLen / MemoryLayout<Int16>.size, rightByteLen / MemoryLayout<Int16>.size)
                    let lp = leftBuf.assumingMemoryBound(to: Int16.self)
                    let rp = rightBuf.assumingMemoryBound(to: Int16.self)
                    let scale: Float = 1.0 / 32768.0
                    for i in 0..<avail {
                        stereo[i * 2] = sanitizeSample(Float(lp[i]) * scale)
                        stereo[i * 2 + 1] = sanitizeSample(Float(rp[i]) * scale)
                    }
                } else if isSignedInt && bits == 32 {
                    let avail = min(inputFrames, leftByteLen / MemoryLayout<Int32>.size, rightByteLen / MemoryLayout<Int32>.size)
                    let lp = leftBuf.assumingMemoryBound(to: Int32.self)
                    let rp = rightBuf.assumingMemoryBound(to: Int32.self)
                    let scale: Float = 1.0 / 2147483648.0
                    for i in 0..<avail {
                        stereo[i * 2] = sanitizeSample(Float(lp[i]) * scale)
                        stereo[i * 2 + 1] = sanitizeSample(Float(rp[i]) * scale)
                    }
                } else {
                    return nil
                }
            } else {
                // 交错布局：所有声道交替放在 ablPtr[0]
                guard let dataPtr = ablPtr[0].mData else { return nil }
                let byteLen = Int(ablPtr[0].mDataByteSize)

                if isFloat && bits == 32 {
                    let totalSamples = byteLen / MemoryLayout<Float>.size
                    let avail = min(inputFrames, totalSamples / channelCount)
                    let p = dataPtr.assumingMemoryBound(to: Float.self)
                    for i in 0..<avail {
                        let base = i * channelCount
                        let l = sanitizeSample(p[base])
                        let r = channelCount >= 2 ? sanitizeSample(p[base + 1]) : l
                        stereo[i * 2] = l
                        stereo[i * 2 + 1] = r
                    }
                } else if isSignedInt && bits == 16 {
                    let totalSamples = byteLen / MemoryLayout<Int16>.size
                    let avail = min(inputFrames, totalSamples / channelCount)
                    let p = dataPtr.assumingMemoryBound(to: Int16.self)
                    let scale: Float = 1.0 / 32768.0
                    for i in 0..<avail {
                        let base = i * channelCount
                        let l = sanitizeSample(Float(p[base]) * scale)
                        let r = channelCount >= 2 ? sanitizeSample(Float(p[base + 1]) * scale) : l
                        stereo[i * 2] = l
                        stereo[i * 2 + 1] = r
                    }
                } else if isSignedInt && bits == 32 {
                    let totalSamples = byteLen / MemoryLayout<Int32>.size
                    let avail = min(inputFrames, totalSamples / channelCount)
                    let p = dataPtr.assumingMemoryBound(to: Int32.self)
                    let scale: Float = 1.0 / 2147483648.0
                    for i in 0..<avail {
                        let base = i * channelCount
                        let l = sanitizeSample(Float(p[base]) * scale)
                        let r = channelCount >= 2 ? sanitizeSample(Float(p[base + 1]) * scale) : l
                        stereo[i * 2] = l
                        stereo[i * 2 + 1] = r
                    }
                } else {
                    return nil
                }
            }

            if abs(asbd.mSampleRate - RecorderAudioFormat.sampleRate) > 1.0 {
                return resampleStereoLinear(stereo, from: asbd.mSampleRate, to: RecorderAudioFormat.sampleRate)
            }
            return stereo
        }
    }

    @inline(__always)
    static func sanitizeSample(_ x: Float) -> Float {
        x.isFinite ? max(-1.5, min(1.5, x)) : 0
    }

    /// 线性插值重采样（双声道交错）
    static func resampleStereoLinear(_ input: [Float], from inRate: Double, to outRate: Double) -> [Float] {
        let inFrames = input.count / 2
        guard inFrames > 0, inRate > 1, outRate > 1 else { return [] }
        let ratio = outRate / inRate
        let outFrames = max(1, Int((Double(inFrames) * ratio).rounded()))
        var out = [Float](repeating: 0, count: outFrames * 2)
        let step = inRate / outRate
        for i in 0..<outFrames {
            let srcPos = Double(i) * step
            let idx0 = min(inFrames - 1, Int(srcPos))
            let idx1 = min(inFrames - 1, idx0 + 1)
            let frac = Float(srcPos - Double(idx0))
            out[i * 2] = input[idx0 * 2] * (1 - frac) + input[idx1 * 2] * frac
            out[i * 2 + 1] = input[idx0 * 2 + 1] * (1 - frac) + input[idx1 * 2 + 1] * frac
        }
        return out
    }
}

/// 单路音源滑动缓冲轨道（低开销连续数组 + 自动裁切过期采样，内存恒定不增长）
private struct AudioTrackBuffer {
    var baseFrame: Int64 = 0
    /// 立体声交错样本，长度始终为 2 的倍数
    var samples: [Float] = []
    var expectedNextFrame: Int64?

    mutating func write(
        rawTargetFrame: Int64,
        stereoSamples: [Float],
        minAllowedFrame: Int64
    ) -> Int64? {
        let frameCount = stereoSamples.count / 2
        guard frameCount > 0 else { return nil }

        let writeStart: Int64
        var needsFadeIn = false

        if let expected = expectedNextFrame,
           abs(rawTargetFrame - expected) <= RecorderAudioFormat.jitterToleranceFrames {
            writeStart = max(minAllowedFrame, expected)
        } else {
            writeStart = max(minAllowedFrame, rawTargetFrame)
            needsFadeIn = true
        }

        // 若因 minAllowedFrame 截断了过期前缀，则先用 Int64 判断再转 Int 防极端差值溢出
        let effectiveSkipped64: Int64
        if let expected = expectedNextFrame,
           abs(rawTargetFrame - expected) <= RecorderAudioFormat.jitterToleranceFrames {
            effectiveSkipped64 = max(0, writeStart - expected)
        } else {
            effectiveSkipped64 = max(0, writeStart - rawTargetFrame)
        }
        guard effectiveSkipped64 < Int64(frameCount) else { return nil }
        let effectiveSkipped = Int(effectiveSkipped64)

        let framesToWrite = frameCount - effectiveSkipped
        let writeEnd = writeStart + Int64(framesToWrite)

        if samples.isEmpty {
            baseFrame = writeStart
            samples = [Float](repeating: 0, count: framesToWrite * 2)
        } else if writeStart < baseFrame {
            // 极罕见：新写入早于已有起点，向前补零
            let prependFrames = Int(baseFrame - writeStart)
            var prefix = [Float](repeating: 0, count: prependFrames * 2)
            prefix.append(contentsOf: samples)
            samples = prefix
            baseFrame = writeStart
        }

        let requiredEndIndex = Int(writeEnd - baseFrame) * 2
        if requiredEndIndex > samples.count {
            samples.append(contentsOf: repeatElement(0, count: requiredEndIndex - samples.count))
        }

        let fadeCount = needsFadeIn ? min(RecorderAudioFormat.fadeInFrames, framesToWrite) : 0
        for i in 0..<framesToWrite {
            let srcIdx = (effectiveSkipped + i) * 2
            let dstIdx = Int(writeStart - baseFrame + Int64(i)) * 2
            var l = PCMAudioExtractor.sanitizeSample(stereoSamples[srcIdx])
            var r = PCMAudioExtractor.sanitizeSample(stereoSamples[srcIdx + 1])
            if fadeCount > 0 && i < fadeCount {
                let gain = Float(i) / Float(fadeCount)
                l *= gain
                r *= gain
            }
            samples[dstIdx] = l
            samples[dstIdx + 1] = r
        }

        expectedNextFrame = writeEnd
        return writeEnd
    }

    func sample(atFrame frame: Int64) -> (Float, Float) {
        let offset = frame - baseFrame
        guard offset >= 0 else { return (0, 0) }
        let idx = Int(offset) * 2
        guard idx + 1 < samples.count else { return (0, 0) }
        return (samples[idx], samples[idx + 1])
    }

    mutating func dropFrames(before cutoffFrame: Int64) {
        let dropFrames = cutoffFrame - baseFrame
        guard dropFrames > 0 else { return }
        let currentFrames = Int64(samples.count / 2)
        if dropFrames >= currentFrames {
            samples.removeAll(keepingCapacity: true)
            baseFrame = cutoffFrame
        } else {
            let dropCount = Int(dropFrames) * 2
            samples.removeFirst(dropCount)
            baseFrame = cutoffFrame
        }
    }

    mutating func reset() {
        baseFrame = 0
        samples.removeAll(keepingCapacity: false)
        expectedNextFrame = nil
    }
}

/// 滑动时间轴双源实时混音器（电脑声音 + 麦克风 -> 唯一一条 48kHz 立体声流）
/// 说明：本类非线程安全，调用方（ScreenRecorderEngine）须在串行队列 captureQueue 上访问。
final class LiveAudioMixer {
    struct AudioChunk {
        let startFrame: Int64
        let frameCount: Int
        let stereoSamples: [Float]
    }

    private var systemEnabled: Bool = true
    private var micEnabled: Bool = false

    private var systemTrack = AudioTrackBuffer()
    private var micTrack = AudioTrackBuffer()

    private var nextOutputFrame: Int64 = 0
    private var latestTimelineFrame: Int64 = 0

    func reset(systemEnabled: Bool, micEnabled: Bool) {
        self.systemEnabled = systemEnabled
        self.micEnabled = micEnabled
        systemTrack.reset()
        micTrack.reset()
        nextOutputFrame = 0
        latestTimelineFrame = 0
    }

    func setSystemEnabled(_ enabled: Bool) {
        if systemEnabled != enabled {
            systemEnabled = enabled
            if !enabled {
                systemTrack.expectedNextFrame = nil
            }
        }
    }

    func setMicEnabled(_ enabled: Bool) {
        if micEnabled != enabled {
            micEnabled = enabled
            if !enabled {
                micTrack.expectedNextFrame = nil
            }
        }
    }

    /// 暂停恢复后重置两轨道期望连续游标，触发微淡入对齐避免杂音
    func notifyResumedAfterPause() {
        systemTrack.expectedNextFrame = nil
        micTrack.expectedNextFrame = nil
    }

    func advanceTimeline(toSeconds seconds: Double) {
        guard seconds.isFinite, seconds >= 0 else { return }
        let frame = Int64((seconds * RecorderAudioFormat.sampleRate).rounded())
        if frame > latestTimelineFrame {
            latestTimelineFrame = frame
        }
    }

    func appendSystemAudio(adjustedStartSeconds: Double, stereoSamples: [Float]) {
        guard adjustedStartSeconds.isFinite, adjustedStartSeconds >= 0 else { return }
        let rawTarget = max(0, Int64((adjustedStartSeconds * RecorderAudioFormat.sampleRate).rounded()))
        // 防御外接设备异常时钟超前跳变导致缓冲暴涨或 OOM
        guard rawTarget - nextOutputFrame <= RecorderAudioFormat.maxFutureOffsetFrames else { return }
        let incomingFrames = Int64(stereoSamples.count / 2)
        if !systemEnabled {
            // 关闭期间不混入采样，仅安全推进时间轴以防静默段停滞
            let endFrame = rawTarget + incomingFrames
            if endFrame > latestTimelineFrame { latestTimelineFrame = endFrame }
            return
        }
        if let writeEnd = systemTrack.write(
            rawTargetFrame: rawTarget,
            stereoSamples: stereoSamples,
            minAllowedFrame: nextOutputFrame
        ) {
            if writeEnd > latestTimelineFrame { latestTimelineFrame = writeEnd }
        }
    }

    func appendMicAudio(adjustedStartSeconds: Double, stereoSamples: [Float]) {
        guard adjustedStartSeconds.isFinite, adjustedStartSeconds >= 0 else { return }
        let rawTarget = max(0, Int64((adjustedStartSeconds * RecorderAudioFormat.sampleRate).rounded()))
        // 防御外接麦克风/蓝牙耳机异常时钟超前跳变导致缓冲暴涨或 OOM
        guard rawTarget - nextOutputFrame <= RecorderAudioFormat.maxFutureOffsetFrames else { return }
        let incomingFrames = Int64(stereoSamples.count / 2)
        if !micEnabled {
            let endFrame = rawTarget + incomingFrames
            if endFrame > latestTimelineFrame { latestTimelineFrame = endFrame }
            return
        }
        if let writeEnd = micTrack.write(
            rawTargetFrame: rawTarget,
            stereoSamples: stereoSamples,
            minAllowedFrame: nextOutputFrame
        ) {
            if writeEnd > latestTimelineFrame { latestTimelineFrame = writeEnd }
        }
    }

    /// 吐出已经就绪的 48kHz 立体声混音块
    /// - Parameter flushAllUpToSeconds: 传入非 nil 时用于结束录制收尾，忽略前瞻窗口并把剩余音频全部吐出
    func popReadyChunks(flushAllUpToSeconds: Double? = nil) -> [AudioChunk] {
        var isFlushing = false
        if let flushSec = flushAllUpToSeconds {
            isFlushing = true
            advanceTimeline(toSeconds: flushSec)
        }

        let chunkSize = Int64(RecorderAudioFormat.chunkFrames)
        let lookahead = isFlushing ? Int64(0) : RecorderAudioFormat.lookaheadFrames
        var chunks: [AudioChunk] = []

        while true {
            let available = latestTimelineFrame - nextOutputFrame
            if isFlushing {
                guard available > 0 else { break }
            } else {
                guard available >= lookahead + chunkSize else { break }
            }

            let count = Int(min(chunkSize, available))
            var mixed = [Float](repeating: 0, count: count * 2)
            for i in 0..<count {
                let frame = nextOutputFrame + Int64(i)
                let (sl, sr) = systemTrack.sample(atFrame: frame)
                let (ml, mr) = micTrack.sample(atFrame: frame)
                mixed[i * 2] = Self.softLimit(sl + ml)
                mixed[i * 2 + 1] = Self.softLimit(sr + mr)
            }

            chunks.append(AudioChunk(startFrame: nextOutputFrame, frameCount: count, stereoSamples: mixed))
            nextOutputFrame += Int64(count)
            systemTrack.dropFrames(before: nextOutputFrame)
            micTrack.dropFrames(before: nextOutputFrame)
        }

        return chunks
    }

    /// 平滑软限幅：|x| <= 0.85 时原值线性输出；超过 0.85 时柔和压限在 (-1.0, 1.0) 内，双源叠加不削顶破音
    @inline(__always)
    static func softLimit(_ x: Float) -> Float {
        guard x.isFinite else { return 0 }
        let absX = abs(x)
        if absX <= 0.85 {
            return x
        }
        let excess = Double(absX - 0.85) / 0.15
        let compressed = 0.85 + 0.15 * tanh(excess)
        return x >= 0 ? Float(compressed) : Float(-compressed)
    }
}

/// 将 48kHz 双声道交错 Float32 PCM 打包成 AVAssetWriter 可接受的 CMSampleBuffer
final class PCMSampleBufferBuilder {
    private let formatDescription: CMAudioFormatDescription

    init() throws {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: RecorderAudioFormat.sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 8,
            mFramesPerPacket: 1,
            mBytesPerFrame: 8,
            mChannelsPerFrame: 2,
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var desc: CMAudioFormatDescription?
        let status = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &desc
        )
        guard status == noErr, let created = desc else {
            throw NSError(
                domain: "com.cutpro.audio",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: tr("无法创建音频格式描述", "Failed to create audio format description")]
            )
        }
        self.formatDescription = created
    }

    func makeSampleBuffer(startFrame: Int64, frameCount: Int, stereoSamples: [Float]) -> CMSampleBuffer? {
        guard frameCount > 0, stereoSamples.count >= frameCount * 2 else { return nil }
        let byteCount = frameCount * 2 * MemoryLayout<Float>.size

        var blockBuffer: CMBlockBuffer?
        let st1 = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &blockBuffer
        )
        guard st1 == kCMBlockBufferNoErr, let block = blockBuffer else { return nil }

        let st2 = stereoSamples.withUnsafeBytes { rawBuf -> OSStatus in
            guard let base = rawBuf.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: block,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }
        guard st2 == kCMBlockBufferNoErr else { return nil }

        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(value: startFrame, timescale: RecorderAudioFormat.sampleRateInt)
        let st3 = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: block,
            formatDescription: formatDescription,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard st3 == noErr else { return nil }
        return sampleBuffer
    }
}
