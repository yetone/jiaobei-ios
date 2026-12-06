import SceneKit
import XCTest
import simd
@testable import Jiaobei

final class OrientationMathTests: XCTestCase {
    func testCalibratedFlatUpAndFlippedConvexUp() {
        // 模拟某型号 AirPods 平放在枕头上时，机体坐标系下重力落在斜向轴 (-0.8, 0.3, -0.5196)
        let flatUpGravity = simd_normalize(SIMD3<Float>(-0.8, 0.3, -0.5196))
        let calibration = OrientationMath.calibratedProfile(fromFlatUpGravity: flatUpGravity)

        // 构造一个将机体 flatUpGravity 映到 Core Motion 世界重力 (0, 0, -1) 的姿态四元数
        let qFlat = OrientationMath.shortestArcQuaternion(
            from: flatUpGravity,
            to: SIMD3<Float>(0, 0, -1)
        )
        let scnFlat = OrientationMath.sceneKitQuaternion(attitude: qFlat, calibration: calibration)
        let flatY = OrientationMath.flatNormalWorldY(sceneQuaternion: scnFlat)

        XCTAssertEqual(flatY, 1.0, accuracy: 1e-4)
        XCTAssertEqual(OrientationMath.classifyFace(flatNormalY: flatY), .flatUp)

        // 绕水平世界 X 轴翻转 180°（凸面朝上）
        let flip180 = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        let qConvex = simd_normalize(flip180 * qFlat)
        let scnConvex = OrientationMath.sceneKitQuaternion(attitude: qConvex, calibration: calibration)
        let convexY = OrientationMath.flatNormalWorldY(sceneQuaternion: scnConvex)

        XCTAssertEqual(convexY, -1.0, accuracy: 1e-4)
        XCTAssertEqual(OrientationMath.classifyFace(flatNormalY: convexY), .convexUp)
    }

