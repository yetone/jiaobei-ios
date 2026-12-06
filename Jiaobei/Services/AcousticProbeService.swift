import AVFoundation
import Foundation

enum AcousticProbeError: LocalizedError, Sendable {
    case microphonePermissionDenied
    case audioRouteNotA2DP(currentOutput: String)
    case builtInMicUnavailable(currentInput: String)
    case engineFailed(String)
    case emptyRecording

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "未授权麦克风权限，请在系统「设置 → 隐私与安全性 → 麦克风」中允许博杯使用机身麦克风。"
        case .audioRouteNotA2DP(let currentOutput):
            return "当前音频输出未路由到 AirPods 立体声 A2DP（当前为：\(currentOutput)）。请确认两只 AirPods 已连接且已在蓝牙设置中关闭「自动人耳检测」。"
        case .builtInMicUnavailable(let currentInput):
            return "未能将录音输入固定到 iPhone 机身麦克风（当前为：\(currentInput)），无法分离左右耳立体声通道。"
        case .engineFailed(let detail):
            return "声学探测引擎启动失败：\(detail)"
        case .emptyRecording:
            return "未采集到有效麦克风采样数据，请重试。"
        }
    }
}

/// 线程安全的实时音频采样收集器（供 AVAudioNode tap 回调写入，避免触碰主线程）
private final class AudioSampleCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private let maxSamples: Int

    init(expectedSamples: Int) {
        self.maxSamples = expectedSamples
        self.samples.reserveCapacity(expectedSamples)
    }

    func append(from buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }
        let ptr = channelData[0]

        lock.lock()
        defer { lock.unlock() }
        let remaining = maxSamples - samples.count
        guard remaining > 0 else { return }
        let toCopy = min(frameCount, remaining)
        samples.append(contentsOf: UnsafeBufferPointer(start: ptr, count: toCopy))
    }

    func snapshot() -> [Float] {
        lock.lock()
        defer { lock.unlock() }
        return samples
    }
}

/// 真实硬件双耳声学探测服务：A2DP 立体声左右分时发声 + iPhone 机身麦克风 48kHz 同步收音
@MainActor
final class AcousticProbeService {
    private var isRunning = false

