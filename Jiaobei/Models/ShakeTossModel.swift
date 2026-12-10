import Foundation
import simd

/// 「iPhone 晃一晃」模式的两只虚拟筊杯。
///
/// AirPods 模式里耳机本身就是被抛出去的那只杯，落定姿态天然随机；
/// 但手机模式里手机始终握在手中，停下后几乎总是屏幕朝上或朝向自己，
/// 若直接用手机自身姿态判定，结果就会永远是「平面」，只有把手机翻过去才出「凸面」。
///
/// 这里改为：手机的真实角速度与加速度驱动两只虚拟筊杯在空中翻转，
/// 和传统掷筊一样，一次晃动同时掷出两只杯。晃动停止后，
/// 每只杯按各自剩余转速再滚一小段并倒向最近的一面。
/// 结果完全由这次晃动的力度、节奏与时长决定，与手机停下时朝哪边无关。
///
/// 两只杯对同一次晃动的耦合方式不同（各轴权重、增益、跟随快慢），
/// 而翻转圈数对晃动细节非常敏感，所以两杯的落面几乎互不相关：
/// 每杯平面 / 凸面各约一半，聖筊约一半、笑筊与陰筊各约四分之一，立筊极少。
struct ShakeTossModel {
    /// 一只杯对手机运动的耦合方式
    struct Coupling: Equatable, Sendable {
        /// 角速度各轴权重：drive 取加权后的模长
        var angularAxisWeights: SIMD3<Float>
        /// 每 1 rad/s（加权后）手机角速度带给杯子的翻转角速度
        var spinPerAngularSpeed: Float
        /// 线性加速度各轴权重
        var accelerationAxisWeights: SIMD3<Float>
        /// 每 1G（加权后）线性加速度带给杯子的翻转角速度（rad/s）
        var spinPerAccelerationG: Float
        /// 杯子转速跟随手的力度起伏的时间常数（秒）
        var followTimeConstant: Float
        /// 偏航跟随手机绕 z 轴旋转的比例（仅影响观感）
        var yawPerRotationZ: Float
        /// 晃动停止后，这只杯比第一只晚多久开始倒下（秒），让两杯落地错开
        var settleDelay: TimeInterval

        static let primary = Coupling(
            angularAxisWeights: SIMD3(1, 1, 1),
            spinPerAngularSpeed: 2.4,
            accelerationAxisWeights: SIMD3(1, 1, 1),
            spinPerAccelerationG: 7.0,
            followTimeConstant: 0.06,
            yawPerRotationZ: 0.9,
            settleDelay: 0
        )

        static let companion = Coupling(
            angularAxisWeights: SIMD3(1.3, 0.65, 1.1),
            spinPerAngularSpeed: 3.1,
            accelerationAxisWeights: SIMD3(1.2, 0.7, 1.3),
            spinPerAccelerationG: 5.6,
            followTimeConstant: 0.09,
            yawPerRotationZ: -0.7,
            settleDelay: 0.09
        )
    }

    struct Tuning: Equatable, Sendable {
        /// 两只杯各自的耦合方式
        var couplings: [Coupling] = [.primary, .companion]
        /// 低于此角速度且低于加速度阈值视为手已停下
        var stillAngularSpeed: Float = 1.2
        var stillAccelerationG: Float = 0.22
        /// 连续静止多久判定晃动结束（秒）
        var stillConfirmDuration: TimeInterval = 0.08
        /// 停手后杯子凭惯性继续翻转的时间常数（秒）：剩余翻转角 = 转速 × 此值
        var coastTimeConstant: Float = 0.16
        /// 每只杯倒向最终一面的动画时长（秒）。
        /// 加上最晚一只杯的 settleDelay 须短于 ThrowDetector 的落定确认时长
        var settleDuration: TimeInterval = 0.24
        /// |cos| 小于此值时杯子侧立（立筊），约占 0.6%
        var standingBand: Float = 0.01

        static let `default` = Tuning()
    }

    enum Stage: Equatable, Sendable {
        case resting
        case spinning
        case settling
    }

    /// 一只虚拟杯的状态
    struct Cup: Equatable, Sendable {
        /// 绕杯身长轴的翻转角：0 = 平面朝上，π = 凸面朝上
        fileprivate(set) var flipAngle: Float = 0
        /// 绕竖直轴的偏航角（仅影响观感）
        fileprivate(set) var yawAngle: Float
        /// 晃动结束时就已确定的最终翻转角
        fileprivate(set) var targetFlipAngle: Float = 0
        fileprivate(set) var targetYawAngle: Float
        fileprivate var flipVelocity: Float = 0
        fileprivate var yawVelocity: Float = 0
        fileprivate var settleFromAngle: Float = 0
        fileprivate var settleFromYaw: Float = 0
        fileprivate var hasTouchedDown = true

