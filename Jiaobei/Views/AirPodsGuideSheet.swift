import SwiftUI

/// 以配图与系统界面示意为主的使用与配置引导（支持 AirPods / 双耳同抛 / 手机晃动三种玩法）
struct AirPodsGuideSheet: View {
    enum Mode: String, CaseIterable, Identifiable {
        case airPods
        case dualAcoustic
        case phoneShake

        var id: String { rawValue }

        var title: String {
            switch self {
            case .airPods: return "AirPods"
            case .dualAcoustic: return "双耳同抛"
            case .phoneShake: return "手机晃动"
            }
        }
    }

    let viewModel: JiaobeiViewModel
    var onOpenAcousticLab: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .airPods
    @State private var step: Int = 0
    @State private var didCalibrateInGuide = false
    @Namespace private var modeSelectionNamespace

    private let totalSteps = 4

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topControls

                Group {
                    switch mode {
                    case .airPods:
                        TabView(selection: $step) {
                            connectStepPage.tag(0)
                            earDetectionStepPage.tag(1)
                            calibrateStepPage.tag(2)
                            tossStepPage.tag(3)
                        }
                        .tabViewStyle(.page(indexDisplayMode: .never))
                    case .dualAcoustic:
                        dualAcousticPage
                    case .phoneShake:
                        phoneShakePage
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                GuideHairline()

                footerControls
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 460)
                    .frame(maxWidth: .infinity)
                    .background(GuidePalette.sheetBackground)
            }
            .background(GuidePalette.sheetBackground.ignoresSafeArea())
            .navigationTitle("使用引导")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: "\(mode.rawValue)-\(step)") {
                if mode == .airPods && step == 0 && viewModel.motionPermission == .notDetermined {
                    await viewModel.requestMotionPermission()
                }
            }
            #if targetEnvironment(simulator)
            .onAppear {
                let env = ProcessInfo.processInfo.environment
                switch env["JIAOBEI_GUIDE_MODE"]?.lowercased() {
                case "dual":
                    mode = .dualAcoustic
                case "phone":
                    mode = .phoneShake
                case "airpods":
                    mode = .airPods
                default:
                    break
                }
                if let s = env["JIAOBEI_GUIDE_STEP"].flatMap(Int.init) {
                    step = max(0, min(totalSteps - 1, s))
                }
            }
            #endif
        }
    }

    // MARK: - 顶部模式切换与四步进度条
    private var topControls: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                modeSegmentedBar

                if mode == .airPods {
                    HStack(spacing: 10) {
                        HStack(spacing: 5) {
                            ForEach(0..<totalSteps, id: \.self) { index in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        step = index
                                    }
                                } label: {
                                    Capsule()
                                        .fill(index <= step ? GuidePalette.inkPrimary : GuidePalette.trackFill)
                                        .frame(height: 2.5)
                                        .padding(.vertical, 4)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("第 \(index + 1) 步")
                            }
                        }

                        Text("\(step + 1) / \(totalSteps)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(GuidePalette.inkTertiary)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 10)
            .frame(maxWidth: 460)
            .frame(maxWidth: .infinity)

            GuideHairline()
        }
    }

    private var modeSegmentedBar: some View {
        let outerShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let thumbShape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)

        return HStack(spacing: 0) {
            ForEach(Mode.allCases) { item in
                let isSelected = item == mode
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        mode = item
                    }
                } label: {
                    Text(item.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? GuidePalette.inkPrimary : GuidePalette.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6.5)
                        .background {
                            if isSelected {
                                thumbShape
                                    .fill(GuidePalette.cardSurface)
                                    .overlay(thumbShape.stroke(GuidePalette.hairline, lineWidth: 0.5))
                                    .matchedGeometryEffect(id: "guideModeThumb", in: modeSelectionNamespace)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(GuidePalette.subtleFill)
        .clipShape(outerShape)
        .overlay(outerShape.stroke(GuidePalette.hairline, lineWidth: 0.5))
    }

    // MARK: - AirPods 第 1 步：连接与授权
    private var connectStepPage: some View {
        guidePage {
            pageHeader(
                title: "取出耳机并连接",
                subtitle: "打开充电盒靠近 iPhone，取出任意一只"
            )

            GuidePhotoFrame(imageName: "guide-connect-airpods", aspectRatio: 16 / 10, maxHeight: 192)
                .accessibilityLabel("示意图：打开 AirPods 充电盒并取出一只耳机")

            HStack(spacing: 6) {
                Text("支持")
                    .font(.system(size: 11))
                    .foregroundStyle(GuidePalette.inkTertiary)
                    .padding(.trailing, 2)
                modelChip("Pro 全系")
                modelChip("AirPods 3 / 4")
                modelChip("Max")
            }

            GuidePermissionDialogMock(isGranted: viewModel.motionPermission == .granted)

            GuideCard {
                HStack(spacing: 9) {
                    GuideStatusDot(color: GuidePalette.sensorDotColor(for: viewModel.streamState, isPhoneMode: viewModel.usesShakeToss))
                    Text("蓝牙姿态传感器")
                        .font(.system(size: 13.5))
                        .foregroundStyle(GuidePalette.inkPrimary)
                    Spacer()
                    if viewModel.usesShakeToss {
                        compactPillButton("切回 AirPods") {
                            viewModel.sensorSource = .airPods
                        }
                    } else {
                        Text(GuidePalette.sensorStatusText(for: viewModel.streamState))
                            .font(.system(size: 12.5))
                            .foregroundStyle(GuidePalette.inkSecondary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)

                GuideHairline()

                HStack(spacing: 9) {
                    GuideStatusDot(color: permissionDotColor)
                    Text(viewModel.motionPermission == .restricted ? "健身记录已关闭" : "运动与健身权限")
                        .font(.system(size: 13.5))
                        .foregroundStyle(GuidePalette.inkPrimary)
                    Spacer()
                    permissionTrailingControl
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            Spacer(minLength: 4)

            pageFootnote(
                viewModel.motionPermission == .restricted
                    ? "请到系统「设置 › 隐私与安全性 › 运动与健身」打开健身记录"
                    : "AirPods 1 / 2 不含陀螺仪，可切上方「手机晃动」"
            )
        }
    }

    private var permissionDotColor: Color {
        switch viewModel.motionPermission {
        case .granted: return GuidePalette.statusOK
        case .notDetermined: return GuidePalette.statusWarn
        case .denied, .restricted: return GuidePalette.statusError
        }
    }

    @ViewBuilder
    private var permissionTrailingControl: some View {
        switch viewModel.motionPermission {
        case .granted:
            Text("已允许")
                .font(.system(size: 12.5))
                .foregroundStyle(GuidePalette.inkSecondary)
        case .notDetermined:
            compactPillButton("允许") {
                Task { await viewModel.requestMotionPermission() }
            }
        case .denied, .restricted:
            compactPillButton("去设置") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
        }
    }

    // MARK: - AirPods 第 2 步：关闭自动人耳检测
    private var earDetectionStepPage: some View {
        guidePage {
            pageHeader(
                title: "关闭「自动人耳检测」",
                subtitle: "避免耳机离耳几秒后暂停同步数据"
            )

            GuideEarDetectionMocks()

            liveDetectionStrip(showsCurrentFace: false)

            Spacer(minLength: 4)

            pageFootnote("玩完可随时重新打开 · 不想改设置可切上方「手机晃动」")
        }
    }

    // MARK: - AirPods 第 3 步：正反面对照与校准
    private var calibrateStepPage: some View {
        let highlighted: CupFace? = if didCalibrateInGuide && viewModel.streamState.isStreaming && !viewModel.usesShakeToss {
            viewModel.currentPredictedFace
        } else {
            .flatUp
        }

        return guidePage {
            pageHeader(
                title: "耳塞朝上平放校准",
                subtitle: "晃一下确认有响应的主耳，照左图放平后点校准"
            )

            FaceExampleView(showsAirPods: true, highlightedFace: highlighted)

            liveDetectionStrip(showsCurrentFace: true)

            Button(didCalibrateInGuide ? "重新设当前面为「平面朝上」" : "设当前面为「平面朝上」") {
                if viewModel.calibrateFlatUpFromCurrentPose() {
                    didCalibrateInGuide = true
                }
            }
            .buttonStyle(GuideInlineButtonStyle())
            .disabled(!viewModel.streamState.isStreaming || viewModel.usesShakeToss)

            Spacer(minLength: 4)

            pageFootnote(
                didCalibrateInGuide
                    ? "已保存校准，翻到右图姿势确认切换为「凸面朝上」"
                    : "校准后翻到右图姿势，确认显示切换为「凸面朝上」"
            )
        }
    }

    // MARK: - AirPods 第 4 步：轻抛起卦与卦象
    private var tossStepPage: some View {
        guidePage {
            pageHeader(
                title: "朝软处轻抛两回",
                subtitle: "单只主耳在枕头上方约一掌高轻抛，两杯定卦"
            )

            GuidePhotoFrame(imageName: "guide-toss-pillow", aspectRatio: 16 / 10, maxHeight: 224) {
                VStack {
                    Spacer()
                    HStack {
                        GuidePhotoBadge(text: "请勿摔向硬地")
                        Spacer()
                        GuidePhotoBadge(text: "连抛 × 2")
                    }
                    .padding(10)
                }
            }
            .accessibilityLabel("示意图：在软枕头上方约一掌高轻抛单只 AirPods，共抛两次")

            GuideOutcomeGrid()

            Spacer(minLength: 4)

            pageFootnote("想两只一起抛可切上方「双耳同抛」· 太轻未触发可点「手动定杯」")
        }
    }

    // MARK: - 双耳同抛模式页
    private var dualAcousticPage: some View {
        guidePage {
            pageHeader(
                title: "垫面采样，一抛定卦",
                subtitle: "两只离耳放软垫，距手机底部约 30 cm 各采一次"
            )

            GuidePhotoFrame(imageName: "guide-dual-flat-up", aspectRatio: 16 / 9, maxHeight: 168) {
                VStack {
                    HStack {
                        GuidePhotoBadge(text: "① 平面朝上")
                        Spacer()
                        GuidePhotoBadge(text: "耳塞朝上")
                    }
                    .padding(10)
                    Spacer()
                }
            }
            .accessibilityLabel("示意图一：左右两只 AirPods 耳塞朝上平放在手机底部前方约 30 厘米处")

            GuidePhotoFrame(imageName: "guide-dual-convex-up", aspectRatio: 16 / 9, maxHeight: 168) {
                VStack {
                    HStack {
                        GuidePhotoBadge(text: "② 凸面朝上")
                        Spacer()
                        GuidePhotoBadge(text: "耳塞朝下")
                    }
                    .padding(10)
                    Spacer()
                }
            }
            .accessibilityLabel("示意图二：左右两只 AirPods 翻面耳塞斜朝下侧躺在手机底部前方约 30 厘米处")

            GuideVolumeRangeCard()

            Spacer(minLength: 4)

            pageFootnote("探测音仅在本机实时计算，不录音也不上传")
        }
    }

    // MARK: - 手机晃动模式页
    private var phoneShakePage: some View {
        guidePage {
            pageHeader(
                title: "晃一下，两杯同落",
                subtitle: "无需 AirPods，也无需校准正反面"
            )

            GuidePhotoFrame(imageName: "guide-shake-phone", aspectRatio: 16 / 10, maxHeight: 236) {
                VStack {
                    Spacer()
                    HStack {
                        GuidePhotoBadge(text: "停手后各自落定")
                        Spacer()
                    }
                    .padding(10)
                }
            }
            .accessibilityLabel("示意图：单手轻晃 iPhone，停手后两只 3D 筊杯各自落定")

            GuideOutcomeGrid()

            Spacer(minLength: 4)

            pageFootnote("随时可在右上角「设置」切回 AirPods")
        }
    }

    // MARK: - 实时硬件状态行（诚实反映真实设备状态）
    private func liveDetectionStrip(showsCurrentFace: Bool) -> some View {
        let isAirPodsStreaming = viewModel.streamState.isStreaming && !viewModel.usesShakeToss

        return GuideCard {
            HStack(spacing: 9) {
                GuideStatusDot(color: GuidePalette.sensorDotColor(for: viewModel.streamState, isPhoneMode: viewModel.usesShakeToss))

                if showsCurrentFace, case .streaming(let side) = viewModel.streamState, !viewModel.usesShakeToss {
                    Text("实时检测 · \(side.displayName)")
                        .font(.system(size: 13.5))
                        .foregroundStyle(GuidePalette.inkPrimary)
                } else {
                    Text("实时检测")
                        .font(.system(size: 13.5))
                        .foregroundStyle(GuidePalette.inkPrimary)
                }

                Spacer()

                if viewModel.usesShakeToss {
                    compactPillButton("切回 AirPods") {
                        viewModel.sensorSource = .airPods
                    }
                } else if showsCurrentFace && isAirPodsStreaming {
                    Text(viewModel.currentPredictedFace.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(GuidePalette.inkPrimary)
                } else {
                    Text(GuidePalette.sensorStatusText(for: viewModel.streamState))
                        .font(.system(size: 12.5, weight: isAirPodsStreaming ? .semibold : .regular))
                        .foregroundStyle(isAirPodsStreaming ? GuidePalette.inkPrimary : GuidePalette.inkSecondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
        }
    }

    // MARK: - 底部主操作栏
    private var footerControls: some View {
        HStack(spacing: 10) {
            switch mode {
            case .airPods:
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

            case .dualAcoustic:
                Button("去声学实验室校准") {
                    if let onOpenAcousticLab {
                        onOpenAcousticLab()
                    } else {
                        dismiss()
                    }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))

            case .phoneShake:
                Button(viewModel.usesShakeToss ? "开始博杯" : "改用手机模式") {
                    if !viewModel.usesShakeToss {
                        viewModel.sensorSource = .iphoneIMU
                    }
                    dismiss()
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            }
        }
    }

    // MARK: - 页面基础排版单元
    private func guidePage<Content: View>(@ViewBuilder content: @escaping () -> Content) -> some View {
        GeometryReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 11) {
                    content()
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 12)
                .frame(maxWidth: 460, alignment: .leading)
                .frame(minHeight: proxy.size.height, alignment: .top)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func pageHeader(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 23, weight: .semibold, design: .serif))
                .foregroundStyle(GuidePalette.inkPrimary)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(GuidePalette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func modelChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(GuidePalette.inkSecondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 3.5)
            .background(Capsule().fill(GuidePalette.cardSurface))
            .overlay(Capsule().stroke(GuidePalette.hairline, lineWidth: 0.5))
    }

    private func compactPillButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(GuidePalette.sheetBackground)
            .padding(.horizontal, 11)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(GuidePalette.inkPrimary))
            .buttonStyle(.plain)
    }

    private func pageFootnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(GuidePalette.inkTertiary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
            .padding(.top, 2)
    }
}

private struct GuideInlineButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        configuration.label
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundStyle(GuidePalette.inkPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .background(GuidePalette.subtleFill)
            .clipShape(shape)
            .overlay(shape.stroke(GuidePalette.hairline, lineWidth: 0.5))
            .opacity(!isEnabled ? 0.44 : (configuration.isPressed ? 0.78 : 1))
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
