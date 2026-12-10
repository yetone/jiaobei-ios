import SwiftUI

struct ContentView: View {
    @State private var viewModel = JiaobeiViewModel()
    @State private var showGuide = false
    @State private var showCalibration = false
    @State private var showHistory = false
    @State private var showSettings = false
    @State private var showAcousticLab = false
    @AppStorage("com.yetone.jiaobei.hasSeenAirPodsGuide.v1") private var hasSeenGuide = false
    @FocusState private var isQuestionFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    // 唯一克制点缀色：呼应左侧 3D 红木漆面的朱砂红
    private let lacquerRed = Color(red: 0.72, green: 0.19, blue: 0.16)

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let isWideLayout = shouldUseWideLayout(for: proxy.size)
                Group {
                    if isWideLayout {
                        wideDiptychContent(containerSize: proxy.size)
                    } else {
                        compactPortraitContent
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .background(Color(.systemBackground).ignoresSafeArea())
            .navigationTitle("博杯")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        viewModel.bgmEnabled.toggle()
                    } label: {
                        Image(systemName: viewModel.bgmEnabled ? "speaker.wave.2" : "speaker.slash")
                    }
                    .accessibilityLabel(viewModel.bgmEnabled ? "关闭背景音乐" : "开启背景音乐")
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showGuide = true
                    } label: {
                        Image(systemName: "questionmark.circle")
                    }
                    .accessibilityLabel("使用与配置引导")

                    Button {
                        showCalibration = true
                    } label: {
                        Image(systemName: "level")
                    }
                    .accessibilityLabel("校准正反面")

