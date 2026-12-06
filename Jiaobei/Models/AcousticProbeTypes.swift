import Foundation

/// 当前音频硬件路由快照（真实反映 AVAudioSession.currentRoute，绝不虚报）
struct AcousticRouteSnapshot: Equatable, Sendable {
    let outputName: String
    let outputPortType: String
    let isBluetoothA2DP: Bool
    let inputName: String
    let inputPortType: String
    let isBuiltInMic: Bool
    let sampleRate: Double
    let outputVolume: Float

    var isReadyForDualProbe: Bool {
        isBluetoothA2DP && isBuiltInMic
    }

    var readinessSummary: String {
        if isReadyForDualProbe {
            return "就绪：AirPods 立体声 A2DP 发声 + iPhone 机身麦克风收音"
        }
        if !isBluetoothA2DP {
            return "未走 AirPods 立体声 A2DP（当前输出：\(outputName)）"
        }
        return "输入未切回 iPhone 机身麦克风（当前输入：\(inputName)）"
    }
}

/// 单只耳机在一次声学探测中的实测指标
struct EarbudAcousticMetrics: Codable, Equatable, Sendable {
    let side: EarbudSide
    /// 相对于录音起点的到达延迟（ms）
    let arrivalOffsetMs: Double
    /// 匹配滤波峰值信噪比（dB）
    let matchedSNR_dB: Float
    /// 全频段匹配滤波峰值幅度（dBFS，具备 +35 dB 抗室内底噪能力）
    let matchedPeak_dB: Float
    /// 1.8 – 4.5 kHz 低中频带匹配滤波能量（dB）
    let lowBandEnergy_dB: Float
    /// 4.5 – 8.0 kHz 中高频带匹配滤波能量（dB）
    let midBandEnergy_dB: Float
    /// 8.0 – 14.5 kHz 高频带匹配滤波能量（dB）
    let highBandEnergy_dB: Float
    /// 全探测频带（1.8 – 14.5 kHz）总能量（dB）
    let totalEnergy_dB: Float
    /// 抗噪匹配滤波频谱倾斜（HF - LF，单位 dB；与距离近似无关，出音孔朝下贴垫面时显著降低）
    let spectralTilt_dB: Float
    /// 探测窗口外底噪水平（dB）
    let noiseFloor_dB: Float

    var hasUsableSignal: Bool {
        matchedSNR_dB >= 12.5 && matchedPeak_dB.isFinite && spectralTilt_dB.isFinite
    }
}

/// 单次左右耳顺序声学探测的完整结果
struct DualAcousticProbeResult: Equatable, Sendable {
    let timestamp: Date
    let route: AcousticRouteSnapshot
    let left: EarbudAcousticMetrics
    let right: EarbudAcousticMetrics
    /// 实测左右耳主峰时间间隔（ms），理论值为 520 ms
    let measuredInterPeakMs: Double
    let expectedInterPeakMs: Double

    var interPeakErrorMs: Double {
        abs(measuredInterPeakMs - expectedInterPeakMs)
    }

    func metrics(for side: EarbudSide) -> EarbudAcousticMetrics {
        switch side {
        case .left: return left
        case .right, .unknown: return right
        }
    }
}

/// 单只耳机某一个朝向的校准基线特征
struct EarbudAcousticBaseline: Codable, Equatable, Sendable {
    let spectralTilt_dB: Float
    let matchedPeak_dB: Float
    let totalEnergy_dB: Float
    let matchedSNR_dB: Float
    let sampleCount: Int

    init(from metrics: EarbudAcousticMetrics) {
        self.spectralTilt_dB = metrics.spectralTilt_dB
        self.matchedPeak_dB = metrics.matchedPeak_dB
        self.totalEnergy_dB = metrics.totalEnergy_dB
        self.matchedSNR_dB = metrics.matchedSNR_dB
        self.sampleCount = 1
    }

    init(
        spectralTilt_dB: Float,
        matchedPeak_dB: Float,
        totalEnergy_dB: Float,
        matchedSNR_dB: Float,
        sampleCount: Int = 1
    ) {
        self.spectralTilt_dB = spectralTilt_dB
        self.matchedPeak_dB = matchedPeak_dB
        self.totalEnergy_dB = totalEnergy_dB
        self.matchedSNR_dB = matchedSNR_dB
        self.sampleCount = sampleCount
    }

    func merged(with metrics: EarbudAcousticMetrics) -> EarbudAcousticBaseline {
        let n = Float(sampleCount)
        let nextN = n + 1
        return EarbudAcousticBaseline(
            spectralTilt_dB: (spectralTilt_dB * n + metrics.spectralTilt_dB) / nextN,
            matchedPeak_dB: (matchedPeak_dB * n + metrics.matchedPeak_dB) / nextN,
            totalEnergy_dB: (totalEnergy_dB * n + metrics.totalEnergy_dB) / nextN,
            matchedSNR_dB: (matchedSNR_dB * n + metrics.matchedSNR_dB) / nextN,
            sampleCount: sampleCount + 1
        )
    }
}

/// 双耳声学正反面校准档案（按当前支撑面采集，持久化于 UserDefaults）
struct AcousticCalibrationProfile: Codable, Equatable, Sendable {
    var leftFlatUp: EarbudAcousticBaseline?
    var leftConvexUp: EarbudAcousticBaseline?
    var rightFlatUp: EarbudAcousticBaseline?
    var rightConvexUp: EarbudAcousticBaseline?
    var surfaceNote: String
    var updatedAt: Date

