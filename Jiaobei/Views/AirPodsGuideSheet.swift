import SwiftUI

/// AirPods 连接与配置引导小教程（纯原生 iOS 排版，内嵌实时传感器状态与一键校准）
struct AirPodsGuideSheet: View {
    let viewModel: JiaobeiViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var step: Int = 0
    @State private var didCalibrateInGuide = false

    private let totalSteps = 4

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 顶部极简步骤进度条
                stepProgressHeader
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch step {
                        case 0:
                            connectStepView
                        case 1:
                            earDetectionStepView
                        case 2:
                            calibrateStepView
                        default:
                            tossRulesStepView
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }

                Divider()

                footerControls
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            #if targetEnvironment(simulator)
            .onAppear {
                if let s = ProcessInfo.processInfo.environment["JIAOBEI_GUIDE_STEP"].flatMap(Int.init) {
                    step = max(0, min(totalSteps - 1, s))
                }
            }
            #endif
            .navigationTitle("AirPods 连接与配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    // MARK: - 顶部步骤指示
    private var stepProgressHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("第 \(step + 1) / \(totalSteps) 步")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(stepShortTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                ForEach(0..<totalSteps, id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? Color(.label) : Color(.tertiarySystemFill))
                        .frame(height: 3)
                }
            }
        }
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
    }

    private var stepShortTitle: String {
        switch step {
        case 0: return "连接与授权"
        case 1: return "关闭自动人耳检测"
        case 2: return "确认主耳与校准"
        default: return "轻抛两杯起卦"
        }
    }

    // MARK: - 第 1 步：连接 AirPods 与授权
    private var connectStepView: some View {
        VStack(alignment: .leading, spacing: 18) {
            stepHeader(
                symbol: "airpodspro",
                title: "连接支持空间音频的 AirPods",
                summary: "本应用读取 AirPods 内置 6 轴姿态传感器，将真机翻滚 1:1 同步到 3D 红木筊杯。"
            )

            groupedCard {
                guideItem(
                    number: "1",
                    title: "确认耳机型号",
                    detail: "支持 AirPods Pro（全系）、AirPods 3 / 4、AirPods Max。AirPods 1 / 2 无陀螺仪，不支持姿态追踪。"
                )
                Divider().padding(.leading, 34)
                guideItem(
                    number: "2",
                    title: "配对并连接 iPhone",
                    detail: "打开充电盒靠近 iPhone 连接，或在「设置 → 蓝牙」确认你的 AirPods 显示「已连接」，取出任意一只耳机。"
                )
                Divider().padding(.leading, 34)
                guideItem(
                    number: viewModel.motionPermission == .granted ? nil : "3",
                    title: "允许「运动与健身」权限",
                    detail: permissionDetail
                )
            }

            liveSensorStatusCard

            switch viewModel.motionPermission {
            case .notDetermined:
                Button("允许访问运动与健身") {
                    Task { await viewModel.requestMotionPermission() }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary))
            case .denied, .restricted:
                Button("前往系统设置开启权限") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary))
            case .granted:
                EmptyView()
            }
        }
        .task {
            // 进入这一步就主动请求，不再等 AirPods 连上后才由系统被动弹窗
            if viewModel.motionPermission == .notDetermined {
                await viewModel.requestMotionPermission()
            }
        }
    }

    private var permissionDetail: String {
        switch viewModel.motionPermission {
        case .notDetermined:
            return "系统弹窗询问时选择「允许」。没看到弹窗就点下方按钮。"
        case .granted:
            return "已允许。"
        case .denied:
            return "之前选了「不允许」。点下方按钮，在系统设置里打开「运动与健身」。"
        case .restricted:
            return "系统已关闭健身记录。请到「设置 → 隐私与安全性 → 运动与健身」打开「健身记录」，再回到本应用。"
        }
    }

    // MARK: - 第 2 步：关闭自动人耳检测
    private var earDetectionStepView: some View {
        VStack(alignment: .leading, spacing: 18) {
            stepHeader(
                symbol: "ear.badge.waveform",
                title: "关闭「自动人耳检测」",
                summary: "这是离耳实抛最关键的一步。默认开启时，AirPods 离开耳朵几秒后会暂停推送传感器数据。"
            )

            groupedCard {
                guideItem(
                    number: "1",
                    title: "打开 iPhone「设置」→「蓝牙」",
                    detail: "在「我的设备」列表中找到当前已连接的 AirPods。"
                )
                Divider().padding(.leading, 34)
                guideItem(
                    number: "2",
                    title: "轻点耳机右侧的「ⓘ」图标",
                    detail: "进入该 AirPods 的专属配置页面。"
                )
                Divider().padding(.leading, 34)
                guideItem(
                    number: "3",
                    title: "关闭「自动人耳检测」开关",
                    detail: "关闭后，即使将单只耳机拿在手上或轻抛到枕头，姿态数据也会持续实时同步。"
                )
            }

            // 模拟 iOS 设置路径摘要
            groupedCard {
                HStack(spacing: 12) {
                    Image(systemName: "gear")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("设置  ›  蓝牙  ›  AirPods ⓘ")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        HStack {
                            Text("自动人耳检测")
                                .font(.body)
                                .foregroundStyle(.primary)
                            Spacer()
                            Text("设为关闭")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Text("玩完后可以随时重新打开该开关。若暂时手边没有 AirPods 或不想修改蓝牙设置，也可在应用「设置」中改用 iPhone 本机陀螺仪体验。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 第 3 步：确认主耳与一键校准
    private var calibrateStepView: some View {
        VStack(alignment: .leading, spacing: 18) {
            stepHeader(
                symbol: "level",
                title: "确认主耳并校准正反面",
                summary: "传统掷筊是两杯同时抛掷，但 iOS 每次仅允许读取一只主耳的姿态传感器，因此采用单耳连抛两杯凑齐一卦。耳塞朝上算「平面」，翻过来耳塞朝下算「凸面」。"
            )

            groupedCard {
                FaceExampleView()
            }

            groupedCard {
                guideItem(
                    number: "1",
                    title: "确认哪只耳机在输出数据",
                    detail: "拿起左耳或右耳轻轻晃动，观察下方「实时检测」是否同步响应；之后全程只需轻抛这一只主耳。"
                )
                Divider().padding(.leading, 34)
                guideItem(
                    number: "2",
                    title: "平放并一键校准",
                    detail: "把主耳耳塞朝上平放在枕头或桌面上（如上图「平面朝上」），轻点下方「设当前面为平面朝上」。"
                )
                Divider().padding(.leading, 34)
                guideItem(
                    number: "3",
                    title: "翻转验证两面切换",
                    detail: "把耳机翻个面，让它耳塞朝下自然侧躺，确认下方实时朝向切换为「凸面朝上」即校准完成。"
                )
            }

            liveSensorStatusCard

            Button(didCalibrateInGuide ? "重新设当前面为「平面朝上」" : "设当前面为「平面朝上」") {
                if viewModel.calibrateFlatUpFromCurrentPose() {
                    didCalibrateInGuide = true
                }
            }
            .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary))
            .disabled(!viewModel.streamState.isStreaming)

            if didCalibrateInGuide {
                Label("已保存校准，现在翻转一下耳机看看正反面切换。", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 第 4 步：轻抛两杯与安全提醒
    private var tossRulesStepView: some View {
        VStack(alignment: .leading, spacing: 18) {
            stepHeader(
                symbol: "hand.raised",
                title: "轻抛起卦，安全护机",
                summary: "默念所求之事后，向柔软表面轻抛耳机即可自动识别空中翻滚与落定朝向。默认单只主耳连抛两次；也可在「设置 → 双耳声学感知实验室」校准后开启「双耳同抛」，一抛定卦。"
            )

            groupedCard {
                outcomeRow(title: "聖筊", combo: "一平一凸", desc: "同意，可以放心去做", faces: [.flatUp, .convexUp])
                Divider()
                outcomeRow(title: "笑筊", combo: "两平朝上", desc: "笑而不答，把问题想清楚再掷一次", faces: [.flatUp, .flatUp])
                Divider()
                outcomeRow(title: "陰筊", combo: "两凸朝上", desc: "暂不建议，先缓一缓观望", faces: [.convexUp, .convexUp])
                Divider()
                outcomeRow(title: "立筊", combo: "杯身侧立", desc: "极其罕见，说明有特别需要留意的细节", faces: [.standing])
            }

            groupedCard {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "bed.double")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("保护耳机安全")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text("请务必朝枕头、被子或柔软沙发轻抛半尺高，切勿摔落硬地。如果放得非常轻柔未触发自动抛掷检测，也可点击主页底部「手动定杯」。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 实时传感器状态卡片（诚实反映真实硬件状态）
    private var liveSensorStatusCard: some View {
        groupedCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                    Text("实时检测")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if viewModel.streamState.isStreaming {
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("当前实时朝向")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(viewModel.currentPredictedFace.title)
                                .font(.headline)
                                .foregroundStyle(.primary)
                        }
                        Spacer()
                        Text(String(format: "法向投影 %+.2f", viewModel.liveFlatNormalY))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var statusColor: Color {
        switch viewModel.streamState {
        case .streaming: return .green
        case .connectedPaused, .waitingForConnection: return .orange
        case .unauthorized, .unavailable: return .red
        }
    }

    private var statusText: String {
        if viewModel.sensorSource == .iphoneIMU && viewModel.streamState.isStreaming {
            return "已连接 · iPhone 陀螺仪"
        }
        return viewModel.streamState.shortStatus
    }

    // MARK: - 底部等高导航按钮
    private var footerControls: some View {
        HStack(spacing: 10) {
            if step > 0 {
                Button("上一步") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        step -= 1
                    }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary, expandsHorizontally: false, horizontalPadding: 20))
            }

            if step < totalSteps - 1 {
                Button("下一步") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        step += 1
                    }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            } else {
                Button("开始博杯") {
                    dismiss()
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            }
        }
    }

    // MARK: - 复用排版单元
    private func stepHeader(symbol: String, title: String, summary: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(.primary)
                .padding(.bottom, 2)

            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)

            Text(summary)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
    }

    /// number 为 nil 时显示已完成的勾
    private func guideItem(number: String?, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if let number {
                    Text(number)
                        .font(.caption.weight(.semibold))
                } else {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                }
            }
            .foregroundStyle(Color(.systemBackground))
            .frame(width: 22, height: 22)
            .background(Circle().fill(number == nil ? Color.green : Color(.label)))
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func outcomeRow(title: String, combo: String, desc: String, faces: [CupFace]) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, alignment: .leading)

            VStack(alignment: .leading, spacing: 2) {
                Text(combo)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            HStack(spacing: 4) {
                ForEach(Array(faces.enumerated()), id: \.offset) { _, face in
                    CupSilhouetteView(face: face, isActive: true, size: CGSize(width: 30, height: 15))
                }
            }
            .accessibilityHidden(true)
        }
    }
}
