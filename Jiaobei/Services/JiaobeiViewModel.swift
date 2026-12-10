import Foundation
import Observation
import simd

/// 掷筊核心协调控制器：串联真实传感器、校准、状态机、3D 姿态与历史记录
@MainActor
@Observable
final class JiaobeiViewModel {
    // MARK: - 用户可见状态
    private(set) var streamState: SensorStreamState = .waitingForConnection
    private(set) var motionPermission: MotionPermission = AirPodsMotionService.permission
    private(set) var phase: RitualPhase = .readyForFirst
    private(set) var liveQuaternion: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    /// 手机模式下与第一杯一同晃出的第二只虚拟杯（画面姿态）；AirPods 模式为 nil
    private(set) var companionQuaternion: simd_quatf?
    private(set) var liveFlatNormalY: Float = 1.0
    private(set) var liveEulerDegrees: (pitch: Float, roll: Float, yaw: Float) = (0, 0, 0)
    private(set) var liveAccelG: Float = 0
    private(set) var liveAngularSpeed: Float = 0
    private(set) var liveGravityBody: SIMD3<Float> = SIMD3<Float>(0, 0, -1)
    private(set) var airborneLiftFactor: Float = 0

    var questionText: String = ""
    var sensorSource: SensorSource {
        didSet {
            guard oldValue != sensorSource else { return }
            defaults.set(sensorSource.rawValue, forKey: Keys.sensorSource)
            detector.reset()
            phase = detector.phase
            shakeToss.reset()
            companionQuaternion = nil
            if sensorSource == .iphoneIMU { syncShakeDisplay() }
            yawZeroOffset = 0
            hasInitialYaw = false
            motionService.start(source: sensorSource)
        }
    }

    var sensitivityMode: SensitivityPreset {
        didSet {
            defaults.set(sensitivityMode.rawValue, forKey: Keys.sensitivityPreset)
            detector.sensitivity = sensitivityMode.config
        }
    }

    var soundEnabled: Bool {
        didSet {
            defaults.set(soundEnabled, forKey: Keys.soundEnabled)
            soundEngine.soundEnabled = soundEnabled
        }
    }

    var bgmEnabled: Bool {
        didSet {
            defaults.set(bgmEnabled, forKey: Keys.bgmEnabled)
            soundEngine.bgmEnabled = bgmEnabled
        }
    }

    var hapticsEnabled: Bool {
        didSet {
            defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
            soundEngine.hapticsEnabled = hapticsEnabled
        }
    }

    private(set) var airPodsCalibration: CalibrationProfile
    private(set) var iPhoneCalibration: CalibrationProfile
    private(set) var acousticCalibration: AcousticCalibrationProfile?
    private(set) var isAcousticProbing: Bool = false
    private(set) var lastAcousticPrediction: AcousticFacePrediction?
    private(set) var acousticProbeError: String?

    var dualAcousticModeEnabled: Bool {
        didSet {
            defaults.set(dualAcousticModeEnabled, forKey: Keys.dualAcousticModeEnabled)
            if !dualAcousticModeEnabled {
                acousticProbeTask?.cancel()
                isAcousticProbing = false
                acousticProbeError = nil
            }
        }
    }

    let historyStore: HistoryStore

    // MARK: - 内部组件
    private let motionService = AirPodsMotionService()
    private let detector: ThrowDetector
    private let soundEngine = WoodSoundEngine()
    private let acousticProbeService = AcousticProbeService()
    private let defaults: UserDefaults

    private var yawZeroOffset: Float = 0
    private var hasInitialYaw = false
    private var latestSample: MotionSample?
    private var hasStarted = false
    private var acousticProbeTask: Task<Void, Never>?
    /// 手机模式的两只虚拟筊杯：手机握在手里不会自己翻面，所以由晃动驱动虚拟杯翻转落定，
    /// 一次晃动同时掷出两杯
    private var shakeToss = ShakeTossModel()

    /// 手机模式不读手机自身朝向，无需校准正反面；一次晃动同时落两杯
    var usesShakeToss: Bool {
        sensorSource == .iphoneIMU
    }

    enum SensitivityPreset: String, CaseIterable, Identifiable {
        case pillowFriendly
        case firmThrow

        var id: String { rawValue }

        var title: String {
            switch self {
            case .pillowFriendly: return "枕头轻抛（推荐）"
            case .firmThrow: return "稳健抛掷（防误触）"
            }
        }

