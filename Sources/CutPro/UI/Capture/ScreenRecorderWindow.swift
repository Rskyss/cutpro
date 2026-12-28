import AppKit
import Combine
import SwiftUI

/// 录屏会话状态
@MainActor
final class ScreenRecorderState: ObservableObject {
    enum Phase {
        case ready
        case recording
        case paused
        case exporting
        case finished(URL)
    }

    let screen: NSScreen
    let localSelectionRect: CGRect

    @Published var phase: Phase = .ready
    @Published var format: RecordingFormat = .mp4
    @Published var showsCursor: Bool = true
    @Published var recordSystemAudio: Bool
    @Published var recordMicrophone: Bool
    @Published private(set) var isRequestingMicPermission: Bool = false
    @Published var elapsedSeconds: Int = 0

    private let engine = ScreenRecorderEngine()
    private var timerCancellable: AnyCancellable?
    private var isStarting = false
    private var isCancelled = false

    var onBorderColorChanged: ((NSColor) -> Void)?
    var onCloseRequested: (() -> Void)?

    init(screen: NSScreen, localSelectionRect: CGRect) {
        self.screen = screen
        self.localSelectionRect = localSelectionRect
        self.recordSystemAudio = AppState.shared.recordSystemAudio
        let savedMic = AppState.shared.recordMicrophone
        // 静默核验麦克风硬件与授权，不满足时自动回退关闭且绝不主动弹权限窗
        if savedMic && PermissionService.hasAvailableMicrophoneDevice() && PermissionService.microphoneAuthorizationStatus() == .authorized {
            self.recordMicrophone = true
        } else {
            self.recordMicrophone = false
        }
        engine.onRuntimeError = { [weak self] msg in
            Task { @MainActor in
                AppState.shared.showToast(tr("录屏中断：\(msg)", "Recording stopped: \(msg)"))
                self?.cancelAndClose()
            }
        }
        engine.onMicrophoneUnavailable = { [weak self] msg in
            Task { @MainActor in
                self?.recordMicrophone = false
                AppState.shared.showToast(msg)
            }
        }
    }