        fileprivate init(restingYaw: Float) {
            yawAngle = restingYaw
            targetYawAngle = restingYaw
        }

        /// 当前画面中的杯子姿态（SceneKit 世界坐标，模型平面法向为 +Y）
        var displayQuaternion: simd_quatf {
            ShakeTossModel.quaternion(flip: flipAngle, yaw: yawAngle)
        }

        fileprivate var targetQuaternion: simd_quatf {
            ShakeTossModel.quaternion(flip: targetFlipAngle, yaw: targetYawAngle)
        }
    }

    static let cupCount = 2

    var tuning: Tuning

    private(set) var cups: [Cup]
    private(set) var stage: Stage = .resting
    /// 自上次定卦以来是否真的晃过一次（没晃就不能手动定卦，避免直接沿用上一卦的结果）
    private(set) var hasUnconsumedToss = false

    private var lastTimestamp: TimeInterval?
    private var stillSince: TimeInterval?
    private var settleStart: TimeInterval = 0

    /// 静止时两杯的偏航角略有不同，看起来像随手放下的一对
    private static let restingYaws: [Float] = [0, 0.34]

    init(tuning: Tuning = .default) {
        self.tuning = tuning
        self.cups = Self.restingYaws.map { Cup(restingYaw: $0) }
    }

    /// 当前画面中第 `index` 只杯的姿态
    func displayQuaternion(cup index: Int) -> simd_quatf {
        cups[index].displayQuaternion
    }

    /// 交给落定状态机的姿态：一旦晃动结束就是已确定的那一面，
    /// 不会因为倒下动画的中间帧而被误判为立筊。
    func resolvedQuaternion(cup index: Int) -> simd_quatf {
        stage == .spinning ? cups[index].displayQuaternion : cups[index].targetQuaternion
    }

    func resolvedFlatNormalY(cup index: Int) -> Float {
        OrientationMath.flatNormalWorldY(sceneQuaternion: resolvedQuaternion(cup: index))
    }

    func resolvedFace(cup index: Int) -> CupFace {
        OrientationMath.classifyFace(flatNormalY: resolvedFlatNormalY(cup: index))
    }

    /// 重新开一卦时把两只杯摆回平面朝上
    mutating func reset() {
        cups = Self.restingYaws.map { Cup(restingYaw: $0) }
        stage = .resting
        stillSince = nil
        lastTimestamp = nil
        hasUnconsumedToss = false
    }

    /// 这一卦已被定下，下一卦必须重新晃
    mutating func consumeToss() {
        hasUnconsumedToss = false
    }

    /// 喂入一帧手机传感器数据（只用角速度与线性加速度，与手机朝向无关）。
    /// 返回这一帧刚好倒下贴地的杯子序号，用于播放落地声。
    @discardableResult
    mutating func step(sample: MotionSample) -> [Int] {
        let dt: Float
        if let last = lastTimestamp {
            dt = Float(max(0.0, min(0.1, sample.timestamp - last)))
        } else {
            dt = 0
        }
        lastTimestamp = sample.timestamp

        let isMoving =
            sample.angularSpeed >= tuning.stillAngularSpeed ||
            sample.linearAccelerationMagnitude >= tuning.stillAccelerationG

        if isMoving {
            stillSince = nil
            if stage != .spinning {
                // 杯子已倒下或正在倒下时再次晃动：从当前画面姿态接着翻
                stage = .spinning
                hasUnconsumedToss = true
                for i in cups.indices {
                    cups[i].flipVelocity = 0
                    cups[i].yawVelocity = 0
                    cups[i].hasTouchedDown = false
                }
            }
            for i in cups.indices {
                spin(cup: i, sample: sample, dt: dt)
            }
            return []
        }

        switch stage {
        case .resting:
            return []
        case .spinning:
            // 手刚放缓：杯子靠惯性继续转
            let decay = dt > 0 ? exp(-dt / tuning.coastTimeConstant) : 1
            for i in cups.indices {
                cups[i].flipAngle += cups[i].flipVelocity * dt
                cups[i].yawAngle += cups[i].yawVelocity * dt
                cups[i].flipVelocity *= decay
                cups[i].yawVelocity *= decay
                wrapAngles(cup: i)
            }
            if stillSince == nil { stillSince = sample.timestamp }
            if sample.timestamp - (stillSince ?? sample.timestamp) >= tuning.stillConfirmDuration {
                beginSettling(at: sample.timestamp)
            }
            return []
        case .settling:
            var touchedDown: [Int] = []
            for i in cups.indices {
                if advanceSettling(cup: i, now: sample.timestamp) {
                    touchedDown.append(i)
                }
            }
            if cups.allSatisfy(\.hasTouchedDown) {
                stage = .resting
            }
            return touchedDown
        }
    }

