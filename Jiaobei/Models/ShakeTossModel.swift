import Foundation
import simd

/// 「iPhone 晃一晃」模式的虚拟筊杯。
///
/// AirPods 模式里耳机本身就是被抛出去的那只杯，落定姿态天然随机；
/// 但手机模式里手机始终握在手中，停下后几乎总是屏幕朝上或朝向自己，
/// 若直接用手机自身姿态判定，结果就会永远是「平面」，只有把手机翻过去才出「凸面」。
///
/// 这里改为：手机的真实角速度与加速度驱动一只虚拟筊杯在空中翻转，
/// 晃动停止后，杯子按剩余转速再滚一小段并倒向最近的一面。
/// 结果完全由这次晃动的力度、节奏与时长决定，与手机停下时朝哪边无关；
/// 翻转圈数对晃动细节非常敏感，因此平面 / 凸面各约一半，立筊极少。
struct ShakeTossModel {
    struct Tuning: Equatable, Sendable {
        /// 每 1 rad/s 手机角速度带给杯子的翻转角速度
        var spinPerAngularSpeed: Float = 2.4
        /// 每 1G 线性加速度带给杯子的翻转角速度（rad/s）
        var spinPerAccelerationG: Float = 7.0
        /// 低于此角速度且低于加速度阈值视为手已停下
        var stillAngularSpeed: Float = 1.2
        var stillAccelerationG: Float = 0.22
        /// 连续静止多久判定晃动结束（秒）
        var stillConfirmDuration: TimeInterval = 0.08
        /// 停手后杯子凭惯性继续翻转的时间常数（秒）：剩余翻转角 = 转速 × 此值
        var coastTimeConstant: Float = 0.16
        /// 倒向最终一面的动画时长（秒），须短于 ThrowDetector 的落定确认时长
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

    var tuning: Tuning

    /// 绕杯身长轴的翻转角：0 = 平面朝上，π = 凸面朝上
    private(set) var flipAngle: Float = 0
    /// 绕竖直轴的偏航角（仅影响观感）
    private(set) var yawAngle: Float = 0
    private(set) var stage: Stage = .resting
    /// 晃动结束时就已确定的最终翻转角
    private(set) var targetFlipAngle: Float = 0
    /// 自上次定杯以来是否真的晃过一次（没晃就不能手动定杯，避免直接沿用上一杯的结果）
    private(set) var hasUnconsumedToss = false

    private var flipVelocity: Float = 0
    private var yawVelocity: Float = 0
    private var lastTimestamp: TimeInterval?
    private var stillSince: TimeInterval?
    private var settleStart: TimeInterval = 0
    private var settleFromAngle: Float = 0
    private var settleFromYaw: Float = 0
    private var targetYawAngle: Float = 0

    init(tuning: Tuning = .default) {
        self.tuning = tuning
    }

    /// 当前画面中的杯子姿态（SceneKit 世界坐标，模型平面法向为 +Y）
    var displayQuaternion: simd_quatf {
        Self.quaternion(flip: flipAngle, yaw: yawAngle)
    }

    /// 交给落定状态机的姿态：一旦晃动结束就是已确定的那一面，
    /// 不会因为倒下动画的中间帧而被误判为立筊。
    var resolvedQuaternion: simd_quatf {
        switch stage {
        case .spinning:
            return displayQuaternion
        case .settling, .resting:
            return Self.quaternion(flip: targetFlipAngle, yaw: targetYawAngle)
        }
    }

    var resolvedFlatNormalY: Float {
        OrientationMath.flatNormalWorldY(sceneQuaternion: resolvedQuaternion)
    }

    var resolvedFace: CupFace {
        OrientationMath.classifyFace(flatNormalY: resolvedFlatNormalY)
    }

    /// 重新开一卦时把杯子摆回平面朝上
    mutating func reset() {
        flipAngle = 0
        yawAngle = 0
        targetFlipAngle = 0
        targetYawAngle = 0
        flipVelocity = 0
        yawVelocity = 0
        stage = .resting
        stillSince = nil
        lastTimestamp = nil
        hasUnconsumedToss = false
    }

