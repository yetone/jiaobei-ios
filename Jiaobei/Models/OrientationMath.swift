import Foundation
import simd

/// 姿态校准配置：记录「平面朝上」时在传感器机体坐标系下的重力方向
struct CalibrationProfile: Codable, Equatable, Sendable {
    /// 平面朝上静置时，传感器机体坐标系下指向「正上方」的单位向量（即 -normalize(gravity)）
    var flatUpBodyAxis: SIMD3<Float>
    /// 是否由用户手动校准过
    var isUserCalibrated: Bool

    /// 默认校准：在常见 AirPods 侧躺姿态下，默认取机体 +X 轴作为平面法向（右耳）或通过手动校准精确适配任意型号
    static let defaultAirPods = CalibrationProfile(
        flatUpBodyAxis: SIMD3<Float>(1, 0, 0),
        isUserCalibrated: false
    )

    /// iPhone 屏幕朝上静置时，Core Motion 机体坐标中 +Z 垂直于屏幕向上
    static let defaultIPhone = CalibrationProfile(
        flatUpBodyAxis: SIMD3<Float>(0, 0, 1),
        isUserCalibrated: false
    )
}

/// Core Motion 坐标系 → SceneKit 世界坐标系转换与正反面判定数学工具
enum OrientationMath {
    /// Core Motion (xArbitraryZVertical: +Z 向上) → SceneKit (+Y 向上, +Z 朝向屏幕外)
    /// 绕 X 轴旋转 -90°：
    /// (1, 0, 0) -> (1, 0, 0)
    /// (0, 1, 0) -> (0, 0, -1)
    /// (0, 0, 1) -> (0, 1, 0)
    static let coreMotionToSceneKit = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))

    /// 3D 筊杯局部坐标系下「平面」法向固定为 +Y
    static let modelFlatNormal = SIMD3<Float>(0, 1, 0)

    /// 立筊判定阈值（|flatNormalY| < 0.12，即约 ±7° 接近垂直侧立）
    static let standingNormalThreshold: Float = 0.12

    /// 计算将单位向量 `from` 旋转至单位向量 `to` 的最短弧四元数
    static func shortestArcQuaternion(from rawFrom: SIMD3<Float>, to rawTo: SIMD3<Float>) -> simd_quatf {
        let fromLen = simd_length(rawFrom)
        let toLen = simd_length(rawTo)
        guard fromLen > 1e-6, toLen > 1e-6 else {
            return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }
        let f = rawFrom / fromLen
        let t = rawTo / toLen
        let dotVal = simd_clamp(simd_dot(f, t), -1.0, 1.0)

        if dotVal > 0.999999 {
            return simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }
        if dotVal < -0.999999 {
            // 180° 反向，任取一个与 f 正交的轴
            let reference = abs(f.x) < 0.9 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 0, 1)
            let ortho = simd_normalize(simd_cross(f, reference))
            return simd_quatf(angle: .pi, axis: ortho)
        }
        let crossAxis = simd_cross(f, t)
        let q = simd_quatf(ix: crossAxis.x, iy: crossAxis.y, iz: crossAxis.z, r: 1.0 + dotVal)
        return simd_normalize(q)
    }

    /// 由机体当前重力向量推导「平面朝上」的校准配置
    static func calibratedProfile(fromFlatUpGravity gravityBody: SIMD3<Float>) -> CalibrationProfile {
        let len = simd_length(gravityBody)
        guard len > 1e-4 else { return .defaultAirPods }
        let upAxis = -gravityBody / len
        return CalibrationProfile(flatUpBodyAxis: upAxis, isUserCalibrated: true)
    }

    /// 将单帧 Core Motion 姿态转换为 SceneKit 中 3D 红木筊杯的世界旋转四元数
    /// 保证：3D 模型平面法向 (+Y) 经此四元数变换后在世界 Y 轴上的投影
    ///      与机体实际重力投影 dot(flatUpBodyAxis, -gravity) 完全一致。
    static func sceneKitQuaternion(
        attitude: simd_quatf,
        calibration: CalibrationProfile,
        yawZeroOffset: Float = 0
    ) -> simd_quatf {
        let modelToBody = shortestArcQuaternion(from: modelFlatNormal, to: calibration.flatUpBodyAxis)
        let yawQuat = simd_quatf(angle: yawZeroOffset, axis: SIMD3<Float>(0, 1, 0))
        let combined = yawQuat * coreMotionToSceneKit * attitude * modelToBody
        return simd_normalize(combined)
    }

    /// 计算 3D 筊杯在 SceneKit 世界坐标系下，平面法向在竖直向上轴 (+Y) 的投影 [-1, 1]
    static func flatNormalWorldY(sceneQuaternion: simd_quatf) -> Float {
        let worldFlatNormal = sceneQuaternion.act(modelFlatNormal)
        return simd_clamp(worldFlatNormal.y, -1.0, 1.0)
    }

    /// 直接基于机体坐标系重力与校准轴计算平面法向竖直投影（与 sceneKitQuaternion 一致）
    static func flatNormalAlignment(gravityBody: SIMD3<Float>, calibration: CalibrationProfile) -> Float {
        let gLen = simd_length(gravityBody)
        let cLen = simd_length(calibration.flatUpBodyAxis)
        guard gLen > 1e-5, cLen > 1e-5 else { return 0 }
        let upBody = -gravityBody / gLen
        let calAxis = calibration.flatUpBodyAxis / cLen
        return simd_clamp(simd_dot(upBody, calAxis), -1.0, 1.0)
    }

    /// 由平面法向竖直投影判定单个筊杯朝向
    static func classifyFace(flatNormalY: Float, standingThreshold: Float = standingNormalThreshold) -> CupFace {
        if abs(flatNormalY) < standingThreshold {
            return .standing
        }
        return flatNormalY > 0 ? .flatUp : .convexUp
    }

    /// 提取便于 HUD 展示的 Pitch / Roll / Yaw（角度制）
    static func eulerDegrees(from q: simd_quatf) -> (pitch: Float, roll: Float, yaw: Float) {
        let n = simd_normalize(q)
        let x = n.imag.x
        let y = n.imag.y
        let z = n.imag.z
        let w = n.real

        // YXZ / Tait-Bryan 提取（适配 SceneKit +Y 向上）
        let sinp = simd_clamp(2.0 * (w * x - y * z), -1.0, 1.0)
        let pitch = asin(sinp)

        let siny = 2.0 * (w * y + z * x)
        let cosy = 1.0 - 2.0 * (x * x + y * y)
        let yaw = atan2(siny, cosy)

        let sinr = 2.0 * (w * z + x * y)
        let cosr = 1.0 - 2.0 * (x * x + z * z)
        let roll = atan2(sinr, cosr)

        let rad2deg: Float = 180.0 / .pi
        return (pitch * rad2deg, roll * rad2deg, yaw * rad2deg)
    }

    /// 提取水平偏航角（用于一键回正视角，使月牙正对用户）
    static func extractYawRadians(from q: simd_quatf) -> Float {
        let forward = q.act(SIMD3<Float>(0, 0, 1))
        return atan2(forward.x, forward.z)
    }
}