        var detail: String {
            switch self {
            case .pillowFriendly: return "轻微翻转抛到枕头即可触发，适合保护耳机"
            case .firmThrow: return "需明显向上抛掷才触发，适合拿在手里走动时防误判"
            }
        }

        var config: ThrowSensitivity {
            switch self {
            case .pillowFriendly: return .pillowFriendly
            case .firmThrow: return .firmThrow
            }
        }
    }

    private enum Keys {
        static let sensorSource = "com.yetone.jiaobei.sensorSource"
        static let sensitivityPreset = "com.yetone.jiaobei.sensitivityPreset"
        static let soundEnabled = "com.yetone.jiaobei.soundEnabled"
        static let bgmEnabled = "com.yetone.jiaobei.bgmEnabled"
        static let hapticsEnabled = "com.yetone.jiaobei.hapticsEnabled"
        static let airPodsCalibration = "com.yetone.jiaobei.calibration.airpods"
        static let iPhoneCalibration = "com.yetone.jiaobei.calibration.iphone"
        static let acousticCalibration = "com.yetone.jiaobei.calibration.acoustic.v2"
        static let dualAcousticModeEnabled = "com.yetone.jiaobei.dualAcousticModeEnabled"
    }

    var activeCalibration: CalibrationProfile {
        sensorSource == .airPods ? airPodsCalibration : iPhoneCalibration
    }

    var currentPredictedFace: CupFace {
        if usesShakeToss && shakeToss.stage != .spinning {
            return shakeToss.resolvedFace(cup: 0)
        }
        return OrientationMath.classifyFace(flatNormalY: liveFlatNormalY)
    }

    /// 手机模式双杯同掷：两杯已确定的落面（晃动中为 nil）
    var predictedShakeFaces: (first: CupFace, second: CupFace)? {
        guard usesShakeToss, shakeToss.stage != .spinning else { return nil }
        return (shakeToss.resolvedFace(cup: 0), shakeToss.resolvedFace(cup: 1))
    }

    /// 定杯时采用的姿态：手机模式取虚拟杯已确定的落定面，AirPods 模式取实时姿态
    private var lockingPose: (quaternion: simd_quatf, flatNormalY: Float) {
        if usesShakeToss {
            return (shakeToss.resolvedQuaternion(cup: 0), shakeToss.resolvedFlatNormalY(cup: 0))
        }
        return (liveQuaternion, liveFlatNormalY)
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.historyStore = HistoryStore(defaults: defaults)

        let savedSource = defaults.string(forKey: Keys.sensorSource).flatMap(SensorSource.init(rawValue:)) ?? .airPods
        self.sensorSource = savedSource

        let savedPreset = defaults.string(forKey: Keys.sensitivityPreset).flatMap(SensitivityPreset.init(rawValue:)) ?? .pillowFriendly
        self.sensitivityMode = savedPreset
        self.detector = ThrowDetector(sensitivity: savedPreset.config)

        self.soundEnabled = defaults.object(forKey: Keys.soundEnabled) as? Bool ?? true
        self.bgmEnabled = defaults.object(forKey: Keys.bgmEnabled) as? Bool ?? true
        self.hapticsEnabled = defaults.object(forKey: Keys.hapticsEnabled) as? Bool ?? true

        if let data = defaults.data(forKey: Keys.airPodsCalibration),
           let decoded = try? JSONDecoder().decode(CalibrationProfile.self, from: data) {
            self.airPodsCalibration = decoded
        } else {
            self.airPodsCalibration = .defaultAirPods
        }

        if let data = defaults.data(forKey: Keys.iPhoneCalibration),
           let decoded = try? JSONDecoder().decode(CalibrationProfile.self, from: data) {
            self.iPhoneCalibration = decoded
        } else {
            self.iPhoneCalibration = .defaultIPhone
        }

        let decodedAcousticCal: AcousticCalibrationProfile?
        if let data = defaults.data(forKey: Keys.acousticCalibration),
           let decoded = try? JSONDecoder().decode(AcousticCalibrationProfile.self, from: data) {
            decodedAcousticCal = decoded
        } else {
            decodedAcousticCal = nil
        }
        self.acousticCalibration = decodedAcousticCal
        self.dualAcousticModeEnabled =
            (defaults.object(forKey: Keys.dualAcousticModeEnabled) as? Bool ?? false)
            && (decodedAcousticCal?.isComplete ?? false)

        soundEngine.soundEnabled = soundEnabled
        soundEngine.bgmEnabled = bgmEnabled
        soundEngine.hapticsEnabled = hapticsEnabled

        motionService.onStateChange = { [weak self] newState in
            guard let self else { return }
            self.streamState = newState
            if !newState.isStreaming {
                self.airborneLiftFactor = 0
                // 若耳机刚落定在桌面上开始倒计时、随后蓝牙/离耳检测暂停推送，则直接用最后有效姿态完成定杯，避免卡死在落定中
                if self.phase.isSettling {
                    let pose = self.lockingPose
                    let events = self.detector.lockCurrentOrientation(
                        sceneQuaternion: pose.quaternion,
                        flatNormalY: pose.flatNormalY
                    )
                    self.phase = self.detector.phase
                    self.handleDetectorEvents(self.landCompanionCupIfNeeded(after: events))
                }
            }
        }
        motionService.onSample = { [weak self] sample in
            self?.handleSample(sample)
        }
    }

