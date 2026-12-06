import SwiftUI
import UIKit

/// 双耳同抛 · 声学感知实验室（真实硬件路由核验 + 正反面声学基线校准 + A/B 命中率实测）
struct AcousticLabSheet: View {
    @Bindable var viewModel: JiaobeiViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var routeSnapshot: AcousticRouteSnapshot?
    @State private var isBusy = false
    @State private var statusBanner: String?
    @State private var errorMessage: String?
    @State private var latestProbe: DualAcousticProbeResult?
    @State private var latestPrediction: AcousticFacePrediction?
    @State private var trials: [AcousticValidationTrial] = []
    @State private var copiedToast = false
    @State private var allowSpeakerDryRun = false

    private var primarySide: EarbudSide {
        if case .streaming(let side) = viewModel.streamState, side != .unknown {
            return side
        }
        return .left
    }

    private var secondarySide: EarbudSide {
        primarySide.opposite
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    hardwareRouteSection
                    calibrationSection
                        .id("calibration")
                    liveTestAndBenchmarkSection
                    experimentalModeSection
                }
                #if targetEnvironment(simulator)
                .task {
                    if ProcessInfo.processInfo.environment["JIAOBEI_LAB_SCROLL"] == "calibration" {
                        try? await Task.sleep(for: .milliseconds(500))
                        proxy.scrollTo("calibration", anchor: .top)
                    }
                }
                #endif
            }
            .navigationTitle("双耳声学实验室")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await refreshRoute()
            }
        }
    }

    // MARK: - 1. 真实硬件路由与安全检查
    private var hardwareRouteSection: some View {
        Section {
            if let route = routeSnapshot {
                LabeledContent("输出路由") {
                    HStack(spacing: 6) {
                        Image(systemName: route.isBluetoothA2DP ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(route.isBluetoothA2DP ? .green : .orange)
                        Text(route.outputName)
                    }
                    .font(.subheadline)
                }

                LabeledContent("输入路由") {
                    HStack(spacing: 6) {
                        Image(systemName: route.isBuiltInMic ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(route.isBuiltInMic ? .green : .orange)
                        Text(route.inputName)
                    }
                    .font(.subheadline)
                }

                LabeledContent("采样率 / 系统音量") {
                    Text("\(Int(route.sampleRate.rounded())) Hz · \(Int((route.outputVolume * 100).rounded()))%")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(route.outputVolume < 0.40 ? Color.orange : Color.secondary)
                }

                LabeledContent("主耳 IMU / 声学副耳") {
                    Text("\(primarySide.displayName)（IMU） / \(secondarySide.displayName)（声学）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在检测真实音频路由…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                Task { await refreshRoute() }
            } label: {
                Label("重新检测音频路由", systemImage: "arrow.clockwise")
            }
            .disabled(isBusy)
        } header: {
            Text("1. 硬件路由（实时读取）")
        } footer: {
            Text("原理：主耳用 Core Motion 陀螺仪，副耳通过 AirPods 立体声 A2DP 依次播放 1.8–14.5 kHz 探测音、由 iPhone 机身麦克风收音分析高频遮挡衰减。测试前请确认两只耳机均已摘下离耳，系统音量建议设在 60%–85%。")
        }
    }

    // MARK: - 2. 正反面声学基线校准
    private var calibrationSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                AirPodsPlacementDiagramView(face: .flatUp)

                Button {
                    Task { await sampleCalibration(face: .flatUp) }
                } label: {
                    HStack {
                        Label("采样：双耳「平面朝上」", systemImage: "waveform.badge.plus")
                        Spacer()
                        if let c = viewModel.acousticCalibration?.leftFlatUp?.sampleCount {
                            Label("已采 \(c) 次", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
            }
            .padding(.vertical, 6)

            VStack(alignment: .leading, spacing: 10) {
                AirPodsPlacementDiagramView(face: .convexUp)

                Button {
                    Task { await sampleCalibration(face: .convexUp) }
                } label: {
                    HStack {
                        Label("采样：双耳「凸面朝上」", systemImage: "waveform.badge.minus")
                        Spacer()
                        if let c = viewModel.acousticCalibration?.leftConvexUp?.sampleCount {
                            Label("已采 \(c) 次", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.green)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
            }
            .padding(.vertical, 6)

            if let cal = viewModel.acousticCalibration, cal.isComplete {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("基线分离度评级")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text(cal.overallQuality.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(qualityColor(cal.overallQuality))
                    }

                    if let dtL = cal.tiltSeparationDB(for: .left),
                       let dpL = cal.peakSeparationDB(for: .left),
                       let compL = cal.compositeSeparationDB(for: .left) {
                        Text(String(format: "左耳：Δ匹配峰 %+.1f dB · Δ频谱倾斜 %+.1f dB · 综合 %.1f dB", dpL, dtL, compL))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if let dtR = cal.tiltSeparationDB(for: .right),
                       let dpR = cal.peakSeparationDB(for: .right),
                       let compR = cal.compositeSeparationDB(for: .right) {
                        Text(String(format: "右耳：Δ匹配峰 %+.1f dB · Δ频谱倾斜 %+.1f dB · 综合 %.1f dB", dpR, dtR, compR))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)

                Button(role: .destructive) {
                    viewModel.resetAcousticCalibration()
                    latestPrediction = nil
                    statusBanner = "已清空声学校准基线"
                } label: {
                    Text("清空声学校准并重采")
                }
                .disabled(isBusy)
            }
        } header: {
            Text("2. 垫面声学基线校准")
        } footer: {
            Text("把两只 AirPods 同时平放在你准备抛掷的床单/垫面上（距手机约 25–50 cm），先同面朝上采样一次，再两只都翻面采样一次。可各采 2–3 次取均值以提升稳定性。")
        }
    }

    // MARK: - 3. 实时单次探测与 A/B 实测命中率
    private var liveTestAndBenchmarkSection: some View {
        Section {
            Button {
                Task { await runLiveTestProbe() }
            } label: {
                HStack {
                    Label(isBusy ? "正在发射声学探测（1.7s）…" : "发射一次双耳声学探测", systemImage: "dot.radiowaves.left.and.right")
                    Spacer()
                    if isBusy {
                        ProgressView()
                    }
                }
            }
            .disabled(isBusy)

            if let statusBanner {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if let probe = latestProbe {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(format: "左右峰间隔：实测 %.1f ms（理论 %.0f ms · 误差 %.1f ms）",
                                probe.measuredInterPeakMs, probe.expectedInterPeakMs, probe.interPeakErrorMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(probe.interPeakErrorMs <= 20 ? Color.secondary : Color.orange)

                    metricRow(label: "左耳", metrics: probe.left)
                    metricRow(label: "右耳", metrics: probe.right)
                }
                .padding(.vertical, 4)
            }

            if let pred = latestPrediction, let probe = latestProbe {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("\(pred.targetSide.displayName)（副耳）判定")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Text("\(pred.predictedFace.title) · \(Int((pred.confidence * 100).rounded()))%")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(pred.isReliable ? Color.primary : Color.orange)
                    }

                    Text(pred.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Button {
                            recordTrial(groundTruth: .flatUp, prediction: pred, probe: probe)
                        } label: {
                            Text("标注实际：平面朝上")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            recordTrial(groundTruth: .convexUp, prediction: pred, probe: probe)
                        } label: {
                            Text("标注实际：凸面朝上")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                    .font(.caption.weight(.medium))
                }
                .padding(.vertical, 4)
            }

            if !trials.isEmpty {
                let hits = trials.filter(\.isCorrect).count
                let rate = Double(hits) / Double(trials.count) * 100.0
                LabeledContent("本次实测命中率") {
                    Text(String(format: "%d / %d（%.1f%%）", hits, trials.count, rate))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(rate >= 85 ? .green : (rate >= 70 ? .orange : .red))
                }

                Button {
                    UIPasteboard.general.string = buildBenchmarkReport()
                    copiedToast = true
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        copiedToast = false
                    }
                } label: {
                    Label(copiedToast ? "已复制实测基线报告" : "复制实测基线数据报告", systemImage: copiedToast ? "checkmark" : "doc.on.doc")
                }

                Button(role: .destructive) {
                    trials.removeAll()
                } label: {
                    Text("清空本次试验记录")
                }
            }
        } header: {
            Text("3. 真机探测与 A/B 命中率验证")
        } footer: {
            Text("建议在床单或软垫上实际抛落 10 次并标注副耳真实朝向，用客观命中率验证当前环境是否可靠。")
        }
    }

    // MARK: - 4. 实验开关：双耳同抛模式
    private var experimentalModeSection: some View {
        Section {
            Toggle(isOn: $viewModel.dualAcousticModeEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("开启「双耳同抛」模式")
                    Text("主耳落地后自动听声辨识另一只耳机，一抛定一卦")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!(viewModel.acousticCalibration?.isComplete ?? false))

            #if DEBUG
            Toggle("允许无 AirPods 时用机身扬声器调试 DSP", isOn: $allowSpeakerDryRun)
                .font(.caption)
                .foregroundStyle(.secondary)
            #endif
        } header: {
            Text("4. 启用到主界面")
        } footer: {
            if !(viewModel.acousticCalibration?.isComplete ?? false) {
                Text("需先完成上方「正反面声学基线校准」才可开启双耳同抛；随时可一键关闭恢复经典单耳连抛模式。")
            } else {
                Text("开启后，同时轻抛两只 AirPods 至已校准的垫面：双杯同步在空中翻滚，主耳落地后自动听声辨识副耳朝向定第二杯；若环境嘈杂辨识失败，可一键重试或退回单耳再抛一次。")
            }
        }
    }

    // MARK: - 子视图与操作
    private func metricRow(label: String, metrics: EarbudAcousticMetrics) -> some View {
        HStack {
            Text(label)
                .font(.caption.weight(.medium))
            Spacer()
            Text(String(format: "SNR %.1f dB · 匹配峰 %.1f dB · 倾斜 %+.1f dB",
                        metrics.matchedSNR_dB, metrics.matchedPeak_dB, metrics.spectralTilt_dB))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(metrics.hasUsableSignal ? Color.secondary : Color.orange)
        }
    }

    private func qualityColor(_ quality: AcousticCalibrationProfile.SeparationQuality) -> Color {
        switch quality {
        case .strong: return .green
        case .moderate: return .orange
        case .weak: return .red
        case .uncalibrated: return .secondary
        }
    }

    private func refreshRoute() async {
        routeSnapshot = await viewModel.inspectAcousticRoute()
    }

    private func sampleCalibration(face: CupFace) async {
        isBusy = true
        errorMessage = nil
        statusBanner = "请保持两只耳机「\(face.title)」静置不动…"
        defer { isBusy = false }

        do {
            let probe = try await viewModel.captureAcousticCalibration(
                face: face,
                requireBluetoothA2DP: !allowSpeakerDryRun
            )
            routeSnapshot = probe.route
            latestProbe = probe
            statusBanner = "已采样「\(face.title)」· 左 SNR \(String(format: "%.1f", probe.left.matchedSNR_dB)) dB / 右 SNR \(String(format: "%.1f", probe.right.matchedSNR_dB)) dB"
        } catch {
            errorMessage = error.localizedDescription
            statusBanner = nil
        }
    }

    private func runLiveTestProbe() async {
        isBusy = true
        errorMessage = nil
        statusBanner = "正在发射左/右耳探测音并分析频谱…"
        defer { isBusy = false }

        do {
            let (probe, prediction) = try await viewModel.runAcousticDiagnosticProbe(
                requireBluetoothA2DP: !allowSpeakerDryRun
            )
            routeSnapshot = probe.route
            latestProbe = probe
            latestPrediction = prediction
            statusBanner = nil
        } catch {
            errorMessage = error.localizedDescription
            statusBanner = nil
        }
    }

    private func recordTrial(groundTruth: CupFace, prediction: AcousticFacePrediction, probe: DualAcousticProbeResult) {
        let trial = AcousticValidationTrial(
            groundTruthFace: groundTruth,
            prediction: prediction,
            probe: probe
        )
        trials.insert(trial, at: 0)
        latestPrediction = nil
        statusBanner = trial.isCorrect ? "已记录：命中 ✓（\(groundTruth.title)）" : "已记录：误判 ✗（预测 \(prediction.predictedFace.title)，实际 \(groundTruth.title)）"
    }

    private func buildBenchmarkReport() -> String {
        let hits = trials.filter(\.isCorrect).count
        let total = trials.count
        let acc = total > 0 ? Double(hits) / Double(total) * 100.0 : 0
        var lines: [String] = []
        lines.append("# 博杯 · 双耳声学感知真机实测报告")
        if let route = routeSnapshot {
            lines.append("- 输出路由：\(route.outputName) (\(route.outputPortType))")
            lines.append("- 输入路由：\(route.inputName) (\(route.inputPortType))")
            lines.append("- 采样率：\(Int(route.sampleRate.rounded())) Hz · 音量：\(Int((route.outputVolume * 100).rounded()))%")
        }
        if let cal = viewModel.acousticCalibration, cal.isComplete {
            lines.append("- 基线评级：\(cal.overallQuality.title)")
            if let dtL = cal.tiltSeparationDB(for: .left), let dpL = cal.peakSeparationDB(for: .left) {
                lines.append(String(format: "- 左耳分离度：ΔPeak %+.1f dB, ΔTilt %+.1f dB", dpL, dtL))
            }
            if let dtR = cal.tiltSeparationDB(for: .right), let dpR = cal.peakSeparationDB(for: .right) {
                lines.append(String(format: "- 右耳分离度：ΔPeak %+.1f dB, ΔTilt %+.1f dB", dpR, dtR))
            }
        }
        lines.append(String(format: "- 实测命中率：%d / %d (%.1f%%)", hits, total, acc))
        lines.append("")
        for (idx, t) in trials.reversed().enumerated() {
            let mark = t.isCorrect ? "✓" : "✗"
            lines.append(String(format: "%d. [%@] 实际=%@ 预测=%@ (%.0f%%, margin=%+.1f dB, SNR=%.1f dB, Δpeak=%.1f ms)",
                                idx + 1, mark, t.groundTruthFace.title, t.prediction.predictedFace.title,
                                t.prediction.confidence * 100, t.prediction.marginDB,
                                t.prediction.targetSNR_dB, t.probe.measuredInterPeakMs))
        }
        return lines.joined(separator: "\n")
    }
}
