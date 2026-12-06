import Foundation
import simd

/// 单个筊杯落定后的朝向
enum CupFace: String, Codable, Equatable, Sendable {
    /// 平面朝上（阳面 / 敞开）
    case flatUp
    /// 凸面朝上（阴面 / 覆盖）
    case convexUp
    /// 极罕见的侧立状态（立筊）
    case standing

    var title: String {
        switch self {
        case .flatUp: return "平面朝上"
        case .convexUp: return "凸面朝上"
        case .standing: return "立筊"
        }
    }

    var shortLabel: String {
        switch self {
        case .flatUp: return "平（阳）"
        case .convexUp: return "凸（阴）"
        case .standing: return "立"
        }
    }

    var symbol: String {
        switch self {
        case .flatUp: return "◡"
        case .convexUp: return "◠"
        case .standing: return "│"
        }
    }
}

/// 两杯综合卦象结果（传统闽台掷筊规则）
enum DivinationOutcome: String, Codable, Equatable, Sendable {
    /// 一平一凸：圣筊 / 允筊
    case shengjiao
    /// 两平朝上：笑筊
    case xiaojiao
    /// 两凸朝上：阴筊 / 怒筊 / 盖杯
    case yinjiao
    /// 任一杯侧立：立筊（奇兆）
    case lijiao

    static func evaluate(first: CupFace, second: CupFace) -> DivinationOutcome {
        if first == .standing || second == .standing {
            return .lijiao
        }
        switch (first, second) {
        case (.flatUp, .convexUp), (.convexUp, .flatUp):
            return .shengjiao
        case (.flatUp, .flatUp):
            return .xiaojiao
        case (.convexUp, .convexUp):
            return .yinjiao
        default:
            return .lijiao
        }
    }

    var title: String {
        switch self {
        case .shengjiao: return "聖筊"
        case .xiaojiao: return "笑筊"
        case .yinjiao: return "陰筊"
        case .lijiao: return "立筊"
        }
    }

    /// 普通人一眼看懂的白话结论
    var plainVerdict: String {
        switch self {
        case .shengjiao: return "同意 · 可以去做"
        case .xiaojiao: return "没表态 · 换个问法再掷"
        case .yinjiao: return "暂不建议 · 先缓一缓"
        case .lijiao: return "极其罕见 · 特别提醒"
        }
    }

    var subtitle: String {
        switch self {
        case .shengjiao: return "一平一凸 · \(plainVerdict)"
        case .xiaojiao: return "两平朝上 · \(plainVerdict)"
        case .yinjiao: return "两凸朝上 · \(plainVerdict)"
        case .lijiao: return "杯身侧立 · \(plainVerdict)"
        }
    }

    var interpretation: String {
        switch self {
        case .shengjiao:
            return "好结果！这件事方向不错，可以放心去做。如果是很重要的决定，按习俗可以连掷三次圣筊确认。"
        case .xiaojiao:
            return "意思是「笑而不答」——可能你心里其实早有答案，或者问题还不够具体，把问题想清楚再掷一次吧。"
        case .yinjiao:
            return "目前不太建议做这件事，或者时机还没到。先停下来多观察一下，别急着下决定。"
        case .lijiao:
            return "筊杯稳稳立住了！非常难得一见，通常代表这件事有特别需要留意的细节，静下心再想想。"
        }
    }
}

/// 传感器真实数据源（默认仅使用 AirPods）
enum SensorSource: String, CaseIterable, Codable, Identifiable, Sendable {
    case airPods
    case iphoneIMU

    var id: String { rawValue }

    var title: String {
        switch self {
        case .airPods: return "AirPods 姿态传感器"
        case .iphoneIMU: return "iPhone 本机陀螺仪"
        }
    }

    var badgeText: String {
        switch self {
        case .airPods: return "AirPods"
        case .iphoneIMU: return "iPhone 陀螺仪"
        }
    }
}

/// AirPods 哪一侧耳机正在上报姿态
enum EarbudSide: String, Codable, Equatable, Sendable {
    case left
    case right
    case unknown

    var displayName: String {
        switch self {
        case .left: return "左耳"
        case .right: return "右耳"
        case .unknown: return "主耳"
        }
    }
}