    func startSensorsIfNeeded() {
        soundEngine.startBGMIfEnabled()
        guard !hasStarted else { return }
        hasStarted = true
        motionService.start(source: sensorSource)
    }

    func setSceneActive(_ active: Bool) {
        soundEngine.setAppActive(active)
        if active {
            refreshMotionPermission()
        }
    }

    /// 主动弹出「运动与健身」授权框（不依赖 AirPods 是否已连接）
    func requestMotionPermission() async {
        _ = await motionService.requestPermission()
        refreshMotionPermission()
    }

    /// 权限变化后（系统弹窗作答、从系统设置返回）重启 AirPods 数据流，避免停留在旧状态
    func refreshMotionPermission() {
        let latest = AirPodsMotionService.permission
        guard latest != motionPermission else { return }
        motionPermission = latest
        if hasStarted && sensorSource == .airPods {
            motionService.start(source: .airPods)
        }
    }

    func stopSensors() {
        hasStarted = false
        motionService.stop()
    }

    func resetRitual() {
        acousticProbeTask?.cancel()
        isAcousticProbing = false
        acousticProbeError = nil
        lastAcousticPrediction = nil
        soundEngine.stopOutcomeMusic()
        detector.reset()
        phase = detector.phase
        shakeToss.reset()
        if usesShakeToss { syncShakeDisplay() }
        airborneLiftFactor = 0
    }

    func retryCurrentCup() {
        acousticProbeTask?.cancel()
        isAcousticProbing = false
        acousticProbeError = nil
        detector.retryCurrentCup()
        phase = detector.phase
        airborneLiftFactor = 0
    }

    /// 将当前水平朝向设为正对用户
    func recenterYaw() {
        guard let sample = latestSample else { return }
        let rawQuat = OrientationMath.sceneKitQuaternion(
            attitude: sample.attitudeQuaternion,
            calibration: activeCalibration,
            yawZeroOffset: 0
        )
        let currentYaw = OrientationMath.extractYawRadians(from: rawQuat)
        yawZeroOffset = -currentYaw
        hasInitialYaw = true
    }

    /// 校准：将当前静置朝上的一面设为「平面朝上（阳面）」
    func calibrateFlatUpFromCurrentPose() -> Bool {
        // 手机模式的结果来自虚拟筊杯，与手机朝向无关，校准没有意义
        guard !usesShakeToss, streamState.isStreaming, let sample = latestSample else { return false }
        let profile = OrientationMath.calibratedProfile(fromFlatUpGravity: sample.gravityBody)
        saveCalibration(profile, for: sensorSource)
        recenterYaw()
        return true
    }

    func resetCalibrationToDefault() {
        let fallback: CalibrationProfile = (sensorSource == .airPods) ? .defaultAirPods : .defaultIPhone
        saveCalibration(fallback, for: sensorSource)
        yawZeroOffset = 0
        hasInitialYaw = false
    }

    /// 兜底：手动定杯（当非常轻柔地翻面放好、未触发抛掷阈值时）
    /// 手机模式下必须先晃一次、且杯子已停稳，才能手动定杯
    var canLockManually: Bool {
        guard streamState.isStreaming else { return false }
        guard usesShakeToss else { return true }
        return shakeToss.hasUnconsumedToss && shakeToss.stage != .spinning
    }

