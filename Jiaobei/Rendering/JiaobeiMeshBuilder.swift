import Foundation
import SceneKit
import UIKit
import simd

/// 传统红木月牙筊杯（3D 参数化网格 + 程序化红木漆面/原木纹理生成器）
enum JiaobeiMeshBuilder {
    /// 生成单个传统红木月牙筊杯的 SCNGeometry
    /// - 局部坐标系约定：
    ///   - 平面（阳面 / 浅花梨原木切面）法向 = +Y
    ///   - 凸面（阴面 / 深朱红漆面红木拱背）法向 = -Y
    ///   - 月牙长轴 = X（约 1.84 单位），弯曲方向在 XZ 平面
    static func makeJiaobeiGeometry(uSteps: Int = 56, vSteps: Int = 22) -> SCNGeometry {
        let uCount = uSteps + 1
        let vCount = vSteps + 1

        let uValues: [Float] = (0...uSteps).map { i in
            let t = Float(i) / Float(uSteps)
            return -cos(.pi * t)
        }
        let vValues: [Float] = (0...vSteps).map { j in
            let t = Float(j) / Float(vSteps)
            return 0.5 * (1.0 - cos(.pi * t))
        }

        let yCenterShift: Float = 0.13

        var topPositions: [SIMD3<Float>] = []
        var topUVs: [CGPoint] = []
        topPositions.reserveCapacity(uCount * vCount)
        topUVs.reserveCapacity(uCount * vCount)

        var botPositions: [SIMD3<Float>] = []
        var botUVs: [CGPoint] = []
        botPositions.reserveCapacity(uCount * vCount)
        botUVs.reserveCapacity(uCount * vCount)

        for i in 0..<uCount {
            let u = uValues[i]
            let oneMinusU2 = max(0.0, 1.0 - u * u)
            let x = 0.92 * u

            let zCenter = 0.42 * u * u - 0.16
            let zOuter = zCenter - 0.34 * pow(oneMinusU2, 0.65)
            let zInner = zCenter + 0.24 * pow(oneMinusU2, 0.75)

            let tipFade = pow(oneMinusU2, 0.22)

            for j in 0..<vCount {
                let v = vValues[j]
                let z = zOuter + (zInner - zOuter) * v

                let edgeBevel = min(1.0, sin(.pi * v) / 0.18)
                let yTop = 0.018 * edgeBevel * tipFade + yCenterShift
                topPositions.append(SIMD3<Float>(x, yTop, z))
                topUVs.append(CGPoint(x: CGFloat((u + 1.0) * 0.5), y: CGFloat(v)))

                let yBot = -0.42 * pow(oneMinusU2, 0.58) * pow(max(0.0, sin(.pi * v)), 0.68) + yCenterShift
                botPositions.append(SIMD3<Float>(x, yBot, z))
                botUVs.append(CGPoint(x: CGFloat((u + 1.0) * 0.5), y: CGFloat(v)))
            }
        }

        var topIndices: [UInt32] = []
        var botIndices: [UInt32] = []
        topIndices.reserveCapacity(uSteps * vSteps * 6)
        botIndices.reserveCapacity(uSteps * vSteps * 6)

        var topNormals = Array(repeating: SIMD3<Float>(0, 0, 0), count: topPositions.count)
        var botNormals = Array(repeating: SIMD3<Float>(0, 0, 0), count: botPositions.count)

        let topBaseOffset: UInt32 = 0
        let botBaseOffset: UInt32 = UInt32(topPositions.count)

        for i in 0..<uSteps {
            for j in 0..<vSteps {
                let idx00 = i * vCount + j
                let idx01 = i * vCount + (j + 1)
                let idx10 = (i + 1) * vCount + j
                let idx11 = (i + 1) * vCount + (j + 1)

                addTriangle(
                    a: idx00, b: idx01, c: idx11,
                    positions: topPositions,
                    normals: &topNormals,
                    indices: &topIndices,
                    indexOffset: topBaseOffset
                )
                addTriangle(
                    a: idx00, b: idx11, c: idx10,
                    positions: topPositions,
                    normals: &topNormals,
                    indices: &topIndices,
                    indexOffset: topBaseOffset
                )

                addTriangle(
                    a: idx00, b: idx11, c: idx01,
                    positions: botPositions,
                    normals: &botNormals,
                    indices: &botIndices,
                    indexOffset: botBaseOffset
                )
                addTriangle(
                    a: idx00, b: idx10, c: idx11,
                    positions: botPositions,
                    normals: &botNormals,
                    indices: &botIndices,
                    indexOffset: botBaseOffset
                )
            }
        }

        let normalizedTopNormals = topNormals.map { n -> SIMD3<Float> in
            let len = simd_length(n)
            return len > 1e-7 ? n / len : SIMD3<Float>(0, 1, 0)
        }
        let normalizedBotNormals = botNormals.map { n -> SIMD3<Float> in
            let len = simd_length(n)
            return len > 1e-7 ? n / len : SIMD3<Float>(0, -1, 0)
        }

        let allPositions = (topPositions + botPositions).map { SCNVector3($0.x, $0.y, $0.z) }
        let allNormals = (normalizedTopNormals + normalizedBotNormals).map { SCNVector3($0.x, $0.y, $0.z) }
        let allUVs = topUVs + botUVs

        let vertexSource = SCNGeometrySource(vertices: allPositions)
        let normalSource = SCNGeometrySource(normals: allNormals)
        let uvSource = SCNGeometrySource(textureCoordinates: allUVs)

        let topElement = SCNGeometryElement(indices: topIndices, primitiveType: .triangles)
        let botElement = SCNGeometryElement(indices: botIndices, primitiveType: .triangles)

        let geometry = SCNGeometry(
            sources: [vertexSource, normalSource, uvSource],
            elements: [topElement, botElement]
        )
        geometry.materials = [makeFlatFaceMaterial(), makeConvexLacquerMaterial()]
        return geometry
    }