    /// 由停手瞬间的翻转角与剩余转速，确定杯子最终倒向哪一面
    static func landingFlipAngle(currentAngle: Float, velocity: Float, tuning: Tuning) -> Float {
        let projected = currentAngle + velocity * tuning.coastTimeConstant
        let cosine = cos(projected)
        let twoPi = 2 * Float.pi
        if abs(cosine) < tuning.standingBand {
            // 立筊：停在最近的 ±π/2
            return (projected / Float.pi - 0.5).rounded() * Float.pi + Float.pi / 2
        }
        if cosine > 0 {
            return (projected / twoPi).rounded() * twoPi
        }
        return ((projected - Float.pi) / twoPi).rounded() * twoPi + Float.pi
    }

    private func coupling(for index: Int) -> Coupling {
        tuning.couplings.indices.contains(index) ? tuning.couplings[index] : .primary
    }

    private mutating func spin(cup i: Int, sample: MotionSample, dt: Float) {
        let c = coupling(for: i)
        let angular = simd_length(sample.rotationRate * c.angularAxisWeights)
        let accel = simd_length(sample.userAcceleration * c.accelerationAxisWeights)
        let drive = angular * c.spinPerAngularSpeed + accel * c.spinPerAccelerationG
        let follow = dt > 0 ? 1 - exp(-dt / c.followTimeConstant) : 1
        cups[i].flipVelocity += (drive - cups[i].flipVelocity) * follow
        let yawDrive = sample.rotationRate.z * c.yawPerRotationZ
        cups[i].yawVelocity += (yawDrive - cups[i].yawVelocity) * follow
        cups[i].flipAngle += cups[i].flipVelocity * dt
        cups[i].yawAngle += cups[i].yawVelocity * dt
        wrapAngles(cup: i)
    }

    private mutating func beginSettling(at timestamp: TimeInterval) {
        for i in cups.indices {
            cups[i].targetFlipAngle = Self.landingFlipAngle(
                currentAngle: cups[i].flipAngle,
                velocity: cups[i].flipVelocity,
                tuning: tuning
            )
            cups[i].targetYawAngle = cups[i].yawAngle + cups[i].yawVelocity * tuning.coastTimeConstant
            cups[i].settleFromAngle = cups[i].flipAngle
            cups[i].settleFromYaw = cups[i].yawAngle
        }
        settleStart = timestamp
        stage = .settling
    }

    /// 推进一只杯的倒下动画；返回这一帧是否刚好贴地
    private mutating func advanceSettling(cup i: Int, now: TimeInterval) -> Bool {
        guard !cups[i].hasTouchedDown else { return false }
        let start = settleStart + coupling(for: i).settleDelay
        if now < start {
            // 还没轮到这只杯倒下：继续凭惯性慢慢转，倒下时从这里接上
            return false
        }
        let progress = Float(min(1, max(0, (now - start) / tuning.settleDuration)))
        // 强 ease-out：先快后稳地倒下
        let eased = 1 - pow(1 - progress, 3)
        let cup = cups[i]
        cups[i].flipAngle = cup.settleFromAngle + (cup.targetFlipAngle - cup.settleFromAngle) * eased
        cups[i].yawAngle = cup.settleFromYaw + (cup.targetYawAngle - cup.settleFromYaw) * eased
        guard progress >= 1 else { return false }
        cups[i].flipAngle = cup.targetFlipAngle
        cups[i].yawAngle = cup.targetYawAngle
        cups[i].flipVelocity = 0
        cups[i].yawVelocity = 0
        cups[i].hasTouchedDown = true
        return true
    }

    private mutating func wrapAngles(cup i: Int) {
        let twoPi = 2 * Float.pi
        // 只在整圈处回绕，保持连续，不影响朝向
        if abs(cups[i].flipAngle) > twoPi * 8 {
            let turns = (cups[i].flipAngle / twoPi).rounded(.towardZero)
            cups[i].flipAngle -= turns * twoPi
        }
        if abs(cups[i].yawAngle) > twoPi * 8 {
            let turns = (cups[i].yawAngle / twoPi).rounded(.towardZero)
            cups[i].yawAngle -= turns * twoPi
        }
    }

    static func quaternion(flip: Float, yaw: Float) -> simd_quatf {
        simd_normalize(
            simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) *
            simd_quatf(angle: flip, axis: SIMD3<Float>(1, 0, 0))
        )
    }
}