    func lockCurrentCupManually() {
        guard canLockManually else { return }
        acousticProbeTask?.cancel()
        isAcousticProbing = false
        acousticProbeError = nil
        let pose = lockingPose
        let events = detector.lockCurrentOrientation(
            sceneQuaternion: pose.quaternion,
            flatNormalY: pose.flatNormalY
        )
        phase = detector.phase
        airborneLiftFactor = 0
        handleDetectorEvents(landCompanionCupIfNeeded(after: events))
    }

    // MARK: - 双耳声学感知实验室 & 实验模式 API
    var canUseDualAcousticThrow: Bool {
        dualAcousticModeEnabled
            && sensorSource == .airPods
            && (acousticCalibration?.isComplete ?? false)
    }

    func inspectAcousticRoute() async -> AcousticRouteSnapshot {
        await acousticProbeService.inspectCurrentRoute(
            suspendAudio: { [weak self] in self?.soundEngine.suspendForAcousticProbe() },
            resumeAudio: { [weak self] in self?.soundEngine.resumeAfterAcousticProbe() }
        )
    }

    func captureAcousticCalibration(
        face: CupFace,
        requireBluetoothA2DP: Bool = true
    ) async throws -> DualAcousticProbeResult {
        let probe = try await acousticProbeService.runDualProbe(
            requireBluetoothA2DP: requireBluetoothA2DP,
            suspendAudio: { [weak self] in self?.soundEngine.suspendForAcousticProbe() },
            resumeAudio: { [weak self] in self?.soundEngine.resumeAfterAcousticProbe() }
        )
        var profile = acousticCalibration ?? AcousticCalibrationProfile()
        switch face {
        case .flatUp:
            profile.leftFlatUp = profile.leftFlatUp?.merged(with: probe.left) ?? EarbudAcousticBaseline(from: probe.left)
            profile.rightFlatUp = profile.rightFlatUp?.merged(with: probe.right) ?? EarbudAcousticBaseline(from: probe.right)
        case .convexUp:
            profile.leftConvexUp = profile.leftConvexUp?.merged(with: probe.left) ?? EarbudAcousticBaseline(from: probe.left)
            profile.rightConvexUp = profile.rightConvexUp?.merged(with: probe.right) ?? EarbudAcousticBaseline(from: probe.right)
        case .standing:
            break
        }
        profile.updatedAt = Date()
        saveAcousticCalibration(profile)
        return probe
    }

    func runAcousticDiagnosticProbe(
        requireBluetoothA2DP: Bool = true
    ) async throws -> (DualAcousticProbeResult, AcousticFacePrediction?) {
        let probe = try await acousticProbeService.runDualProbe(
            requireBluetoothA2DP: requireBluetoothA2DP,
            suspendAudio: { [weak self] in self?.soundEngine.suspendForAcousticProbe() },
            resumeAudio: { [weak self] in self?.soundEngine.resumeAfterAcousticProbe() }
        )
        let prediction: AcousticFacePrediction?
        if let cal = acousticCalibration, cal.isComplete {
            let primarySide = activePrimaryEarbudSide
            let primaryIMUFace: CupFace? = streamState.isStreaming ? currentPredictedFace : nil
            prediction = AcousticProbeDSP.classifySecondaryEarbud(
                probe: probe,
                calibration: cal,
                primarySide: primarySide,
                primaryIMUFace: primaryIMUFace
            )
            lastAcousticPrediction = prediction
        } else {
            prediction = nil
        }
        return (probe, prediction)
    }

    func resetAcousticCalibration() {
        acousticCalibration = nil
        dualAcousticModeEnabled = false
        defaults.removeObject(forKey: Keys.acousticCalibration)
    }

    func retryAcousticSecondCup() {
        guard case .readyForSecond(let first) = phase, canUseDualAcousticThrow else { return }
        scheduleDualAcousticSecondCupProbe(firstResult: first, initialDelayMs: 120)
    }

    private var activePrimaryEarbudSide: EarbudSide {
        if case .streaming(let side) = streamState, side != .unknown {
            return side
        }
        return latestSample?.earbudSide ?? .left
    }