    static func makeJiaobeiNode(name: String) -> SCNNode {
        let node = SCNNode(geometry: makeJiaobeiGeometry())
        node.name = name
        node.castsShadow = true
        return node
    }

    /// 筊杯表面代表性包络采样点（用于精确计算任意 3D 旋转下的最低世界 Y，确保永不穿入地面）
    static let hullSamplePoints: [SIMD3<Float>] = {
        let yShift: Float = 0.13
        var pts: [SIMD3<Float>] = []
        let uSamples: [Float] = [-1.0, -0.78, -0.45, 0.0, 0.45, 0.78, 1.0]
        for u in uSamples {
            let oneMinusU2 = max(0.0, 1.0 - u * u)
            let x = 0.92 * u
            let zCenter = 0.42 * u * u - 0.16
            let zOuter = zCenter - 0.34 * pow(oneMinusU2, 0.65)
            let zInner = zCenter + 0.24 * pow(oneMinusU2, 0.75)
            let tipFade = pow(oneMinusU2, 0.22)
            pts.append(SIMD3<Float>(x, yShift, zOuter))
            pts.append(SIMD3<Float>(x, yShift, zInner))
            pts.append(SIMD3<Float>(x, 0.018 * tipFade + yShift, 0.5 * (zOuter + zInner)))
            if oneMinusU2 > 0.01 {
                let yBot = -0.42 * pow(oneMinusU2, 0.58) + yShift
                pts.append(SIMD3<Float>(x, yBot, 0.5 * (zOuter + zInner)))
            }
        }
        return pts
    }()

    /// 计算旋转四元数 `q` 作用下，筊杯最低点相对质心的世界 Y 偏移（负值）
    static func lowestPointOffsetY(for orientation: simd_quatf) -> Float {
        var minY: Float = 0
        for p in hullSamplePoints {
            let y = orientation.act(p).y
            if y < minY { minY = y }
        }
        return minY
    }

    /// 地面基准高度 Y
    static let floorY: Float = -0.46

    /// 无缝接影地面（只渲染真实软阴影，纯色背景透出，不写入深度缓冲，绝不会切割倾斜或翻滚中的红木月牙）
    static func makeShadowCatcherPlane() -> SCNNode {
        let plane = SCNPlane(width: 24, height: 24)
        let mat = SCNMaterial()
        mat.lightingModel = .shadowOnly
        mat.writesToDepthBuffer = false
        mat.readsFromDepthBuffer = true
        plane.materials = [mat]

        let node = SCNNode(geometry: plane)
        node.name = "shadowCatcher"
        node.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        node.position = SCNVector3(0, floorY, 0)
        node.renderingOrder = -1
        node.castsShadow = false
        return node
    }

