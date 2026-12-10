import Foundation
import simd

/// 掷筊灵敏度配置（适配枕头轻抛与桌面稳健落定）
struct ThrowSensitivity: Codable, Equatable, Sendable {
    /// 触发「空中抛掷」的线性加速度阈值（G）
    var launchAccelerationG: Float
    /// 触发「空中抛掷」的角速度阈值（rad/s）
    var launchAngularSpeed: Float
    /// 自由落体总加速度判定阈值（|g + a| < 此值即视为失重抛起）
    var freeFallTotalG: Float
    /// 判定落定静止时的最大平滑帧间加速度变化（G，抗 AirPods 撞击后重力估计直流偏置）
    var settleAccelDeltaG: Float
    /// 判定落定静止时的最大平滑角速度（rad/s）
    var settleAngularSpeed: Float
    /// 落定阶段允许恢复为「翻滚中」的迟滞角速度阈值（rad/s，防止微抖反复重置）
    var resumeAirborneAngularSpeed: Float
    /// 落定阶段允许恢复为「翻滚中」的迟滞加速度变化阈值（G）
    var resumeAirborneAccelDeltaG: Float
    /// 判定处于支撑面（非失重自由落体）的最小合加速度（G）
    var minSupportedTotalG: Float
    /// 最短翻滚时长（秒），防止刚出手就误判落定
    var minAirborneDuration: TimeInterval
    /// 连续静止多久才正式锁定结果（秒）
    var settleHoldDuration: TimeInterval

    /// 默认配置：专为「轻抛到枕头/床面」与真实 AirPods 传感器噪声优化
    static let pillowFriendly = ThrowSensitivity(
        launchAccelerationG: 1.05,
        launchAngularSpeed: 4.2,
        freeFallTotalG: 0.55,
        settleAccelDeltaG: 0.18,
        settleAngularSpeed: 0.65,
        resumeAirborneAngularSpeed: 1.45,
        resumeAirborneAccelDeltaG: 0.42,
        minSupportedTotalG: 0.72,
        minAirborneDuration: 0.20,
        settleHoldDuration: 0.42
    )

    /// 较稳健配置：降低手持走动误触发，需要明显抛掷
    static let firmThrow = ThrowSensitivity(
        launchAccelerationG: 1.65,
        launchAngularSpeed: 6.0,
        freeFallTotalG: 0.45,
        settleAccelDeltaG: 0.16,
        settleAngularSpeed: 0.55,
        resumeAirborneAngularSpeed: 1.35,
        resumeAirborneAccelDeltaG: 0.38,
        minSupportedTotalG: 0.72,
        minAirborneDuration: 0.26,
        settleHoldDuration: 0.48
    )
}

/// 抛掷状态机发出的离散反馈事件（驱动音效与触感）
enum ThrowDetectorEvent: Equatable, Sendable {
    case launched(cupIndex: Int)
    case impactDetected(intensity: Float)
    case cupLanded(cupIndex: Int, result: CupLandingResult)
    case divinationCompleted(outcome: DivinationOutcome)
}

/// 单耳连抛两次状态机（纯逻辑，抗 AirPods 撞击后重力估计滞后，完全可测）
final class ThrowDetector {
    private(set) var phase: RitualPhase = .readyForFirst
    var sensitivity: ThrowSensitivity

    private var airborneStartTime: TimeInterval?
    private var settleStartTime: TimeInterval?
    private var lastImpactTime: TimeInterval = -10
    private var peakMotionSeenInAir: Bool = false

    // 帧间差分与平滑滤波状态（消除 AirPods 撞击后 userAcceleration 直流偏置及单帧毛刺）
    private var prevTimestamp: TimeInterval?
    private var prevUserAccel: SIMD3<Float>?
    private var prevAttitude: simd_quatf?
    private var smoothedAngularSpeed: Float = 0
    private var smoothedAttitudeRate: Float = 0
    private var smoothedAccelDelta: Float = 0

    /// 静止待抛时 userAcceleration 的直流基线。
    /// 杯子翻面落定后 Core Motion 的重力估计要几秒才追上真实方向，期间静止的耳机也会报告
    /// 2·sin(滞后角/2)、可超过 1G 的 userAcceleration。待抛状态的线加速度触发要扣掉这个基线，
    /// 否则偏置本身就会被当成下一次抛掷，第二杯原地「落定」成同一面。
    private var restAccelBaseline: SIMD3<Float>?

    init(sensitivity: ThrowSensitivity = .pillowFriendly) {
        self.sensitivity = sensitivity
    }

    /// 重置为新的一卦
    func reset() {
        phase = .readyForFirst
        clearAirborneTracking()
        clearFilterHistory()
    }

    /// 重抛当前杯（例如用户还没准备好不小心晃了一下）
    func retryCurrentCup() {
        clearAirborneTracking()
        switch phase {
        case .readyForFirst, .firstInAir, .firstSettling:
            phase = .readyForFirst
        case .readyForSecond(let first), .secondInAir(let first), .secondSettling(let first, _):
            phase = .readyForSecond(first: first)
        case .completed:
            phase = .readyForFirst
        }
    }