    private func scheduleDualAcousticSecondCupProbe(firstResult: CupLandingResult, initialDelayMs: Int) {
        acousticProbeTask?.cancel()
        acousticProbeError = nil
        isAcousticProbing = true

        acousticProbeTask = Task { @MainActor [weak self] in
            if initialDelayMs > 0 {
                try? await Task.sleep(for: .milliseconds(initialDelayMs))
            }
            guard let self, !Task.isCancelled else { return }
            guard case .readyForSecond = self.phase,
                  let cal = self.acousticCalibration, cal.isComplete else {
                self.isAcousticProbing = false
                return
            }

            do {
                let probe = try await self.acousticProbeService.runDualProbe(
                    requireBluetoothA2DP: true,
                    suspendAudio: { [weak self] in self?.soundEngine.suspendForAcousticProbe() },
                    resumeAudio: { [weak self] in self?.soundEngine.resumeAfterAcousticProbe() }
                )
                guard !Task.isCancelled, case .readyForSecond = self.phase else {
                    self.isAcousticProbing = false
                    return
                }

                let prediction = AcousticProbeDSP.classifySecondaryEarbud(
                    probe: probe,
                    calibration: cal,
                    primarySide: self.activePrimaryEarbudSide,
                    primaryIMUFace: firstResult.face
                )
                self.lastAcousticPrediction = prediction
                self.isAcousticProbing = false

                guard prediction.isReliable else {
                    self.acousticProbeError = prediction.reason
                    return
                }

                let secondQuat = Self.restingQuaternion(
                    for: prediction.predictedFace,
                    yawRadians: 0.35
                )
                let secondNormalY = OrientationMath.flatNormalWorldY(sceneQuaternion: secondQuat)
                let events = self.detector.lockCurrentOrientation(
                    sceneQuaternion: secondQuat,
                    flatNormalY: secondNormalY
                )
                self.phase = self.detector.phase
                self.handleDetectorEvents(events)
            } catch {
                guard !Task.isCancelled else { return }
                self.isAcousticProbing = false
                self.acousticProbeError = error.localizedDescription
            }
        }
    }