    private static func addTriangle(
        a: Int, b: Int, c: Int,
        positions: [SIMD3<Float>],
        normals: inout [SIMD3<Float>],
        indices: inout [UInt32],
        indexOffset: UInt32
    ) {
        let pa = positions[a]
        let pb = positions[b]
        let pc = positions[c]
        let faceNormal = simd_cross(pb - pa, pc - pa)
        normals[a] += faceNormal
        normals[b] += faceNormal
        normals[c] += faceNormal
        indices.append(indexOffset + UInt32(a))
        indices.append(indexOffset + UInt32(b))
        indices.append(indexOffset + UInt32(c))
    }

    /// 平面（阳面）：温润原木花梨切面 + 外缘收口暗朱漆边
    private static func makeFlatFaceMaterial() -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = makeWoodGrainImage(
            size: CGSize(width: 512, height: 256),
            baseColor: UIColor(red: 0.72, green: 0.48, blue: 0.29, alpha: 1.0),
            grainColor: UIColor(red: 0.45, green: 0.24, blue: 0.12, alpha: 1.0),
            borderTint: UIColor(red: 0.48, green: 0.08, blue: 0.07, alpha: 1.0)
        )
        mat.roughness.contents = 0.62
        mat.metalness.contents = 0.0
        return mat
    }

    /// 凸面（阴面）：温润手盘深红木大漆拱背（克制缎面光泽，杜绝塑料反光）
    private static func makeConvexLacquerMaterial() -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .physicallyBased
        mat.diffuse.contents = makeWoodGrainImage(
            size: CGSize(width: 512, height: 256),
            baseColor: UIColor(red: 0.48, green: 0.08, blue: 0.07, alpha: 1.0),
            grainColor: UIColor(red: 0.24, green: 0.03, blue: 0.03, alpha: 1.0),
            borderTint: nil
        )
        mat.roughness.contents = 0.40
        mat.metalness.contents = 0.02
        mat.clearCoat.contents = 0.26
        mat.clearCoatRoughness.contents = 0.36
        return mat
    }

    private static func makeWoodGrainImage(
        size: CGSize,
        baseColor: UIColor,
        grainColor: UIColor,
        borderTint: UIColor?
    ) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)

            baseColor.setFill()
            cg.fill(rect)

            var gr: CGFloat = 0, gg: CGFloat = 0, gb: CGFloat = 0, ga: CGFloat = 0
            grainColor.getRed(&gr, green: &gg, blue: &gb, alpha: &ga)

            let lines = 110
            for idx in 0..<lines {
                let yBase = CGFloat(idx) / CGFloat(lines) * size.height
                let phase = CGFloat(idx) * 0.39
                let alpha = 0.12 + 0.16 * abs(sin(phase * 1.5))
                cg.setStrokeColor(red: gr, green: gg, blue: gb, alpha: alpha)
                cg.setLineWidth(1.0 + CGFloat(idx % 3) * 0.55)
                cg.beginPath()
                for step in stride(from: 0, through: Int(size.width), by: 8) {
                    let x = CGFloat(step)
                    let nx = x / size.width
                    let wave = sin(nx * .pi * 2.5 + phase) * 4.5 + cos(nx * .pi * 6.0 - phase * 0.5) * 1.8
                    let y = yBase + wave
                    if step == 0 {
                        cg.move(to: CGPoint(x: x, y: y))
                    } else {
                        cg.addLine(to: CGPoint(x: x, y: y))
                    }
                }
                cg.strokePath()
            }

            if let borderTint {
                let borderHeight = size.height * 0.075
                borderTint.withAlphaComponent(0.95).setFill()
                cg.fill(CGRect(x: 0, y: 0, width: size.width, height: borderHeight))
                cg.fill(CGRect(x: 0, y: size.height - borderHeight, width: size.width, height: borderHeight))
            }
        }
    }
}