    /// 这一杯已被定下，下一杯必须重新晃
    mutating func consumeToss() {
        hasUnconsumedToss = false
    }

    /// 喂入一帧手机传感器数据（只用角速度与线性加速度的大小，与手机朝向无关）
    mutating func step(sample: MotionSample) {
        let dt: Float
        if let last = lastTimestamp {
            dt = Float(max(0.0, min(0.1, sample.timestamp - last)))
        } else {
            dt = 0
        }
        lastTimestamp = sample.timestamp

        let angular = sample.angularSpeed
        let accel = sample.linearAccelerationMagnitude
        let isMoving = angular >= tuning.stillAngularSpeed || accel >= tuning.stillAccelerationG

        if isMoving {
            stillSince = nil
            if stage != .spinning {
                // 杯子已倒下或正在倒下时再次晃动：从当前画面姿态接着翻
                stage = .spinning
                flipVelocity = 0
                yawVelocity = 0
                hasUnconsumedToss = true
            }
            let drive = angular * tuning.spinPerAngularSpeed + accel * tuning.spinPerAccelerationG
            // 约 60ms 跟随，杯子转速随手的力度起伏
            let follow = dt > 0 ? 1 - exp(-dt / 0.06) : 1
            flipVelocity += (drive - flipVelocity) * follow
            // 偏航方向取手机绕竖直方向的旋转趋势，幅度较小，只为观感自然
            let yawDrive = sample.rotationRate.z * 0.9
            yawVelocity += (yawDrive - yawVelocity) * follow
            flipAngle += flipVelocity * dt
            yawAngle += yawVelocity * dt
            wrapAngles()
            return
        }

        switch stage {
        case .resting:
            return
        case .spinning:
            // 手刚放缓：杯子靠惯性继续转
            flipAngle += flipVelocity * dt
            yawAngle += yawVelocity * dt
            let decay = dt > 0 ? exp(-dt / tuning.coastTimeConstant) : 1
            flipVelocity *= decay
            yawVelocity *= decay
            if stillSince == nil { stillSince = sample.timestamp }
            if sample.timestamp - (stillSince ?? sample.timestamp) >= tuning.stillConfirmDuration {
                beginSettling(at: sample.timestamp)
            }
            wrapAngles()
        case .settling:
            let progress = Float(min(1, max(0, (sample.timestamp - settleStart) / tuning.settleDuration)))
            // 强 ease-out：先快后稳地倒下
            let eased = 1 - pow(1 - progress, 3)
            flipAngle = settleFromAngle + (targetFlipAngle - settleFromAngle) * eased
            yawAngle = settleFromYaw + (targetYawAngle - settleFromYaw) * eased
            if progress >= 1 {
                stage = .resting
                flipAngle = targetFlipAngle
                yawAngle = targetYawAngle
                flipVelocity = 0
                yawVelocity = 0
            }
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

    private mutating func beginSettling(at timestamp: TimeInterval) {
        targetFlipAngle = Self.landingFlipAngle(currentAngle: flipAngle, velocity: flipVelocity, tuning: tuning)
        targetYawAngle = yawAngle + yawVelocity * tuning.coastTimeConstant
        settleFromAngle = flipAngle
        settleFromYaw = yawAngle
        settleStart = timestamp
        stage = .settling
    }

    private mutating func wrapAngles() {
        let twoPi = 2 * Float.pi
        // 只在整圈处回绕，保持连续，不影响朝向
        if abs(flipAngle) > twoPi * 8 {
            let turns = (flipAngle / twoPi).rounded(.towardZero)
            flipAngle -= turns * twoPi
        }
        if abs(yawAngle) > twoPi * 8 {
            let turns = (yawAngle / twoPi).rounded(.towardZero)
            yawAngle -= turns * twoPi
        }
    }

    static func quaternion(flip: Float, yaw: Float) -> simd_quatf {
        simd_normalize(
            simd_quatf(angle: yaw, axis: SIMD3<Float>(0, 1, 0)) *
            simd_quatf(angle: flip, axis: SIMD3<Float>(1, 0, 0))
        )
    }
}