    var formattedElapsed: String {
        let m = elapsedSeconds / 60
        let s = elapsedSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    func toggleSystemAudio() {
        guard format == .mp4 else { return }
        recordSystemAudio.toggle()
        AppState.shared.recordSystemAudio = recordSystemAudio
        switch phase {
        case .recording, .paused:
            engine.setSystemAudioEnabled(recordSystemAudio)
        default:
            break
        }
    }

    func toggleMicrophone() {
        guard format == .mp4, !isRequestingMicPermission else { return }
        if recordMicrophone {
            recordMicrophone = false
            AppState.shared.recordMicrophone = false
            switch phase {
            case .recording, .paused:
                engine.setMicrophoneEnabled(false)
            default:
                break
            }
            return
        }

        guard PermissionService.hasAvailableMicrophoneDevice() else {
            AppState.shared.showToast(tr("未检测到可用麦克风设备", "No microphone device found"))
            return
        }

        let status = PermissionService.microphoneAuthorizationStatus()
        switch status {
        case .authorized:
            recordMicrophone = true
            AppState.shared.recordMicrophone = true
            switch phase {
            case .recording, .paused:
                engine.setMicrophoneEnabled(true)
            default:
                break
            }
        case .notDetermined:
            isRequestingMicPermission = true
            Task { @MainActor [weak self] in
                let granted = await PermissionService.requestMicrophoneAccess()
                guard let self else { return }
                self.isRequestingMicPermission = false
                // 弹窗期间若会话已取消、已进入导出/完成态，或已切回 GIF，则不错误改写开关与启动硬件
                guard !self.isCancelled, self.format == .mp4 else { return }
                switch self.phase {
                case .exporting, .finished:
                    return
                case .ready, .recording, .paused:
                    break
                }
                if granted {
                    self.recordMicrophone = true
                    AppState.shared.recordMicrophone = true
                    switch self.phase {
                    case .recording, .paused:
                        self.engine.setMicrophoneEnabled(true)
                    default:
                        break
                    }
                } else {
                    self.recordMicrophone = false
                    AppState.shared.recordMicrophone = false
                    AppState.shared.showToast(tr("未开启麦克风权限，可在系统设置中开启", "Microphone access denied — enable in System Settings"))
                }
            }
        case .denied, .restricted:
            recordMicrophone = false
            AppState.shared.recordMicrophone = false
            AppState.shared.showToast(tr("请先在系统设置 → 麦克风中开启 CutPro", "Enable CutPro in System Settings → Microphone"))
            PermissionService.openMicrophoneSettings()
        @unknown default:
            break
        }
    }

    func start() {
        guard case .ready = phase, !isStarting, !isCancelled else { return }
        isStarting = true
        elapsedSeconds = 0
        let chosenFormat = format
        let chosenCursor = showsCursor
        let chosenSystemAudio = (chosenFormat == .mp4) && recordSystemAudio
        let chosenMic = (chosenFormat == .mp4) && recordMicrophone
        let saveDir = AppState.shared.saveDirectoryPath

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                _ = try await self.engine.startRecording(
                    screen: self.screen,
                    localSelectionBottomLeft: self.localSelectionRect,
                    format: chosenFormat,
                    fps: chosenFormat.defaultFPS,
                    showsCursor: chosenCursor,
                    recordSystemAudio: chosenSystemAudio,
                    recordMicrophone: chosenMic,
                    saveDirectoryPath: saveDir
                )
                self.isStarting = false
                if self.isCancelled {
                    self.performStop(discard: true)
                    return
                }
                self.phase = .recording
                self.onBorderColorChanged?(NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 0.95))
                self.startTimer()
            } catch is CancellationError {
                self.isStarting = false
                self.onCloseRequested?()
            } catch {
                self.isStarting = false
                if !self.isCancelled {
                    AppState.shared.showToast(tr("无法启动录屏：\(error.localizedDescription)", "Could not start recording: \(error.localizedDescription)"))
                }
                self.onCloseRequested?()
            }
        }
    }

    func togglePause() {
        switch phase {
        case .recording:
            phase = .paused
            engine.setPaused(true)
            onBorderColorChanged?(NSColor.systemOrange)
        case .paused:
            phase = .recording
            engine.setPaused(false)
            onBorderColorChanged?(NSColor(srgbRed: 0.94, green: 0.27, blue: 0.27, alpha: 0.95))
        default:
            break
        }
    }

    func finishAndSave() {
        guard case .recording = phase else {
            if case .paused = phase {
                performStop(discard: false)
            }
            return
        }
        performStop(discard: false)
    }

    func cancelAndClose() {
        isCancelled = true
        stopTimer()
        if isStarting {
            engine.cancelPendingStart()
            onCloseRequested?()
            return
        }
        switch phase {
        case .recording, .paused:
            performStop(discard: true)
        default:
            onCloseRequested?()
        }
    }

    private func performStop(discard: Bool) {
        stopTimer()
        phase = .exporting
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let url = try await self.engine.stopRecording(discard: discard)
                if discard {
                    self.onCloseRequested?()
                    return
                }
                if let fileURL = url {
                    // 自动把生成的 MP4 / GIF 文件放入剪贴板，微信/访达可直接 ⌘V 发送
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([fileURL as NSURL])
                    self.phase = .finished(fileURL)
                    self.onBorderColorChanged?(NSColor.clear)
                    AppState.shared.showToast(tr("已保存 \(fileURL.lastPathComponent) 并复制文件", "Saved \(fileURL.lastPathComponent) & copied"))
                } else {
                    self.onCloseRequested?()
                }
            } catch {
                AppState.shared.showToast(error.localizedDescription)
                self.onCloseRequested?()
            }
        }
    }

    private func startTimer() {
        stopTimer()
        timerCancellable = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                guard let self, case .recording = self.phase else { return }
                self.elapsedSeconds += 1
            }
    }

    private func stopTimer() {
        timerCancellable?.cancel()
        timerCancellable = nil
    }
}

/// 录屏悬浮控制面板
final class ScreenRecorderPanel: NSPanel {
    var onClosePanel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func mouseDown(with event: NSEvent) {
        performDrag(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onClosePanel?()
            return
        }
        super.keyDown(with: event)
    }
}

/// 区域录屏 / GIF 会话统一调度器
@MainActor
final class ScreenRecorderManager {
    static let shared = ScreenRecorderManager()

    private var borderWindow: PassthroughBorderWindow?
    private var controlPanel: ScreenRecorderPanel?
    private var state: ScreenRecorderState?

    private init() {}

