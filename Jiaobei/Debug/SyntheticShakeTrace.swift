#if targetEnvironment(simulator)
import Foundation
import simd

/// 模拟器 / 单元测试专用：生成「手持 iPhone 晃一晃再停下」的合成 Core Motion 轨迹。
/// 结构仿照真机 CMDeviceMotion：姿态四元数由角速度积分得到，重力向量随姿态变化，
/// 停下后手机回到手里（屏幕朝上或朝向自己），与用户真实手势一致。
/// 用确定性随机种子，前后两版对比时喂入的是同一组手势。
enum SyntheticShakeTrace {
    struct Gesture {
        /// 停下后手机相对水平面的俯仰角（0 = 屏幕朝天平放，~1.0 = 竖着拿朝向自己）
        var holdPitch: Float
        var shakeDuration: TimeInterval
        var shakeFrequencyHz: Float
        var peakAngularSpeed: Float
        var peakAccelerationG: Float
        var axisMix: Float
    }

    /// 线性同余随机源（跨平台、跨版本稳定）
    struct SeededGenerator: RandomNumberGenerator {
        private var state: UInt64
        init(seed: UInt64) { state = seed &* 0x9E3779B97F4A7C15 | 1 }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    static func randomGesture<G: RandomNumberGenerator>(using rng: inout G) -> Gesture {
        Gesture(
            holdPitch: Float.random(in: 0...1.05, using: &rng),
            shakeDuration: TimeInterval.random(in: 0.55...1.25, using: &rng),
            shakeFrequencyHz: Float.random(in: 2.6...4.6, using: &rng),
            peakAngularSpeed: Float.random(in: 5.0...11.0, using: &rng),
            peakAccelerationG: Float.random(in: 0.9...2.1, using: &rng),
            axisMix: Float.random(in: 0...1, using: &rng)
        )
    }

    /// 生成一次完整手势：静止 0.4s → 晃动 → 回到手中静止 1.3s，60Hz。
    static func samples<G: RandomNumberGenerator>(
        gesture: Gesture,
        startTime: TimeInterval,
        using rng: inout G
    ) -> [MotionSample] {
        let dt: Float = 1.0 / 60.0
        let idleBefore: Float = 0.4
        let shake = Float(gesture.shakeDuration)
        let restAfter: Float = 1.3
        let total = idleBefore + shake + restAfter

        // 手持姿态：绕机体 X 轴俯仰 holdPitch（屏幕始终朝上/朝向用户，这是晃动手机时最自然的拿法）
        let hold = simd_quatf(angle: gesture.holdPitch, axis: SIMD3<Float>(1, 0, 0))
        var attitude = hold
        let axis = simd_normalize(SIMD3<Float>(1 - gesture.axisMix, gesture.axisMix, 0.25))

        var out: [MotionSample] = []
        var t: Float = 0
        while t < total {
            var rotRate = SIMD3<Float>(repeating: 0)
            var userAcc = SIMD3<Float>(repeating: 0)
            let noise = { (scale: Float, r: inout G) -> SIMD3<Float> in
                SIMD3<Float>(
                    Float.random(in: -scale...scale, using: &r),
                    Float.random(in: -scale...scale, using: &r),
                    Float.random(in: -scale...scale, using: &r)
                )
            }

            if t >= idleBefore && t < idleBefore + shake {
                let local = t - idleBefore
                // 汉宁窗包络：晃动由弱到强再收住，积分后手机回到起始姿态附近
                let envelope = 0.5 - 0.5 * cos(2 * .pi * local / shake)
                let phase = 2 * .pi * gesture.shakeFrequencyHz * local
                rotRate = axis * (gesture.peakAngularSpeed * envelope * sin(phase))
                userAcc = SIMD3<Float>(0.35, 1.0, 0.55) * (gesture.peakAccelerationG * envelope * cos(phase))
                rotRate += noise(0.4, &rng)
                userAcc += noise(0.06, &rng)
            } else {
                rotRate = noise(0.02, &rng)
                userAcc = noise(0.008, &rng)
                // 停下后缓慢回到手持姿态（消除积分漂移）
                if t >= idleBefore + shake {
                    attitude = simd_slerp(attitude, hold, 0.12)
                }
            }

            let angle = simd_length(rotRate) * dt
            if angle > 1e-6 {
                attitude = simd_normalize(attitude * simd_quatf(angle: angle, axis: rotRate / simd_length(rotRate)))
            }
            // xArbitraryZVertical：参考系 +Z 向上，重力 (0,0,-1)，转到机体坐标
            let gravityBody = attitude.inverse.act(SIMD3<Float>(0, 0, -1))

            out.append(MotionSample(
                timestamp: startTime + TimeInterval(t),
                attitudeQuaternion: attitude,
                gravityBody: gravityBody,
                userAcceleration: userAcc,
                rotationRate: rotRate,
                earbudSide: .unknown
            ))
            t += dt
        }
        return out
    }
}
#endif