    /// 手动锁定当前朝向（兜底方案：若轻放枕头未达抛掷加速度阈值，也可手动定杯）
    @discardableResult
    func lockCurrentOrientation(
        sceneQuaternion: simd_quatf,
        flatNormalY: Float,
        now: Date = Date()
    ) -> [ThrowDetectorEvent] {
        let face = OrientationMath.classifyFace(flatNormalY: flatNormalY)
        let result = CupLandingResult(
            face: face,
            finalQuaternion: sceneQuaternion,
            flatNormalY: flatNormalY,
            landedAt: now
        )
        clearAirborneTracking()

        switch phase {
        case .readyForFirst, .firstInAir, .firstSettling:
            phase = .readyForSecond(first: result)
            return [.cupLanded(cupIndex: 1, result: result)]
        case .readyForSecond(let first), .secondInAir(let first), .secondSettling(let first, _):
            let outcome = DivinationOutcome.evaluate(first: first.face, second: result.face)
            phase = .completed(first: first, second: result, outcome: outcome)
            return [
                .cupLanded(cupIndex: 2, result: result),
                .divinationCompleted(outcome: outcome)
            ]
        case .completed:
            return []
        }
    }

    /// 喂入一帧实时传感器样本与对应的 SceneKit 姿态四元数，返回触发的事件列表
    @discardableResult
    func process(
        sample: MotionSample,
        sceneQuaternion: simd_quatf,
        flatNormalY: Float,
        now: Date = Date()
    ) -> [ThrowDetectorEvent] {
        var events: [ThrowDetectorEvent] = []
        let linAcc = sample.linearAccelerationMagnitude
        let angSpd = sample.angularSpeed
        let totalAcc = simd_length(sample.gravityBody + sample.userAcceleration)

        // 计算帧间真实角速率与加速度变化量（不受 AirPods 撞击后重力估计直流偏置影响）
        let rawAccelDelta: Float
        let rawAttitudeRate: Float
        let dt: Float
        if let prevT = prevTimestamp, let prevA = prevUserAccel, let prevQ = prevAttitude {
            let deltaT = max(0.005, min(0.25, sample.timestamp - prevT))
            dt = Float(deltaT)
            rawAccelDelta = simd_length(sample.userAcceleration - prevA)
            let dotQ = min(1.0, abs(simd_dot(prevQ.vector, sample.attitudeQuaternion.vector)))
            let angleRad = 2.0 * acos(dotQ)
            rawAttitudeRate = angleRad / dt
        } else {
            dt = 0.04
            rawAccelDelta = 0
            rawAttitudeRate = angSpd
        }
        prevTimestamp = sample.timestamp
        prevUserAccel = sample.userAcceleration
        prevAttitude = sample.attitudeQuaternion

        // 80ms 时间常数的一阶低通滤波，滤掉单帧 MEMS 噪声毛刺
        let alpha = 1.0 - exp(-dt / 0.08)
        smoothedAngularSpeed += (angSpd - smoothedAngularSpeed) * alpha
        smoothedAttitudeRate += (rawAttitudeRate - smoothedAttitudeRate) * alpha
        smoothedAccelDelta += (rawAccelDelta - smoothedAccelDelta) * alpha

        // 支撑面静止判定：受重力支撑（非失重自由落体）+ 无旋转翻滚 + 无弹跳冲击
        let isSupported = totalAcc >= sensitivity.minSupportedTotalG
        let isStillForEnter =
            isSupported &&
            smoothedAngularSpeed <= sensitivity.settleAngularSpeed &&
            smoothedAttitudeRate <= sensitivity.settleAngularSpeed &&
            smoothedAccelDelta <= sensitivity.settleAccelDeltaG

        // 待抛时只在静止帧上学习基线（300ms 时间常数跟随重力估计收敛），一动就冻结
        let isAwaitingThrow: Bool
        switch phase {
        case .readyForFirst, .readyForSecond: isAwaitingThrow = true
        default: isAwaitingThrow = false
        }
        if isAwaitingThrow && isStillForEnter {
            if let baseline = restAccelBaseline {
                let beta = 1.0 - exp(-dt / 0.3)
                restAccelBaseline = baseline + (sample.userAcceleration - baseline) * beta
            } else {
                restAccelBaseline = sample.userAcceleration
            }
        }
        let launchLinAcc = isAwaitingThrow
            ? simd_length(sample.userAcceleration - (restAccelBaseline ?? .zero))
            : linAcc

        let isLaunchTriggered =
            launchLinAcc >= sensitivity.launchAccelerationG ||
            angSpd >= sensitivity.launchAngularSpeed ||
            totalAcc <= sensitivity.freeFallTotalG

        // 迟滞退出判定：落定倒计时期间仅在真正再次翻滚/明显弹跳时才退回翻滚中
        let hasRenewedMotion =
            totalAcc <= sensitivity.freeFallTotalG ||
            smoothedAngularSpeed > sensitivity.resumeAirborneAngularSpeed ||
            smoothedAttitudeRate > sensitivity.resumeAirborneAngularSpeed ||
            smoothedAccelDelta > sensitivity.resumeAirborneAccelDeltaG ||
            angSpd > sensitivity.resumeAirborneAngularSpeed * 1.4

        switch phase {
        case .readyForFirst:
            if isLaunchTriggered {
                airborneStartTime = sample.timestamp
                settleStartTime = nil
                peakMotionSeenInAir = true
                smoothedAngularSpeed = max(smoothedAngularSpeed, angSpd)
                phase = .firstInAir
                events.append(.launched(cupIndex: 1))
            }

        case .firstInAir:
            detectImpactIfNeeded(linAcc: linAcc, accelDelta: rawAccelDelta, timestamp: sample.timestamp, events: &events)
            let elapsed = sample.timestamp - (airborneStartTime ?? sample.timestamp)
            if elapsed >= sensitivity.minAirborneDuration && isStillForEnter && peakMotionSeenInAir {
                settleStartTime = sample.timestamp
                phase = .firstSettling(progress: 0)
            }

        case .firstSettling:
            if hasRenewedMotion {
                detectImpactIfNeeded(linAcc: linAcc, accelDelta: rawAccelDelta, timestamp: sample.timestamp, events: &events)
                settleStartTime = nil
                phase = .firstInAir
            } else {
                let held = sample.timestamp - (settleStartTime ?? sample.timestamp)
                let progress = min(1.0, max(0.0, held / sensitivity.settleHoldDuration))
                if held >= sensitivity.settleHoldDuration {
                    let face = OrientationMath.classifyFace(flatNormalY: flatNormalY)
                    let result = CupLandingResult(
                        face: face,
                        finalQuaternion: sceneQuaternion,
                        flatNormalY: flatNormalY,
                        landedAt: now
                    )
                    clearAirborneTracking()
                    restAccelBaseline = sample.userAcceleration
                    phase = .readyForSecond(first: result)
                    events.append(.cupLanded(cupIndex: 1, result: result))
                } else {
                    phase = .firstSettling(progress: progress)
                }
            }

        case .readyForSecond(let first):
            if isLaunchTriggered {
                airborneStartTime = sample.timestamp
                settleStartTime = nil
                peakMotionSeenInAir = true
                smoothedAngularSpeed = max(smoothedAngularSpeed, angSpd)
                phase = .secondInAir(first: first)
                events.append(.launched(cupIndex: 2))
            }

        case .secondInAir(let first):
            detectImpactIfNeeded(linAcc: linAcc, accelDelta: rawAccelDelta, timestamp: sample.timestamp, events: &events)
            let elapsed = sample.timestamp - (airborneStartTime ?? sample.timestamp)
            if elapsed >= sensitivity.minAirborneDuration && isStillForEnter && peakMotionSeenInAir {
                settleStartTime = sample.timestamp
                phase = .secondSettling(first: first, progress: 0)
            }

        case .secondSettling(let first, _):
            if hasRenewedMotion {
                detectImpactIfNeeded(linAcc: linAcc, accelDelta: rawAccelDelta, timestamp: sample.timestamp, events: &events)
                settleStartTime = nil
                phase = .secondInAir(first: first)
            } else {
                let held = sample.timestamp - (settleStartTime ?? sample.timestamp)
                let progress = min(1.0, max(0.0, held / sensitivity.settleHoldDuration))
                if held >= sensitivity.settleHoldDuration {
                    let face = OrientationMath.classifyFace(flatNormalY: flatNormalY)
                    let result = CupLandingResult(
                        face: face,
                        finalQuaternion: sceneQuaternion,
                        flatNormalY: flatNormalY,
                        landedAt: now
                    )
                    let outcome = DivinationOutcome.evaluate(first: first.face, second: result.face)
                    clearAirborneTracking()
                    phase = .completed(first: first, second: result, outcome: outcome)
                    events.append(.cupLanded(cupIndex: 2, result: result))
                    events.append(.divinationCompleted(outcome: outcome))
                } else {
                    phase = .secondSettling(first: first, progress: progress)
                }
            }

        case .completed:
            break
        }

        return events
    }

    private func clearAirborneTracking() {
        airborneStartTime = nil
        settleStartTime = nil
        lastImpactTime = -10
        peakMotionSeenInAir = false
    }

    private func clearFilterHistory() {
        restAccelBaseline = nil
        prevTimestamp = nil
        prevUserAccel = nil
        prevAttitude = nil
        smoothedAngularSpeed = 0
        smoothedAttitudeRate = 0
        smoothedAccelDelta = 0
    }

    private func detectImpactIfNeeded(
        linAcc: Float,
        accelDelta: Float,
        timestamp: TimeInterval,
        events: inout [ThrowDetectorEvent]
    ) {
        let elapsedSinceLaunch = timestamp - (airborneStartTime ?? timestamp)
        let peakShock = max(linAcc, accelDelta * 1.15)
        if elapsedSinceLaunch > 0.14 && peakShock > 0.85 && (timestamp - lastImpactTime) > 0.16 {
            lastImpactTime = timestamp
            let normalized = min(1.0, max(0.2, (peakShock - 0.85) / 2.2))
            events.append(.impactDetected(intensity: normalized))
        }
    }
}