    /// 请求或检查麦克风权限（iOS 17+ AVAudioApplication）
    func ensureMicrophonePermission() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return true
        case .denied:
            return false
        case .undetermined:
            return await AVAudioApplication.requestRecordPermission()
        @unknown default:
            return false
        }
    }

    /// 临时切入探测路由检查当前真实硬件连接状态（不发声）
    func inspectCurrentRoute(
        suspendAudio: () -> Void,
        resumeAudio: () -> Void
    ) async -> AcousticRouteSnapshot {
        suspendAudio()
        defer { resumeAudio() }

        let session = AVAudioSession.sharedInstance()
        do {
            try configureProbeSession(session)
        } catch {
            // 即便配置失败也诚实返回系统当前真实路由
        }
        return makeRouteSnapshot(from: session)
    }

    /// 执行一次完整的左右耳分时声学探测（耗时约 1.75 秒）
    func runDualProbe(
        requireBluetoothA2DP: Bool = true,
        suspendAudio: () -> Void,
        resumeAudio: () -> Void
    ) async throws -> DualAcousticProbeResult {
        guard !isRunning else {
            throw AcousticProbeError.engineFailed("上一次声学探测尚未结束")
        }
        guard await ensureMicrophonePermission() else {
            throw AcousticProbeError.microphonePermissionDenied
        }

        isRunning = true
        suspendAudio()
        defer {
            isRunning = false
            resumeAudio()
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try configureProbeSession(session)
        } catch {
            throw AcousticProbeError.engineFailed(error.localizedDescription)
        }

        // 等待蓝牙 A2DP 路由短暂稳定
        try? await Task.sleep(for: .milliseconds(120))
        let route = makeRouteSnapshot(from: session)

        if requireBluetoothA2DP && !route.isBluetoothA2DP {
            throw AcousticProbeError.audioRouteNotA2DP(currentOutput: route.outputName)
        }
        if requireBluetoothA2DP && !route.isBuiltInMic {
            throw AcousticProbeError.builtInMicUnavailable(currentInput: route.inputName)
        }

        let engine = AVAudioEngine()
        let playerNode = AVAudioPlayerNode()
        engine.attach(playerNode)

        let outputFormat = engine.outputNode.outputFormat(forBus: 0)
        let outRate = outputFormat.sampleRate > 8000 ? outputFormat.sampleRate : AcousticProbeDSP.defaultSampleRate
        guard let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: outRate, channels: 2) else {
            throw AcousticProbeError.engineFailed("无法创建立体声输出格式")
        }

        engine.connect(playerNode, to: engine.mainMixerNode, format: stereoFormat)

        let (leftSamples, rightSamples) = AcousticProbeDSP.makeStereoProbeBuffers(
            sampleRate: outRate,
            amplitude: AcousticProbeDSP.defaultAmplitude
        )
        let frameCount = AVAudioFrameCount(leftSamples.count)
        guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: stereoFormat, frameCapacity: frameCount),
              let chData = pcmBuffer.floatChannelData else {
            throw AcousticProbeError.engineFailed("无法分配立体声 PCM 缓冲区")
        }
        pcmBuffer.frameLength = frameCount
        leftSamples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress {
                chData[0].update(from: base, count: leftSamples.count)
            }
        }
        rightSamples.withUnsafeBufferPointer { src in
            if let base = src.baseAddress {
                chData[1].update(from: base, count: rightSamples.count)
            }
        }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 8000, inputFormat.channelCount > 0 else {
            throw AcousticProbeError.engineFailed("麦克风输入格式无效（采样率 \(inputFormat.sampleRate) Hz）")
        }
        let inRate = inputFormat.sampleRate
        let expectedSamples = Int(((AcousticProbeDSP.totalRecordingDurationSeconds + 0.15) * inRate).rounded())
        let collector = AudioSampleCollector(expectedSamples: expectedSamples)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { buffer, _ in
            collector.append(from: buffer)
        }

        do {
            engine.prepare()
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            throw AcousticProbeError.engineFailed(error.localizedDescription)
        }

        enqueueStereoBuffer(playerNode, buffer: pcmBuffer)
        playerNode.play()

        let recordMs = Int((AcousticProbeDSP.totalRecordingDurationSeconds * 1000.0).rounded())
        try? await Task.sleep(for: .milliseconds(recordMs))

        playerNode.stop()
        inputNode.removeTap(onBus: 0)
        engine.stop()

        let captured = collector.snapshot()
        guard captured.count >= Int(0.9 * inRate) else {
            throw AcousticProbeError.emptyRecording
        }

        let analyzed = await Task.detached(priority: .userInitiated) {
            AcousticProbeDSP.analyzeRecording(
                samples: captured,
                sampleRate: inRate,
                route: route,
                timestamp: Date()
            )
        }.value

        return analyzed
    }

    // MARK: - AVAudioSession 配置（A2DP 立体声输出 + 机身麦克风测量模式输入）
    private func enqueueStereoBuffer(_ playerNode: AVAudioPlayerNode, buffer: AVAudioPCMBuffer) {
        playerNode.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    private func configureProbeSession(_ session: AVAudioSession) throws {
        // 关键：仅允许 .allowBluetoothA2DP（绝不加 .allowBluetooth HFP），并启用 .measurement 禁用 AGC 与人声均衡
        try session.setCategory(
            .playAndRecord,
            mode: .measurement,
            options: [.allowBluetoothA2DP]
        )
        try? session.setPreferredSampleRate(AcousticProbeDSP.defaultSampleRate)
        try? session.setPreferredIOBufferDuration(0.01)

        if let builtInMic = session.availableInputs?.first(where: { $0.portType == .builtInMic }) {
            try? session.setPreferredInput(builtInMic)
        }

        try session.setActive(true, options: [])
    }

    private func makeRouteSnapshot(from session: AVAudioSession) -> AcousticRouteSnapshot {
        let outPort = session.currentRoute.outputs.first
        let inPort = session.currentRoute.inputs.first

        return AcousticRouteSnapshot(
            outputName: outPort?.portName ?? "无输出设备",
            outputPortType: outPort?.portType.rawValue ?? "none",
            isBluetoothA2DP: outPort?.portType == .bluetoothA2DP,
            inputName: inPort?.portName ?? "无输入设备",
            inputPortType: inPort?.portType.rawValue ?? "none",
            isBuiltInMic: inPort?.portType == .builtInMic,
            sampleRate: session.sampleRate,
            outputVolume: session.outputVolume
        )
    }
}