                    Button {
                        showHistory = true
                    } label: {
                        Image(systemName: "clock")
                    }
                    .accessibilityLabel("记录")

                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置")
                }
            }
        }
        .onAppear {
            viewModel.startSensorsIfNeeded()
            handleInitialPresentation()
        }
        .onChange(of: horizontalSizeClass) { _, _ in
            OrientationLock.sizeClassChanged()
        }
        .onChange(of: scenePhase) { _, newPhase in
            viewModel.setSceneActive(newPhase == .active)
        }
        .onTapGesture {
            isQuestionFocused = false
        }
        .sheet(isPresented: $showGuide) {
            AirPodsGuideSheet(viewModel: viewModel, onOpenAcousticLab: {
                showGuide = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(260))
                    showAcousticLab = true
                }
            })
        }
        .sheet(isPresented: $showCalibration) {
            CalibrationSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showHistory) {
            HistorySheet(historyStore: viewModel.historyStore)
        }
        .sheet(isPresented: $showAcousticLab) {
            AcousticLabSheet(viewModel: viewModel)
        }
        .sheet(isPresented: $showSettings) {
            SettingsSheet(viewModel: viewModel, onOpenGuide: {
                showSettings = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(260))
                    showGuide = true
                }
            })
        }
    }

    // MARK: - 响应式布局切换（适配 iPhone Duo 折叠外屏 / 展开内屏 / 横竖屏 / iPad）
    private func shouldUseWideLayout(for size: CGSize) -> Bool {
        if size.width >= 560 { return true }
        if size.width > size.height * 1.12 && size.width >= 480 { return true }
        return false
    }

    /// 竖屏 / 折叠外屏：无多余框线的极简纵排
    private var compactPortraitContent: some View {
        VStack(spacing: 0) {
            stageView

            Divider()

            compactControlArea
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 16)
        }
    }

    /// 展开态 iPhone Duo / iPad：约 62:38 黄金比例对开构图（左页 3D 红木器物作为绝对主角 · 右页精炼开阔文字区）
    private func wideDiptychContent(containerSize: CGSize) -> some View {
        let panelWidth = min(380, max(268, containerSize.width * 0.38))
        let hPadding: CGFloat = panelWidth < 300 ? 22 : 28
        return HStack(spacing: 0) {
            stageView
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            ScrollView(showsIndicators: false) {
                wideEditorialPanel(panelWidth: panelWidth)
                    .frame(minHeight: max(0, containerSize.height - 56))
                    .padding(.horizontal, hPadding)
                    .padding(.vertical, 28)
            }
            .frame(width: panelWidth)
        }
    }

    private var stageView: some View {
        ZStack(alignment: .bottom) {
            JiaobeiSceneView(
                liveQuaternion: viewModel.liveQuaternion,
                phase: viewModel.phase,
                airborneLiftFactor: viewModel.airborneLiftFactor,
                isStreaming: viewModel.streamState.isStreaming,
                isDualAcousticMode: viewModel.canUseDualAcousticThrow,
                isAcousticProbing: viewModel.isAcousticProbing,
                liveAngularSpeed: viewModel.liveAngularSpeed,
                companionQuaternion: viewModel.usesShakeToss ? viewModel.companionQuaternion : nil
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            liveStatusCaption
                .padding(.horizontal, 20)
                .padding(.bottom, 14)
        }
    }

    // MARK: - 舞台底部极简一行状态提示
    @ViewBuilder
    private var liveStatusCaption: some View {
        if !viewModel.streamState.isStreaming {
            VStack(spacing: 6) {
                Text(disconnectedCaption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if viewModel.sensorSource == .airPods {
                    Button("查看图文配置引导") {
                        showGuide = true
                    }
                    .font(.footnote.weight(.medium))
                }
            }
        } else if viewModel.isAcousticProbing {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在声学辨识另一只耳机朝向…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        } else if let acousticErr = viewModel.acousticProbeError, case .readyForSecond = viewModel.phase {
            VStack(spacing: 4) {
                Text(acousticErr)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                Button("重试声学辨识") {
                    viewModel.retryAcousticSecondCup()
                }
                .font(.footnote.weight(.medium))
            }
        } else if case .firstSettling(let progress) = viewModel.phase {
            settlingView(label: viewModel.usesShakeToss ? "落定中" : "第一杯落定中", progress: progress)
        } else if case .secondSettling(_, let progress) = viewModel.phase {
            settlingView(label: "第二杯落定中", progress: progress)
        } else if viewModel.phase.isAirborne {
            Text("翻滚中…")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
        } else if viewModel.phase.outcome == nil {
            if viewModel.usesShakeToss {
                Text("晃动手机，停手两杯同落")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 12) {
                    Text("\(activeSourceLabel) · \(viewModel.currentPredictedFace.title)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Button("回正") {
                        viewModel.recenterYaw()
                    }
                    .font(.footnote.weight(.medium))
                }
            }
        }
    }

    private func settlingView(label: String, progress: Double) -> some View {
        HStack(spacing: 10) {
            Text("\(label) · \(settlingFaceText)")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ProgressView(value: progress)
                .frame(width: 64)
        }
    }

    private var settlingFaceText: String {
        if let faces = viewModel.predictedShakeFaces {
            return "\(faces.first.shortLabel) \(faces.second.shortLabel)"
        }
        return viewModel.currentPredictedFace.title
    }

    /// 手机模式两杯同掷，两栏同时处于「正在掷」；其余模式一杯一杯来
    private func isCupActive(_ index: Int) -> Bool {
        guard let throwing = viewModel.phase.cupIndexBeingThrown else { return false }
        return viewModel.usesShakeToss || throwing == index
    }

    private var activeSourceLabel: String {
        if viewModel.sensorSource == .iphoneIMU {
            return "iPhone 陀螺仪"
        }
        if case .streaming(let side) = viewModel.streamState {
            return viewModel.canUseDualAcousticThrow
                ? "双耳声学 · 主耳\(side.displayName)"
                : "AirPods \(side.displayName)"
        }
        return "AirPods"
    }

    private var disconnectedCaption: String {
        switch viewModel.streamState {
        case .unauthorized:
            return "未开启「运动与健身」权限，请在系统设置中允许"
        case .connectedPaused:
            return "AirPods 已连接但暂停输出 · 离耳抛掷请关闭「自动人耳检测」"
        case .waitingForConnection:
            return "未连接 AirPods · 连接后轻抛单耳至枕头"
        case .unavailable, .streaming:
            return "请使用支持空间音频的 AirPods 连接真机"
        }
    }

    // MARK: - 宽屏右侧书页编排区（零多余框线，靠字号层级、细线、留白与月牙剪影塑形）
    private func wideEditorialPanel(panelWidth: CGFloat) -> some View {
        let isTightRight = panelWidth < 300
        return VStack(alignment: .leading, spacing: 0) {
            if let outcome = viewModel.phase.outcome,
               let first = viewModel.phase.firstResult,
               let second = viewModel.phase.secondResult {
                Spacer(minLength: 16)
                wideOutcomeEditorial(outcome: outcome, first: first, second: second, isTightRight: isTightRight)
                Spacer(minLength: 28)

                VStack(spacing: 12) {
                    Button(outcome == .shengjiao ? "续掷一卦" : "再掷一卦") {
                        viewModel.resetRitual()
                    }
                    .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))

                    simulatorDebugRow
                }
            } else {
                Spacer(minLength: 12)

                // 01 · 问事：无框大字编排 + 底部书写细线
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("01 · 问事")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .tracking(1.4)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !viewModel.questionText.isEmpty {
                            Button("清空") {
                                viewModel.questionText = ""
                            }
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                        }
                    }

                    Text("默念所求之事")
                        .font(.system(size: isTightRight ? 26 : 30, weight: .semibold, design: .serif))
                        .foregroundStyle(.primary)

                    Text("起卦前，先把心里拿不准的事想清楚或随手记下")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 10) {
                        TextField("例如：这件事适合去做吗？", text: $viewModel.questionText, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(isTightRight ? .body : .title3)
                            .lineLimit(2...4)
                            .focused($isQuestionFocused)
                            .submitLabel(.done)
                            .onSubmit {
                                isQuestionFocused = false
                            }

                        Rectangle()
                            .fill(isQuestionFocused ? Color(.label) : Color(.separator))
                            .frame(height: isQuestionFocused ? 1.5 : 1.0)
                            .animation(.easeOut(duration: 0.15), value: isQuestionFocused)
                    }
                    .padding(.top, 6)
                }

                Spacer(minLength: 28)

                // 02 · 两杯：开放双栏 + 定制月牙剪影，无多余边框
                VStack(alignment: .leading, spacing: 14) {
                    Text("02 · 两杯")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .tracking(1.4)
                        .foregroundStyle(.secondary)

                    HStack(alignment: .top, spacing: 0) {
                        wideCupColumn(
                            title: "第一杯",
                            result: viewModel.phase.firstResult,
                            isActive: isCupActive(1),
                            isTightRight: isTightRight
                        )

                        Rectangle()
                            .fill(Color(.separator))
                            .frame(width: 1, height: 60)
                            .padding(.horizontal, isTightRight ? 10 : 14)

                        wideCupColumn(
                            title: "第二杯",
                            result: viewModel.phase.secondResult,
                            isActive: isCupActive(2),
                            isTightRight: isTightRight
                        )
                    }
                }

                Spacer(minLength: 28)

                VStack(spacing: 12) {
                    primaryActionBar
                    simulatorDebugRow
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wideCupColumn(title: String, result: CupLandingResult?, isActive: Bool, isTightRight: Bool) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            CupSilhouetteView(
                face: result?.face,
                isActive: isActive,
                size: CGSize(width: isTightRight ? 42 : 48, height: isTightRight ? 20 : 22)
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(isActive ? lacquerRed : .secondary)

                Text(cupStatusText(result: result, isActive: isActive))
                    .font(isTightRight ? .headline : .title3.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .foregroundStyle(cupStatusColor(result: result, isActive: isActive))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wideOutcomeEditorial(
        outcome: DivinationOutcome,
        first: CupLandingResult,
        second: CupLandingResult,
        isTightRight: Bool
    ) -> some View {
        let trimmedQuestion = viewModel.questionText.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 18) {
            if !trimmedQuestion.isEmpty {
                Text("「\(trimmedQuestion)」")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            // 卦名大字 + 左侧一笔克制朱砂竖线（呼应红木漆面，无多余卡片框）
            HStack(alignment: .center, spacing: 14) {
                Capsule()
                    .fill(outcomeAccentColor(for: outcome))
                    .frame(width: 4, height: isTightRight ? 56 : 64)

                VStack(alignment: .leading, spacing: 4) {
                    Text(outcome.title)
                        .font(.system(size: isTightRight ? 48 : 56, weight: .semibold, design: .serif))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(outcome.plainVerdict)
                        .font(isTightRight ? .title3.weight(.semibold) : .title2.weight(.semibold))
                        .foregroundStyle(.primary)
                }
            }

            // 两只迷你月牙剪影 + 平凸组合
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    CupSilhouetteView(face: first.face, isActive: false, size: CGSize(width: 26, height: 13))
                    CupSilhouetteView(face: second.face, isActive: false, size: CGSize(width: 26, height: 13))
                }

                Text(outcomeMetaLine(outcome: outcome, first: first, second: second))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Divider()

            Text(outcome.interpretation)
                .font(isTightRight ? .callout : .body)
                .lineSpacing(5)
                .foregroundStyle(.primary.opacity(0.84))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 竖屏 / 折叠外屏紧凑无框编排
    private var compactControlArea: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let outcome = viewModel.phase.outcome,
               let first = viewModel.phase.firstResult,
               let second = viewModel.phase.secondResult {
                compactOutcomeEditorial(outcome: outcome, first: first, second: second)
            } else {
                // 开放式底线问事区（无灰色圆角框）
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("默念所求之事")
                            .font(.system(size: 18, weight: .semibold, design: .serif))
                            .foregroundStyle(.primary)
                        Spacer()
                        if !viewModel.questionText.isEmpty {
                            Button("清空") {
                                viewModel.questionText = ""
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        } else {
                            Text("选填")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    TextField("例如：这件事适合去做吗？", text: $viewModel.questionText, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .lineLimit(1...2)
                        .focused($isQuestionFocused)
                        .submitLabel(.done)
                        .onSubmit {
                            isQuestionFocused = false
                        }
                        .padding(.top, 2)

                    Rectangle()
                        .fill(isQuestionFocused ? Color(.label) : Color(.separator))
                        .frame(height: isQuestionFocused ? 1.5 : 0.8)
                        .padding(.top, 4)
                }

                // 开放式双杯月牙进度行（无灰色圆角框）
                HStack(spacing: 0) {
                    compactCupColumn(
                        title: "第一杯",
                        result: viewModel.phase.firstResult,
                        isActive: isCupActive(1)
                    )
                    Rectangle()
                        .fill(Color(.separator))
                        .frame(width: 1, height: 34)
                    compactCupColumn(
                        title: "第二杯",
                        result: viewModel.phase.secondResult,
                        isActive: isCupActive(2)
                    )
                }

                primaryActionBar
            }

            simulatorDebugRow
        }
    }

    private func compactCupColumn(title: String, result: CupLandingResult?, isActive: Bool) -> some View {
        HStack(spacing: 10) {
            CupSilhouetteView(
                face: result?.face,
                isActive: isActive,
                size: CGSize(width: 34, height: 17)
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(isActive ? lacquerRed : .secondary)
                Text(cupStatusText(result: result, isActive: isActive))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(cupStatusColor(result: result, isActive: isActive))
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func compactOutcomeEditorial(
        outcome: DivinationOutcome,
        first: CupLandingResult,
        second: CupLandingResult
    ) -> some View {
        let trimmedQuestion = viewModel.questionText.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 14) {
            if !trimmedQuestion.isEmpty {
                Text("「\(trimmedQuestion)」")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(alignment: .center, spacing: 12) {
                Capsule()
                    .fill(outcomeAccentColor(for: outcome))
                    .frame(width: 3.5, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    Text(outcome.title)
                        .font(.system(size: 38, weight: .semibold, design: .serif))
                        .foregroundStyle(.primary)
                    Text(outcome.plainVerdict)
                        .font(.headline)
                        .foregroundStyle(.primary)
                }

                Spacer()

                HStack(spacing: 6) {
                    CupSilhouetteView(face: first.face, isActive: false, size: CGSize(width: 26, height: 13))
                    CupSilhouetteView(face: second.face, isActive: false, size: CGSize(width: 26, height: 13))
                }
            }

            Text(outcome.interpretation)
                .font(.subheadline)
                .lineSpacing(4)
                .foregroundStyle(.primary.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)

            Button(outcome == .shengjiao ? "续掷一卦" : "再掷一卦") {
                viewModel.resetRitual()
            }
            .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            .padding(.top, 2)
        }
    }

    // MARK: - 公共操作栏与辅助文案
    /// 统一 52pt 等高按钮栏，浅/深色高对比度自动适配
    private var primaryActionBar: some View {
        HStack(spacing: 10) {
            if viewModel.sensorSource == .airPods && viewModel.motionPermission == .notDetermined {
                Button("允许运动与健身权限") {
                    Task { await viewModel.requestMotionPermission() }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            } else if viewModel.streamState == .unauthorized {
                Button("前往系统设置授权") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            } else if !viewModel.streamState.isStreaming && viewModel.sensorSource == .airPods {
                Button("改用手机陀螺仪") {
                    viewModel.sensorSource = .iphoneIMU
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary))
            } else if !viewModel.usesShakeToss && !viewModel.activeCalibration.isUserCalibrated && viewModel.streamState.isStreaming {
                Button("校准平面朝上") {
                    showCalibration = true
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            } else if viewModel.isAcousticProbing {
                Button {
                } label: {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在听声辨识另一只耳机…")
                    }
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary))
                .disabled(true)
            } else if viewModel.acousticProbeError != nil, case .readyForSecond = viewModel.phase, viewModel.canUseDualAcousticThrow {
                Button("重试声学辨识") {
                    viewModel.retryAcousticSecondCup()
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .primary))
            } else {
                Button(manualLockButtonTitle) {
                    viewModel.lockCurrentCupManually()
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary))
                .disabled(!viewModel.canLockManually)
            }

            if viewModel.phase != .readyForFirst {
                Button("重来") {
                    viewModel.resetRitual()
                }
                .buttonStyle(JiaobeiActionButtonStyle(emphasis: .secondary, expandsHorizontally: false, horizontalPadding: 20))
            }
        }
    }

    @ViewBuilder
    private var simulatorDebugRow: some View {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["JIAOBEI_APPSTORE_SHOT"] != "1" {
            HStack(spacing: 16) {
                Text("模拟器测试")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Button("抛平面") { viewModel.runSimulatorDebugThrow(forceFlatUp: true) }
                Button("抛凸面") { viewModel.runSimulatorDebugThrow(forceFlatUp: false) }
                Button("随机") { viewModel.runSimulatorDebugThrow(forceFlatUp: nil) }
            }
            .font(.caption.weight(.medium))
            .frame(maxWidth: .infinity)
        }
        #endif
    }

    private var manualLockButtonTitle: String {
        if viewModel.usesShakeToss {
            return "手动定卦"
        }
        if viewModel.canUseDualAcousticThrow && viewModel.phase.cupIndexBeingThrown == 1 {
            return "手动双耳定卦"
        }
        return viewModel.phase.cupIndexBeingThrown == 2 ? "手动定第二杯" : "手动定第一杯"
    }

    private func cupStatusText(result: CupLandingResult?, isActive: Bool) -> String {
        if let result { return result.face.title }
        if isActive {
            if viewModel.isAcousticProbing && viewModel.phase.cupIndexBeingThrown == 2 {
                return "声学辨识中…"
            }
            if viewModel.phase.isAirborne { return "翻滚中" }
            return viewModel.streamState.isStreaming ? "待抛" : "未就绪"
        }
        if viewModel.canUseDualAcousticThrow && viewModel.phase.firstResult == nil {
            return "同步声学"
        }
        return "—"
    }

    private func cupStatusColor(result: CupLandingResult?, isActive: Bool) -> Color {
        if result != nil { return .primary }
        if isActive { return viewModel.streamState.isStreaming ? .primary : .secondary }
        return Color(.tertiaryLabel)
    }

    private func outcomeAccentColor(for outcome: DivinationOutcome) -> Color {
        switch outcome {
        case .shengjiao, .lijiao:
            return lacquerRed
        case .xiaojiao:
            return Color(red: 0.78, green: 0.56, blue: 0.24)
        case .yinjiao:
            return Color(.secondaryLabel)
        }
    }

    private func outcomeMetaLine(
        outcome: DivinationOutcome,
        first: CupLandingResult,
        second: CupLandingResult
    ) -> String {
        let base = "\(first.face.shortLabel) · \(second.face.shortLabel)"
        if outcome == .shengjiao && viewModel.historyStore.currentShengjiaoStreak >= 2 {
            return "\(base) · 已连第 \(viewModel.historyStore.currentShengjiaoStreak) 次圣筊"
        }
        return base
    }

    // MARK: - 首次引导弹窗与模拟器可视化校验钩子
    private func handleInitialPresentation() {
        #if targetEnvironment(simulator)
        let env = ProcessInfo.processInfo.environment
        if let rounds = env["JIAOBEI_REPLAY_SHAKE"].flatMap(Int.init), rounds > 0 {
            hasSeenGuide = true
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(600))
                await viewModel.runSimulatorShakeReplay(divinations: rounds)
                if env["JIAOBEI_REPLAY_SHOW_HISTORY"] == "1" {
                    showHistory = true
                }
            }
            return
        }
        if env["JIAOBEI_DEMO_STATE"] == "second" {
            hasSeenGuide = true
            viewModel.runSimulatorDebugThrow(forceFlatUp: true)
            return
        }
        if env["JIAOBEI_DEMO_STATE"] == "steep" {
            hasSeenGuide = true
            viewModel.runSimulatorSteepTiltCheck()
            return
        }
        if env["JIAOBEI_DEMO_STATE"] == "asking" {
            hasSeenGuide = true
            viewModel.questionText = "周末去海边散心合适吗？"
            viewModel.runSimulatorDebugThrow(forceFlatUp: true)
            return
        }
        if env["JIAOBEI_DEMO_STATE"] == "xiaojiao" {
            hasSeenGuide = true
            viewModel.questionText = "明天要不要请假休息一天？"
            viewModel.runSimulatorDebugThrow(forceFlatUp: true)
            viewModel.runSimulatorDebugThrow(forceFlatUp: true)
            return
        }
        if env["JIAOBEI_DEMO_STATE"] == "outcome" {
            hasSeenGuide = true
            viewModel.questionText = "今天适合开始这个新计划吗？"
            viewModel.runSimulatorDebugThrow(forceFlatUp: true)
            viewModel.runSimulatorDebugThrow(forceFlatUp: false)
            return
        }
        switch env["JIAOBEI_SHOW_SHEET"] {
        case "acoustic":
            hasSeenGuide = true
            showAcousticLab = true
            return
        case "calibration":
            hasSeenGuide = true
            showCalibration = true
            return
        case "history":
            hasSeenGuide = true
            showHistory = true
            return
        case "settings":
            hasSeenGuide = true
            showSettings = true
            return
        default:
            break
        }
        if env["JIAOBEI_SHOW_GUIDE"] == "1" {
            showGuide = true
            return
        }
        if env["JIAOBEI_SKIP_GUIDE"] == "1" {
            hasSeenGuide = true
            return
        }
        #endif

        if !hasSeenGuide {
            hasSeenGuide = true
            showGuide = true
        }
    }
}