    func startSession(screen: NSScreen, localSelectionRect: CGRect) {
        closeAll()

        let appKitFrame = CGRect(
            x: screen.frame.origin.x + localSelectionRect.origin.x,
            y: screen.frame.origin.y + localSelectionRect.origin.y,
            width: localSelectionRect.width,
            height: localSelectionRect.height
        )

        let sessionState = ScreenRecorderState(screen: screen, localSelectionRect: localSelectionRect)
        self.state = sessionState

        let border = PassthroughBorderWindow(
            appKitSelectionFrame: appKitFrame,
            borderColor: AppState.shared.theme.primaryNSColor,
            isDashed: true
        )
        border.orderFrontRegardless()
        self.borderWindow = border

        sessionState.onBorderColorChanged = { [weak self] color in
            if color == .clear {
                self?.borderWindow?.orderOut(nil)
            } else {
                self?.borderWindow?.updateBorderColor(color)
            }
        }
        sessionState.onCloseRequested = { [weak self] in
            self?.closeAll()
        }

        let barSize = CGSize(width: 476, height: 48)
        let origin = preferredBarOrigin(for: barSize, around: appKitFrame, on: screen)

        let panel = ScreenRecorderPanel(
            contentRect: NSRect(origin: origin, size: barSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ScreenRecorderControlBarView(state: sessionState) { [weak self] in
            self?.closeAll()
        }
        let host = NSHostingView(rootView: view)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        panel.onClosePanel = { [weak sessionState] in
            sessionState?.cancelAndClose()
        }

        self.controlPanel = panel
        panel.orderFrontRegardless()
    }

    func closeAll() {
        state = nil
        borderWindow?.orderOut(nil)
        borderWindow?.close()
        borderWindow = nil
        controlPanel?.orderOut(nil)
        controlPanel?.close()
        controlPanel = nil
    }

    private func preferredBarOrigin(for size: CGSize, around anchor: CGRect, on screen: NSScreen) -> CGPoint {
        let vis = screen.visibleFrame
        var x = anchor.midX - size.width / 2
        x = max(vis.minX + 12, min(x, vis.maxX - size.width - 12))

        // 优先放选区正下方，空间不足则放上方
        var y = anchor.minY - size.height - 12
        if y < vis.minY + 12 {
            y = min(vis.maxY - size.height - 12, anchor.maxY + 12)
        }
        return CGPoint(x: x, y: y)
    }
}

/// 极简深色毛玻璃录屏控制胶囊（准备态 / 录制态 / 导出态 / 完成态）
struct ScreenRecorderControlBarView: View {
    @ObservedObject var state: ScreenRecorderState
    @ObservedObject var appState = AppState.shared
    let onDismissFinished: () -> Void

    var body: some View {
        let theme = appState.theme

        HStack(spacing: 8) {
            switch state.phase {
            case .ready:
                // 格式切换胶囊（MP4 / GIF）
                HStack(spacing: 2) {
                    ForEach(RecordingFormat.allCases) { fmt in
                        let selected = state.format == fmt
                        Button {
                            state.format = fmt
                        } label: {
                            Text(fmt.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(selected ? theme.primaryForegroundColor : .white.opacity(0.76))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(selected ? theme.primaryColor : Color.clear)
                                .cornerRadius(6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(Color.white.opacity(0.08))
                .cornerRadius(8)

                // 鼠标光标显隐开关
                Button {
                    state.showsCursor.toggle()
                } label: {
                    Image(systemName: state.showsCursor ? "cursorarrow.click" : "cursorarrow")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(state.showsCursor ? .white : .white.opacity(0.42))
                        .frame(width: 28, height: 28)
                        .background(state.showsCursor ? Color.white.opacity(0.14) : Color.white.opacity(0.05))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help(state.showsCursor ? tr("已开启：录制鼠标指针", "Cursor visible in recording") : tr("已关闭：隐藏鼠标指针", "Cursor hidden in recording"))

                // 电脑声音 & 麦克风独立开关（GIF 格式自动置灰禁用）
                audioToggleButton(
                    toggle: RecorderAudioToggleState.systemAudio(format: state.format, enabled: state.recordSystemAudio),
                    action: { state.toggleSystemAudio() }
                )
                audioToggleButton(
                    toggle: RecorderAudioToggleState.microphone(format: state.format, enabled: state.recordMicrophone),
                    action: { state.toggleMicrophone() }
                )

                Text("\(Int(state.localSelectionRect.width))×\(Int(state.localSelectionRect.height))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.55))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 4)

                Button {
                    state.start()
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 7, height: 7)
                        Text(tr("开始录制", "Record"))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.90, green: 0.24, blue: 0.24))
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)

                closeIconButton {
                    state.cancelAndClose()
                }

            case .recording, .paused:
                let isPaused: Bool = {
                    if case .paused = state.phase { return true }
                    return false
                }()

                HStack(spacing: 7) {
                    Circle()
                        .fill(isPaused ? Color.orange : Color(red: 0.94, green: 0.27, blue: 0.27))
                        .frame(width: 8, height: 8)
                    Text(state.formattedElapsed)
                        .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                    Text(state.format.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.65))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.10))
                        .cornerRadius(5)
                }

                Spacer(minLength: 8)

                // MP4 录制进行中保留实时声音开关，随时可一键静音/恢复收音
                if state.format == .mp4 {
                    audioToggleButton(
                        toggle: RecorderAudioToggleState.systemAudio(format: state.format, enabled: state.recordSystemAudio),
                        action: { state.toggleSystemAudio() }
                    )
                    audioToggleButton(
                        toggle: RecorderAudioToggleState.microphone(format: state.format, enabled: state.recordMicrophone),
                        action: { state.toggleMicrophone() }
                    )
                }

                // 暂停 / 继续
                Button {
                    state.togglePause()
                } label: {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.92))
                        .frame(width: 30, height: 28)
                        .background(Color.white.opacity(0.11))
                        .cornerRadius(7)
                }
                .buttonStyle(.plain)
                .help(isPaused ? tr("继续录制", "Resume recording") : tr("暂停录制", "Pause recording"))

                // 停止并保存
                Button {
                    state.finishAndSave()
                } label: {
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(theme.primaryForegroundColor)
                            .frame(width: 8, height: 8)
                        Text(tr("完成", "Done"))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundColor(theme.primaryForegroundColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(theme.primaryColor)
                    .cornerRadius(8)
                }
                .buttonStyle(.plain)

                closeIconButton(tip: tr("放弃录制", "Discard recording")) {
                    state.cancelAndClose()
                }

            case .exporting:
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text(state.format == .gif ? tr("正在生成 GIF 动图…", "Creating GIF…") : tr("正在封装视频…", "Saving video…"))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.86))
                Spacer()

            case .finished(let fileURL):
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundColor(.green)
                VStack(alignment: .leading, spacing: 1) {
                    Text(fileURL.lastPathComponent)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(fileSizeText(for: fileURL))
                        .font(.system(size: 10.5))
                        .foregroundColor(.white.opacity(0.56))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 6)
                Button(tr("显示", "Show")) {
                    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                    onDismissFinished()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.11))
                .cornerRadius(7)

                Button(tr("复制", "Copy")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([fileURL as NSURL])
                    AppState.shared.showToast(tr("已复制文件，可直接 ⌘V 粘贴发送", "Copied file — press ⌘V to paste"))
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(theme.primaryForegroundColor)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(theme.primaryColor)
                .cornerRadius(7)

                closeIconButton {
                    onDismissFinished()
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 476, height: 48)
        .background(DesignTokens.glassDarkBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(DesignTokens.glassDarkBorder, lineWidth: 1)
        )
        .cornerRadius(12)
        .shadow(color: .black.opacity(0.45), radius: 16, y: 5)
    }

    private func audioToggleButton(toggle: RecorderAudioToggleState, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: toggle.iconName)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(
                    !toggle.isInteractive
                        ? .white.opacity(0.22)
                        : (toggle.isActive ? .white : .white.opacity(0.42))
                )
                .frame(width: 28, height: 28)
                .background(
                    !toggle.isInteractive
                        ? Color.white.opacity(0.03)
                        : (toggle.isActive ? Color.white.opacity(0.14) : Color.white.opacity(0.05))
                )
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
        .disabled(!toggle.isInteractive)
        .help(toggle.tooltip)
        .accessibilityLabel(toggle.tooltip)
    }

    private func closeIconButton(tip: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.72))
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.08))
                .cornerRadius(7)
        }
        .buttonStyle(.plain)
        .help(tip ?? tr("关闭 ESC", "Close ESC"))
    }

    private func fileSizeText(for url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let bytes = attrs[.size] as? Int64 else {
            return tr("已保存并复制", "Saved & copied")
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + " · " + tr("已复制到剪贴板", "Copied to clipboard")
    }
}