    func testVisualSceneQuaternionMatchesAnalyticalGravityProjection() {
        let cal = OrientationMath.calibratedProfile(fromFlatUpGravity: simd_normalize(SIMD3<Float>(0.2, -0.95, 0.24)))

        // 测试多个任意 3D 翻滚姿态，确保 3D 画面平面法向与机体解析投影严格一致
        let testAttitudes: [simd_quatf] = [
            simd_quatf(angle: 0.4, axis: simd_normalize(SIMD3<Float>(1, 2, 3))),
            simd_quatf(angle: 1.7, axis: simd_normalize(SIMD3<Float>(-2, 0.5, 1))),
            simd_quatf(angle: 2.8, axis: simd_normalize(SIMD3<Float>(0.3, -1, 0.7))),
            simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 1, 0))
        ]

        for attitude in testAttitudes {
            // Core Motion 世界重力为 (0, 0, -1)，映射回机体坐标系：g_body = q^-1 * (0, 0, -1)
            let gravityBody = attitude.inverse.act(SIMD3<Float>(0, 0, -1))
            let analytical = OrientationMath.flatNormalAlignment(gravityBody: gravityBody, calibration: cal)
            let scnQuat = OrientationMath.sceneKitQuaternion(attitude: attitude, calibration: cal, yawZeroOffset: 0.75)
            let visual = OrientationMath.flatNormalWorldY(sceneQuaternion: scnQuat)

            XCTAssertEqual(visual, analytical, accuracy: 1e-4)
        }
    }

    func testStandingThresholdDetection() {
        XCTAssertEqual(OrientationMath.classifyFace(flatNormalY: 0.0), .standing)
        XCTAssertEqual(OrientationMath.classifyFace(flatNormalY: 0.08), .standing)
        XCTAssertEqual(OrientationMath.classifyFace(flatNormalY: -0.09), .standing)
        XCTAssertEqual(OrientationMath.classifyFace(flatNormalY: 0.25), .flatUp)
        XCTAssertEqual(OrientationMath.classifyFace(flatNormalY: -0.25), .convexUp)
    }

    func testProceduralRosewoodMeshHasValidOutwardNormals() {
        let geo = JiaobeiMeshBuilder.makeJiaobeiGeometry(uSteps: 24, vSteps: 12)
        XCTAssertEqual(geo.elements.count, 2, "应包含平面与凸面两个独立材质几何元素")
        XCTAssertEqual(geo.materials.count, 2)

        guard let normalSource = geo.sources(for: .normal).first else {
            return XCTFail("缺少法线数据源")
        }

        let vectorCount = normalSource.vectorCount
        XCTAssertGreaterThan(vectorCount, 100)
        let half = vectorCount / 2

        let data = normalSource.data
        let stride = normalSource.dataStride
        let offset = normalSource.dataOffset

        var topYSum: Float = 0
        var botYSum: Float = 0

        data.withUnsafeBytes { raw in
            for idx in 0..<vectorCount {
                let base = idx * stride + offset
                let nx = raw.load(fromByteOffset: base, as: Float.self)
                let ny = raw.load(fromByteOffset: base + 4, as: Float.self)
                let nz = raw.load(fromByteOffset: base + 8, as: Float.self)
                XCTAssertFalse(nx.isNaN || ny.isNaN || nz.isNaN)
                let len = sqrt(nx * nx + ny * ny + nz * nz)
                XCTAssertEqual(len, 1.0, accuracy: 1e-3)

                if idx < half {
                    topYSum += ny
                } else {
                    botYSum += ny
                }
            }
        }

        let avgTopY = topYSum / Float(half)
        let avgBotY = botYSum / Float(vectorCount - half)
        XCTAssertGreaterThan(avgTopY, 0.85, "平面法线应显著朝向 +Y")
        XCTAssertLessThan(avgBotY, -0.30, "凸面整体法线应朝向 -Y（含边缘陡峭拱壁）")

        // 校验凸面中心拱顶法线严格垂直朝向 -Y
        let uSteps = 24
        let vSteps = 12
        let apexIndex = half + (uSteps / 2) * (vSteps + 1) + (vSteps / 2)
        let apexY = data.withUnsafeBytes { raw -> Float in
            let base = apexIndex * stride + offset
            return raw.load(fromByteOffset: base + 4, as: Float.self)
        }
        XCTAssertLessThan(apexY, -0.95, "凸面中心拱顶法线应垂直朝向 -Y")
    }

    func testDuoStageFramingAdaptsToPortraitAndWideViewports() {
        let narrowPortrait = JiaobeiStageFraming.compute(aspectRatio: 0.72, showTwoCups: true)
        let unfoldedDuoWide = JiaobeiStageFraming.compute(aspectRatio: 1.35, showTwoCups: true)

        // 竖屏窄视口下两杯前后错落排布（Z 间距大于 X 间距）
        XCTAssertGreaterThan(
            abs(narrowPortrait.cupTwoXZ.y - narrowPortrait.cupOneXZ.y),
            abs(narrowPortrait.cupTwoXZ.x - narrowPortrait.cupOneXZ.x)
        )
        // 展开宽屏视口下两杯左右舒展排布（X 间距大于 Z 间距）
        XCTAssertGreaterThan(
            abs(unfoldedDuoWide.cupTwoXZ.x - unfoldedDuoWide.cupOneXZ.x),
            abs(unfoldedDuoWide.cupTwoXZ.y - unfoldedDuoWide.cupOneXZ.y)
        )

        // 双杯中心距必须严格大于 2 × 最大包络半径（防止任意旋转角度下两只月牙互相穿插切割）
        let minSafeDistance = JiaobeiStageFraming.maxCupBoundingRadius * 2.0 + 0.1
        XCTAssertGreaterThan(
            simd_distance(narrowPortrait.cupOneXZ, narrowPortrait.cupTwoXZ),
            minSafeDistance
        )
        XCTAssertGreaterThan(
            simd_distance(unfoldedDuoWide.cupOneXZ, unfoldedDuoWide.cupTwoXZ),
            minSafeDistance
        )

        // 极窄视口相机自动拉远防止裁切
        let ultraNarrow = JiaobeiStageFraming.compute(aspectRatio: 0.42, showTwoCups: true)
        XCTAssertGreaterThan(simd_length(ultraNarrow.cameraPosition), simd_length(narrowPortrait.cameraPosition))
    }

    func testRotatedCupNeverPenetratesFloorPlane() {
        let orientations: [simd_quatf] = [
            simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0)),
            simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(0, 0, 1)),   // 竖直尖角朝下（立筊）
            simd_quatf(angle: .pi / 2, axis: SIMD3<Float>(1, 0, 0)),   // 侧立
            simd_quatf(angle: 1.15, axis: simd_normalize(SIMD3<Float>(1, 0.4, -0.7)))
        ]

        for q in orientations {
            let centerY = JiaobeiStageFraming.restingCenterY(for: q)
            for pt in JiaobeiMeshBuilder.hullSamplePoints {
                let worldY = centerY + q.act(pt).y
                XCTAssertGreaterThanOrEqual(
                    worldY,
                    JiaobeiMeshBuilder.floorY,
                    "旋转后的月牙任意表面点均不应低于地面高度，避免被裁切"
                )
            }
        }
    }

    /// 严格透视投影校验：在极窄 iPhone Duo 左栏 (aspect=0.40) 与宽屏 (aspect=1.40) 下，
    /// 双杯无论横向铺开还是 55° 竖立倾倒，其全部包络顶点投影均严格位于安全画幅 NDC [-0.94, +0.94] 内
    func testBothCupsNeverClipViewportEdgesAtAnyOrientation() {
        let aspects: [Float] = [0.40, 0.65, 1.0, 1.40]
        let orientations: [simd_quatf] = [
            simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
            simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 1, 0)),
            simd_quatf(angle: .pi * 0.5, axis: SIMD3<Float>(0, 0, 1)),
            simd_quatf(angle: 0.95, axis: simd_normalize(SIMD3<Float>(0.5, 0.7, -0.4)))
        ]
        let fovDeg: Float = 38.0
        let tanHalfV = tan((fovDeg * .pi / 180.0) * 0.5)

        for aspect in aspects {
            let framing = JiaobeiStageFraming.compute(aspectRatio: aspect, showTwoCups: true, verticalFovDegrees: fovDeg)
            let forward = simd_normalize(framing.lookAtTarget - framing.cameraPosition)
            let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
            let up = simd_cross(right, forward)

            for q in orientations {
                let c1 = SIMD3<Float>(framing.cupOneXZ.x, JiaobeiStageFraming.restingCenterY(for: q), framing.cupOneXZ.y)
                let c2 = SIMD3<Float>(framing.cupTwoXZ.x, JiaobeiStageFraming.restingCenterY(for: q), framing.cupTwoXZ.y)

                for center in [c1, c2] {
                    for pt in JiaobeiMeshBuilder.hullSamplePoints {
                        let world = center + q.act(pt)
                        let rel = world - framing.cameraPosition
                        let depth = simd_dot(rel, forward)
                        XCTAssertGreaterThan(depth, 1.0)
                        let ndcX = simd_dot(rel, right) / (depth * tanHalfV * aspect)
                        let ndcY = simd_dot(rel, up) / (depth * tanHalfV)
                        XCTAssertLessThanOrEqual(abs(ndcX), 0.94, "aspect=\(aspect) 出现左右画幅裁切 ndcX=\(ndcX)")
                        XCTAssertLessThanOrEqual(abs(ndcY), 0.94, "aspect=\(aspect) 出现上下画幅裁切 ndcY=\(ndcY)")
                    }
                }
            }
        }
    }
}