/// 「运动与健身」权限状态（AirPods 姿态数据所需）
enum MotionPermission: Equatable, Sendable {
    case notDetermined
    case granted
    /// 用户在本应用拒绝过，可在系统设置里为本应用重新开启
    case denied
    /// 系统级关闭（「隐私与安全性 → 运动与健身 → 健身记录」）或受限
    case restricted
}

/// 传感器连接与数据流状态（诚实反馈，绝不模拟伪造）
enum SensorStreamState: Equatable, Sendable {
    case unauthorized
    case unavailable
    case waitingForConnection
    case connectedPaused
    case streaming(EarbudSide)

    var isStreaming: Bool {
        if case .streaming = self { return true }
        return false
    }

    var shortStatus: String {
        switch self {
        case .unauthorized:
            return "未授权运动权限"
        case .unavailable:
            return "当前设备不支持"
        case .waitingForConnection:
            return "等待 AirPods 连接"
        case .connectedPaused:
            return "已连接 · 数据暂停"
        case .streaming(let side):
            return "实时同步 · \(side.displayName)"
        }
    }
}

/// 单帧实时传感器样本（已统一为 SIMD 数值）
struct MotionSample: Sendable {
    let timestamp: TimeInterval
    /// Core Motion 原始姿态四元数（xArbitraryZVertical 参考系）
    let attitudeQuaternion: simd_quatf
    /// 机体坐标系下的重力单位方向向量（指向地心，模长约 1G）
    let gravityBody: SIMD3<Float>
    /// 机体坐标系下去除重力后的线性加速度（单位 G）
    let userAcceleration: SIMD3<Float>
    /// 机体坐标系下的三轴角速度（单位 rad/s）
    let rotationRate: SIMD3<Float>
    /// 数据来源侧（左耳 / 右耳）
    let earbudSide: EarbudSide

    var linearAccelerationMagnitude: Float {
        simd_length(userAcceleration)
    }

    var angularSpeed: Float {
        simd_length(rotationRate)
    }
}

/// 已落定的单杯快照
struct CupLandingResult: Equatable, Sendable {
    let face: CupFace
    let finalQuaternion: simd_quatf
    let flatNormalY: Float
    let landedAt: Date
}

/// 掷筊完整状态机阶段
enum RitualPhase: Equatable, Sendable {
    case readyForFirst
    case firstInAir
    case firstSettling(progress: Double)
    case readyForSecond(first: CupLandingResult)
    case secondInAir(first: CupLandingResult)
    case secondSettling(first: CupLandingResult, progress: Double)
    case completed(first: CupLandingResult, second: CupLandingResult, outcome: DivinationOutcome)

    var cupIndexBeingThrown: Int? {
        switch self {
        case .readyForFirst, .firstInAir, .firstSettling:
            return 1
        case .readyForSecond, .secondInAir, .secondSettling:
            return 2
        case .completed:
            return nil
        }
    }

    var isAirborne: Bool {
        switch self {
        case .firstInAir, .secondInAir:
            return true
        default:
            return false
        }
    }

    var isSettling: Bool {
        switch self {
        case .firstSettling, .secondSettling:
            return true
        default:
            return false
        }
    }

    var firstResult: CupLandingResult? {
        switch self {
        case .readyForSecond(let first),
             .secondInAir(let first),
             .secondSettling(let first, _),
             .completed(let first, _, _):
            return first
        default:
            return nil
        }
    }

    var secondResult: CupLandingResult? {
        if case .completed(_, let second, _) = self {
            return second
        }
        return nil
    }

    var outcome: DivinationOutcome? {
        if case .completed(_, _, let outcome) = self {
            return outcome
        }
        return nil
    }
}

/// 单次完整掷筊历史记录
struct TossRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let date: Date
    let question: String
    let firstFace: CupFace
    let secondFace: CupFace
    let outcome: DivinationOutcome
    let sensorSource: SensorSource

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        question: String,
        firstFace: CupFace,
        secondFace: CupFace,
        outcome: DivinationOutcome,
        sensorSource: SensorSource
    ) {
        self.id = id
        self.date = date
        self.question = question
        self.firstFace = firstFace
        self.secondFace = secondFace
        self.outcome = outcome
        self.sensorSource = sensorSource
    }
}