    private static func restingQuaternion(for face: CupFace, yawRadians: Float) -> simd_quatf {
        let yaw = simd_quatf(angle: yawRadians, axis: SIMD3<Float>(0, 1, 0))
        switch face {
        case .flatUp:
            return simd_normalize(yaw)
        case .convexUp:
            let flip = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
            return simd_normalize(yaw * flip)
        case .standing:
            let stand = simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(1, 0, 0))
            return simd_normalize(yaw * stand)
        }
    }

    private func saveAcousticCalibration(_ profile: AcousticCalibrationProfile) {
        acousticCalibration = profile
        if let data = try? JSONEncoder().encode(profile) {
            defaults.set(data, forKey: Keys.acousticCalibration)
        }
    }

    #if targetEnvironment(simulator)
    /// 仅在 Xcode 模拟器调试界面可见的物理抛掷测试触发器（真机编译时完全剔除）
    func runSimulatorDebugThrow(forceFlatUp: Bool? = nil) {
        let isFlat = forceFlatUp ?? Bool.random()
        let yaw = Float.random(in: -0.7...0.7)
        let pitchTilt = Float.random(in: -0.05...0.05)
        let baseFlip: Float = isFlat ? 0 : .pi
        let q = simd_normalize(
            simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) *
            simd_quatf(angle: baseFlip + pitchTilt, axis: SIMD3<Float>(1, 0, 0))
        )
        let normalY = OrientationMath.flatNormalWorldY(sceneQuaternion: q)
        liveQuaternion = q
        liveFlatNormalY = normalY
        liveEulerDegrees = OrientationMath.eulerDegrees(from: q)

        let events = detector.lockCurrentOrientation(sceneQuaternion: q, flatNormalY: normalY)
        phase = detector.phase
        handleDetectorEvents(events)
    }

    /// 模拟器复现「水平仪（只需晃动手机）」模式：把合成的晃手机轨迹以 60Hz 实时喂入与真机相同的
    /// handleSample → ThrowDetector 管线，每卦晃一次同时落两杯，连起 `divinations` 卦，并把结果打印到 stdout。
    func runSimulatorShakeReplay(divinations: Int, seed: UInt64 = 20261206) async {
        sensorSource = .iphoneIMU
        motionService.stop()
        streamState = .streaming(.unknown)
        resetRitual()

        var rng = SyntheticShakeTrace.SeededGenerator(seed: seed)
        var clock = ProcessInfo.processInfo.systemUptime
        var faces: [CupFace] = []
        var outcomes: [DivinationOutcome] = []

        for round in 0..<divinations {
            if round > 0 { resetRitual() }
            // 双杯同掷：一次晃动就该定下两杯
            let gesture = SyntheticShakeTrace.randomGesture(using: &rng)
            let samples = SyntheticShakeTrace.samples(gesture: gesture, startTime: clock, using: &rng)
            for sample in samples {
                handleSample(sample)
                try? await Task.sleep(for: .milliseconds(16))
            }
            clock = (samples.last?.timestamp ?? clock) + 1.0 / 60.0
            if let first = phase.firstResult, let second = phase.secondResult {
                faces.append(first.face)
                faces.append(second.face)
                print("[ShakeReplay] round \(round + 1): \(first.face.title) + \(second.face.title) holdPitch=\(String(format: "%.2f", gesture.holdPitch))")
            } else {
                print("[ShakeReplay] round \(round + 1): gesture did not land both cups (phase=\(phase))")
            }
            fflush(stdout)
            if let outcome = phase.outcome { outcomes.append(outcome) }
            try? await Task.sleep(for: .milliseconds(700))
        }

        let flat = faces.filter { $0 == .flatUp }.count
        let convex = faces.filter { $0 == .convexUp }.count
        let standing = faces.filter { $0 == .standing }.count
        print("[ShakeReplay] SUMMARY cups=\(faces.count) flatUp=\(flat) convexUp=\(convex) standing=\(standing) outcomes=\(outcomes.map(\.title))")
        fflush(stdout)
    }

    /// 模拟器回归测试：复现双杯沿 Z 轴纵向摆放 + 55° 大倾角姿态，校验不穿地不互相裁切
    func runSimulatorSteepTiltCheck() {
        let q1 = simd_normalize(
            simd_quatf(angle: .pi * 0.48, axis: SIMD3<Float>(0, 1, 0)) *
            simd_quatf(angle: 0.72, axis: SIMD3<Float>(0, 0, 1))
        )
        let events = detector.lockCurrentOrientation(
            sceneQuaternion: q1,
            flatNormalY: OrientationMath.flatNormalWorldY(sceneQuaternion: q1)
        )
        phase = detector.phase
        handleDetectorEvents(events)

        let q2 = simd_normalize(
            simd_quatf(angle: .pi * 0.48, axis: SIMD3<Float>(0, 1, 0)) *
            simd_quatf(angle: -0.95, axis: SIMD3<Float>(0, 0, 1))
        )
        let events2 = detector.lockCurrentOrientation(
            sceneQuaternion: q2,
            flatNormalY: OrientationMath.flatNormalWorldY(sceneQuaternion: q2)
        )
        phase = detector.phase
        handleDetectorEvents(events2)
    }
    #endif

    // MARK: - 私有处理
    private func handleSample(_ sample: MotionSample) {
        latestSample = sample
        liveGravityBody = sample.gravityBody
        liveAccelG = sample.linearAccelerationMagnitude
        liveAngularSpeed = sample.angularSpeed

        if !hasInitialYaw {
            let uncentered = OrientationMath.sceneKitQuaternion(
                attitude: sample.attitudeQuaternion,
                calibration: activeCalibration,
                yawZeroOffset: 0
            )
            yawZeroOffset = -OrientationMath.extractYawRadians(from: uncentered)
            hasInitialYaw = true
        }

        // AirPods 模式：耳机本身就是那只杯，直接用它的真实姿态。
        // 手机模式：手机停下后总被握成屏幕朝上，不能拿它的姿态判正反，改由晃动驱动虚拟杯。
        let sceneQuat: simd_quatf
        let flatY: Float
        if usesShakeToss {
            let touchedDown = shakeToss.step(sample: sample)
            // 两杯倒下贴地时各响一声木头轻磕，前后错开，像真的两只筊杯先后落地
            for cup in touchedDown where phase.cupIndexBeingThrown == 1 {
                soundEngine.playWoodClack(intensity: cup == 0 ? 0.62 : 0.5)
            }
            sceneQuat = shakeToss.resolvedQuaternion(cup: 0)
            flatY = shakeToss.resolvedFlatNormalY(cup: 0)
            syncShakeDisplay()
        } else {
            sceneQuat = OrientationMath.sceneKitQuaternion(
                attitude: sample.attitudeQuaternion,
                calibration: activeCalibration,
                yawZeroOffset: yawZeroOffset
            )
            flatY = OrientationMath.flatNormalWorldY(sceneQuaternion: sceneQuat)
            liveQuaternion = sceneQuat
            liveFlatNormalY = flatY
        }
        liveEulerDegrees = OrientationMath.eulerDegrees(from: liveQuaternion)

        // 双耳声学探测期间冻结抛掷状态机，避免床垫微震误把 .readyForSecond 切到 .secondInAir 导致探针结果被丢弃
        guard !isAcousticProbing else { return }

        let events = detector.process(
            sample: sample,
            sceneQuaternion: sceneQuat,
            flatNormalY: flatY
        )
        phase = detector.phase

        // 空中翻滚时根据真实运动强度平滑抬升 3D 高度，落定时自然贴回红垫
        let targetLift: Float
        if phase.isAirborne {
            let motionEnergy = min(1.0, (sample.angularSpeed / 12.0) * 0.65 + (sample.linearAccelerationMagnitude / 2.2) * 0.35)
            targetLift = max(0.32, motionEnergy)
        } else if phase.isSettling {
            targetLift = 0.04
        } else {
            targetLift = 0.0
        }
        airborneLiftFactor = airborneLiftFactor * 0.78 + targetLift * 0.22

        handleDetectorEvents(landCompanionCupIfNeeded(after: events))
    }

    /// 把虚拟杯的画面姿态同步到舞台
    private func syncShakeDisplay() {
        liveQuaternion = shakeToss.displayQuaternion(cup: 0)
        liveFlatNormalY = OrientationMath.flatNormalWorldY(sceneQuaternion: liveQuaternion)
        companionQuaternion = shakeToss.displayQuaternion(cup: 1)
    }

    /// 手机模式双杯同掷：第一杯一落定，第二只同时晃出的杯也随之定下，直接出卦。
    /// 状态机仍按「第一杯 → 第二杯」两步走，这里在同一帧内替第二杯补上定杯。
    private func landCompanionCupIfNeeded(after events: [ThrowDetectorEvent]) -> [ThrowDetectorEvent] {
        guard usesShakeToss,
              events.contains(where: { if case .cupLanded(1, _) = $0 { return true } else { return false } }),
              case .readyForSecond = detector.phase else {
            return events
        }
        let companionEvents = detector.lockCurrentOrientation(
            sceneQuaternion: shakeToss.resolvedQuaternion(cup: 1),
            flatNormalY: shakeToss.resolvedFlatNormalY(cup: 1)
        )
        phase = detector.phase
        return events + companionEvents
    }

    private func handleDetectorEvents(_ events: [ThrowDetectorEvent]) {
        // 两杯在同一帧定下时，第一杯的落定音效会和卦象配乐叠在一起，只留后者
        let completesNow = events.contains { if case .divinationCompleted = $0 { return true } else { return false } }
        for event in events {
            switch event {
            case .launched:
                soundEngine.playLaunch()
            case .impactDetected(let intensity):
                soundEngine.playWoodClack(intensity: intensity)
            case .cupLanded(let cupIndex, let result):
                if usesShakeToss {
                    shakeToss.consumeToss()
                }
                if cupIndex == 1 {
                    if canUseDualAcousticThrow {
                        // 双耳同抛时不播第一杯木头音效，避免余音干扰 350ms 后的声学探测
                        scheduleDualAcousticSecondCupProbe(firstResult: result, initialDelayMs: 350)
                    } else if !completesNow {
                        soundEngine.playLanded(isFinal: false)
                    }
                }
            case .divinationCompleted(let outcome):
                soundEngine.playLanded(isFinal: true, outcome: outcome)
                if let first = phase.firstResult, let second = phase.secondResult {
                    let trimmed = questionText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let record = TossRecord(
                        question: trimmed.isEmpty ? "诚心默念" : trimmed,
                        firstFace: first.face,
                        secondFace: second.face,
                        outcome: outcome,
                        sensorSource: sensorSource
                    )
                    historyStore.append(record)
                }
            }
        }
    }

    private func saveCalibration(_ profile: CalibrationProfile, for source: SensorSource) {
        switch source {
        case .airPods:
            airPodsCalibration = profile
            if let data = try? JSONEncoder().encode(profile) {
                defaults.set(data, forKey: Keys.airPodsCalibration)
            }
        case .iphoneIMU:
            iPhoneCalibration = profile
            if let data = try? JSONEncoder().encode(profile) {
                defaults.set(data, forKey: Keys.iPhoneCalibration)
            }
        }
    }
}