    init(
        leftFlatUp: EarbudAcousticBaseline? = nil,
        leftConvexUp: EarbudAcousticBaseline? = nil,
        rightFlatUp: EarbudAcousticBaseline? = nil,
        rightConvexUp: EarbudAcousticBaseline? = nil,
        surfaceNote: String = "床面 / 软垫",
        updatedAt: Date = Date()
    ) {
        self.leftFlatUp = leftFlatUp
        self.leftConvexUp = leftConvexUp
        self.rightFlatUp = rightFlatUp
        self.rightConvexUp = rightConvexUp
        self.surfaceNote = surfaceNote
        self.updatedAt = updatedAt
    }

    var isComplete: Bool {
        leftFlatUp != nil && leftConvexUp != nil && rightFlatUp != nil && rightConvexUp != nil
    }

    func baseline(for side: EarbudSide, face: CupFace) -> EarbudAcousticBaseline? {
        switch (side, face) {
        case (.left, .flatUp): return leftFlatUp
        case (.left, .convexUp): return leftConvexUp
        case (.right, .flatUp): return rightFlatUp
        case (.right, .convexUp): return rightConvexUp
        default: return nil
        }
    }

    /// 匹配滤波频谱倾斜分离度（dB）
    func tiltSeparationDB(for side: EarbudSide) -> Float? {
        guard let flat = baseline(for: side, face: .flatUp),
              let convex = baseline(for: side, face: .convexUp) else { return nil }
        return flat.spectralTilt_dB - convex.spectralTilt_dB
    }

    /// 匹配滤波峰值幅度分离度（dB，抗室内稳态噪音）
    func peakSeparationDB(for side: EarbudSide) -> Float? {
        guard let flat = baseline(for: side, face: .flatUp),
              let convex = baseline(for: side, face: .convexUp) else { return nil }
        return flat.matchedPeak_dB - convex.matchedPeak_dB
    }

    /// 总能量分离度（dB）
    func energySeparationDB(for side: EarbudSide) -> Float? {
        guard let flat = baseline(for: side, face: .flatUp),
              let convex = baseline(for: side, face: .convexUp) else { return nil }
        return flat.totalEnergy_dB - convex.totalEnergy_dB
    }

    /// 综合二维抗噪特征间距（加权欧氏分离度，单位 dB）
    func compositeSeparationDB(for side: EarbudSide, tiltWeight: Float = 0.45, peakWeight: Float = 0.55) -> Float? {
        guard let dt = tiltSeparationDB(for: side),
              let dp = peakSeparationDB(for: side) else { return nil }
        let wt = tiltWeight * dt
        let wp = peakWeight * dp
        return sqrt(wt * wt + wp * wp)
    }

    enum SeparationQuality: String, Sendable {
        case strong
        case moderate
        case weak
        case uncalibrated

        var title: String {
            switch self {
            case .strong: return "区分清晰（适合双耳同抛）"
            case .moderate: return "区分偏弱（建议平铺软垫/靠近手机）"
            case .weak: return "当前表面区分不足（误差会较大）"
            case .uncalibrated: return "尚未完成正反面基线采样"
            }
        }
    }

    var overallQuality: SeparationQuality {
        guard isComplete,
              let sepL = compositeSeparationDB(for: .left),
              let sepR = compositeSeparationDB(for: .right) else {
            return .uncalibrated
        }
        let minSep = min(sepL, sepR)
        if minSep >= 3.5 { return .strong }
        if minSep >= 1.6 { return .moderate }
        return .weak
    }
}

/// 声学分类器对副耳朝向的判定结果
struct AcousticFacePrediction: Equatable, Sendable {
    let targetSide: EarbudSide
    let predictedFace: CupFace
    /// 置信度 0.50 ... 0.99
    let confidence: Double
    /// 沿正反面校准轴的带符号裕度（正=偏平面朝上，负=偏凸面朝上，绝对值越大越稳）
    let marginDB: Float
    /// 目标耳的实测匹配滤波 SNR（dB）
    let targetSNR_dB: Float
    /// 是否使用了主耳 IMU 真值做同抛环境补偿
    let usedPrimaryAnchor: Bool
    /// 主耳补偿偏移（dB）
    let anchorEnergyShiftDB: Float
    let anchorTiltShiftDB: Float
    /// 是否达到可靠判定门槛
    let isReliable: Bool
    let reason: String
}

/// 实验室人工标注的真实对照试验记录（用于客观量化命中率）
struct AcousticValidationTrial: Identifiable, Equatable, Sendable {
    let id: UUID
    let timestamp: Date
    let groundTruthFace: CupFace
    let prediction: AcousticFacePrediction
    let probe: DualAcousticProbeResult

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        groundTruthFace: CupFace,
        prediction: AcousticFacePrediction,
        probe: DualAcousticProbeResult
    ) {
        self.id = id
        self.timestamp = timestamp
        self.groundTruthFace = groundTruthFace
        self.prediction = prediction
        self.probe = probe
    }

    var isCorrect: Bool {
        prediction.predictedFace == groundTruthFace
    }
}

extension EarbudSide {
    /// 获取另一侧耳机（已知主耳为左耳时，副耳即右耳，反之亦然）
    var opposite: EarbudSide {
        switch self {
        case .left: return .right
        case .right: return .left
        case .unknown: return .right
        }
    }
}
