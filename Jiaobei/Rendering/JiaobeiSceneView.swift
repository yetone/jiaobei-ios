import SceneKit
import SwiftUI
import simd

/// 依据真实渲染视口宽高比计算的 3D 舞台构图（适配折叠/展开态 iPhone Duo、横竖屏与 iPad）
/// 保证两只月牙中心间距 > 2 × 最大包络半径（2 × 0.97 = 1.94），任意 3D 旋转下永不互相穿插裁切
struct JiaobeiStageFraming: Equatable {
    let cameraPosition: SIMD3<Float>
    let cupOneXZ: SIMD2<Float>
    let cupTwoXZ: SIMD2<Float>
    let lookAtTarget: SIMD3<Float>

    /// 单个红木月牙任意朝向下的最大质心半径（由网格几何推导为 ~0.965）
    static let maxCupBoundingRadius: Float = 0.97

    static func restingCenterY(for orientation: simd_quatf) -> Float {
        JiaobeiMeshBuilder.floorY - JiaobeiMeshBuilder.lowestPointOffsetY(for: orientation) + 0.02
    }

    static func compute(aspectRatio rawAspect: Float, showTwoCups: Bool, verticalFovDegrees: Float = 38.0) -> JiaobeiStageFraming {
        let aspect = max(0.32, min(2.4, rawAspect))
        let halfFovRad = (verticalFovDegrees * .pi / 180.0) * 0.5
        let tanHalfV = tan(halfFovRad)

        let viewDir = simd_normalize(SIMD3<Float>(0, 4.3, 4.4))
        let target = SIMD3<Float>(0, 0.06, 0)

        let cup1XZ: SIMD2<Float>
        let cup2XZ: SIMD2<Float>
        let maxAbsX: Float
        let maxCameraUpExtent: Float
        let closestFrontOffsetAlongView: Float

        if !showTwoCups {
            cup1XZ = SIMD2<Float>(0, 0)
            cup2XZ = SIMD2<Float>(0.08, 1.08)
            maxAbsX = maxCupBoundingRadius
            maxCameraUpExtent = maxCupBoundingRadius + 0.32
            closestFrontOffsetAlongView = maxCupBoundingRadius
        } else if aspect >= 1.08 {
            cup1XZ = SIMD2<Float>(-1.10, -0.16)
            cup2XZ = SIMD2<Float>(1.10, 0.16)
            maxAbsX = 1.10 + maxCupBoundingRadius
            maxCameraUpExtent = 0.16 * viewDir.y + maxCupBoundingRadius + 0.30
            closestFrontOffsetAlongView = 0.16 * viewDir.z + maxCupBoundingRadius
        } else {
            cup1XZ = SIMD2<Float>(-0.08, -1.08)
            cup2XZ = SIMD2<Float>(0.08, 1.08)
            maxAbsX = 0.08 + maxCupBoundingRadius
            maxCameraUpExtent = 1.08 * viewDir.y + maxCupBoundingRadius + 0.35
            closestFrontOffsetAlongView = 1.08 * viewDir.z + maxCupBoundingRadius
        }

        let marginFactor: Float = 1.24
        let safeHalfW = maxAbsX * marginFactor
        let safeHalfH = maxCameraUpExtent * marginFactor

        let distForWidth = safeHalfW / (tanHalfV * aspect) + closestFrontOffsetAlongView
        let distForHeight = safeHalfH / tanHalfV + closestFrontOffsetAlongView
        let distance = max(5.8, max(distForWidth, distForHeight))

        return JiaobeiStageFraming(
            cameraPosition: target + viewDir * distance,
            cupOneXZ: cup1XZ,
            cupTwoXZ: cup2XZ,
            lookAtTarget: target
        )
    }
}

/// 60fps SceneKit 3D 红木月牙筊杯舞台（纯色极简背景 + 自然软影 + 防穿地切割与防双杯穿插）
struct JiaobeiSceneView: UIViewRepresentable {
    let liveQuaternion: simd_quatf
    let phase: RitualPhase
    let airborneLiftFactor: Float
    let isStreaming: Bool
    var isDualAcousticMode: Bool = false
    var isAcousticProbing: Bool = false
    var liveAngularSpeed: Float = 0
    /// 手机模式双杯同掷：第二只虚拟杯的姿态；为 nil 时按单杯连抛展示
    var companionQuaternion: simd_quatf? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.preferredFramesPerSecond = 60
        view.isPlaying = true

        let scene = context.coordinator.buildScene()
        view.scene = scene
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.updateTarget(
            liveQuaternion: liveQuaternion,
            phase: phase,
            airborneLiftFactor: airborneLiftFactor,
            isStreaming: isStreaming,
            isDualAcousticMode: isDualAcousticMode,
            isAcousticProbing: isAcousticProbing,
            liveAngularSpeed: liveAngularSpeed,
            companionQuaternion: companionQuaternion
        )
    }

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        private var cameraNode: SCNNode!
        private var cupOneNode: SCNNode!
        private var cupTwoNode: SCNNode!

        private let lock = NSLock()
        private var targetLiveQuat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        private var targetPhase: RitualPhase = .readyForFirst
        private var targetLift: Float = 0
        private var targetIsStreaming = false
        private var targetIsDualAcousticMode = false
        private var targetIsAcousticProbing = false
        private var targetLiveAngularSpeed: Float = 0
        private var targetCompanionQuat: simd_quatf?

        private var smoothedCup1Quat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        private var smoothedCup2Quat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        private var companionSpinQuat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        private var companionAirborneInitialized = false
        private var smoothedCup1Pos = SIMD3<Float>(0, -0.10, 0)
        private var smoothedCup2Pos = SIMD3<Float>(0.08, -0.10, 1.08)
        private var smoothedCameraPos = SIMD3<Float>(0, 4.6, 4.8)
        private var lastRenderTime: TimeInterval?

        func buildScene() -> SCNScene {
            let scene = SCNScene()
            scene.background.contents = UIColor.clear

            let cam = SCNNode()
            cam.camera = SCNCamera()
            cam.camera?.fieldOfView = 38
            cam.camera?.projectionDirection = .vertical
            cam.camera?.zNear = 0.1
            cam.camera?.zFar = 80
            cam.position = SCNVector3(smoothedCameraPos.x, smoothedCameraPos.y, smoothedCameraPos.z)
            cam.look(at: SCNVector3(0, 0.06, 0))
            scene.rootNode.addChildNode(cam)
            self.cameraNode = cam

            let keyLight = SCNLight()
            keyLight.type = .directional
            keyLight.color = UIColor(red: 1.0, green: 0.99, blue: 0.97, alpha: 1.0)
            keyLight.intensity = 880
            keyLight.castsShadow = true
            keyLight.shadowMode = .forward
            keyLight.shadowRadius = 9
            keyLight.shadowSampleCount = 16
            keyLight.shadowMapSize = CGSize(width: 1024, height: 1024)
            keyLight.shadowColor = UIColor(white: 0.0, alpha: 0.22)
            keyLight.orthographicScale = 5.5
            let keyNode = SCNNode()
            keyNode.light = keyLight
            keyNode.position = SCNVector3(2.8, 6.2, 3.0)
            keyNode.look(at: SCNVector3(0, -0.3, 0))
            scene.rootNode.addChildNode(keyNode)

            let fillLight = SCNLight()
            fillLight.type = .directional
            fillLight.color = UIColor(white: 0.97, alpha: 1.0)
            fillLight.intensity = 340
            let fillNode = SCNNode()
            fillNode.light = fillLight
            fillNode.position = SCNVector3(-3.6, 2.4, 1.8)
            fillNode.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(fillNode)

            let ambient = SCNLight()
            ambient.type = .ambient
            ambient.color = UIColor(white: 0.95, alpha: 1.0)
            ambient.intensity = 420
            let ambientNode = SCNNode()
            ambientNode.light = ambient
            scene.rootNode.addChildNode(ambientNode)

            let floor = JiaobeiMeshBuilder.makeShadowCatcherPlane()
            scene.rootNode.addChildNode(floor)

            cupOneNode = JiaobeiMeshBuilder.makeJiaobeiNode(name: "cupOne")
            cupOneNode.position = SCNVector3(0, -0.10, 0)
            scene.rootNode.addChildNode(cupOneNode)

            cupTwoNode = JiaobeiMeshBuilder.makeJiaobeiNode(name: "cupTwo")
            cupTwoNode.position = SCNVector3(0.08, -0.10, 1.08)
            cupTwoNode.opacity = 0.0
            scene.rootNode.addChildNode(cupTwoNode)

            return scene
        }

        func updateTarget(
            liveQuaternion: simd_quatf,
            phase: RitualPhase,
            airborneLiftFactor: Float,
            isStreaming: Bool,
            isDualAcousticMode: Bool,
            isAcousticProbing: Bool,
            liveAngularSpeed: Float,
            companionQuaternion: simd_quatf?
        ) {
            lock.lock()
            targetLiveQuat = liveQuaternion
            targetPhase = phase
            targetLift = airborneLiftFactor
            targetIsStreaming = isStreaming
            targetIsDualAcousticMode = isDualAcousticMode
            targetIsAcousticProbing = isAcousticProbing
            targetLiveAngularSpeed = liveAngularSpeed
            targetCompanionQuat = companionQuaternion
            lock.unlock()
        }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            let dt: Float
            if let last = lastRenderTime {
                dt = Float(min(0.05, max(0.001, time - last)))
            } else {
                dt = 1.0 / 60.0
            }
            lastRenderTime = time

            lock.lock()
            let liveQ = targetLiveQuat
            let phase = targetPhase
            let lift = targetLift
            let streaming = targetIsStreaming
            let dualMode = targetIsDualAcousticMode
            let acousticProbing = targetIsAcousticProbing
            let angularSpeed = targetLiveAngularSpeed
            let companionQ = targetCompanionQuat
            lock.unlock()

            let viewport = renderer.currentViewport
            let aspect: Float = viewport.height > 1 ? Float(viewport.width / viewport.height) : 0.85

            let quatLerp = 1.0 - exp(-26.0 * dt)
            let posLerp = 1.0 - exp(-9.0 * dt)
            let camLerp = 1.0 - exp(-7.5 * dt)

            let idleRestQuat = simd_normalize(
                simd_quatf(angle: -0.16, axis: SIMD3<Float>(0, 1, 0)) *
                simd_quatf(angle: 0.24, axis: SIMD3<Float>(1, 0, 0))
            )

            // 双耳同抛模式下全程同时展示两只红木月牙；单耳经典模式维持第一杯落定后再展现第二杯
            let showTwoCups: Bool
            if dualMode || companionQ != nil {
                showTwoCups = true
            } else {
                switch phase {
                case .readyForFirst, .firstInAir, .firstSettling:
                    showTwoCups = false
                case .readyForSecond, .secondInAir, .secondSettling, .completed:
                    showTwoCups = true
                }
            }

            let framing = JiaobeiStageFraming.compute(aspectRatio: aspect, showTwoCups: showTwoCups)
            let activeHoverExtra: Float = streaming ? (0.14 + lift * 0.88) : 0.0

            let cup1GoalQuat: simd_quatf
            let cup2GoalQuat: simd_quatf
            let cup1ExtraY: Float
            let cup2ExtraY: Float

            if let companionQ {
                // 手机双杯同掷：两只虚拟杯一起翻转、一起落下
                companionAirborneInitialized = false
                switch phase {
                case .readyForFirst, .firstInAir, .firstSettling:
                    cup1GoalQuat = liveQ
                    cup2GoalQuat = companionQ
                    cup1ExtraY = activeHoverExtra
                    cup2ExtraY = activeHoverExtra * 1.06

                case .readyForSecond(let first), .secondInAir(let first), .secondSettling(let first, _):
                    cup1GoalQuat = first.finalQuaternion
                    cup2GoalQuat = companionQ
                    cup1ExtraY = 0
                    cup2ExtraY = 0

                case .completed(let first, let second, _):
                    cup1GoalQuat = first.finalQuaternion
                    cup2GoalQuat = second.finalQuaternion
                    cup1ExtraY = 0
                    cup2ExtraY = 0
                }
            } else if dualMode {
                let pairedOffset = simd_normalize(
                    simd_quatf(angle: 0.34, axis: SIMD3<Float>(0, 1, 0)) *
                    simd_quatf(angle: -0.14, axis: SIMD3<Float>(0, 0, 1))
                )
                switch phase {
                case .readyForFirst:
                    companionAirborneInitialized = false
                    cup1GoalQuat = streaming ? liveQ : idleRestQuat
                    cup2GoalQuat = streaming ? simd_normalize(pairedOffset * liveQ) : simd_normalize(pairedOffset * idleRestQuat)
                    cup1ExtraY = activeHoverExtra
                    cup2ExtraY = activeHoverExtra

                case .firstInAir:
                    // 双杯同抛起飞：主杯 1:1 跟随真机陀螺仪，副杯耦合主耳真实抛掷动能与高度同步在空中独立翻滚
                    if !companionAirborneInitialized {
                        companionSpinQuat = smoothedCup2Quat
                        companionAirborneInitialized = true
                    }
                    let spinRate = max(6.8, min(16.0, angularSpeed * 1.08))
                    let spinAxis = simd_normalize(SIMD3<Float>(0.78, 0.36, 0.51))
                    companionSpinQuat = simd_normalize(simd_quatf(angle: spinRate * dt, axis: spinAxis) * companionSpinQuat)

                    cup1GoalQuat = streaming ? liveQ : idleRestQuat
                    cup2GoalQuat = companionSpinQuat
                    cup1ExtraY = activeHoverExtra
                    cup2ExtraY = activeHoverExtra * 1.06

                case .firstSettling(let progress):
                    // 双杯同步回落贴地：副杯角速度随落定进度自然阻尼减速
                    let damping = Float(max(0.0, 1.0 - progress))
                    if damping > 0.05 {
                        let spinAxis = simd_normalize(SIMD3<Float>(0.72, 0.30, 0.45))
                        companionSpinQuat = simd_normalize(simd_quatf(angle: 3.6 * damping * dt, axis: spinAxis) * companionSpinQuat)
                    }
                    cup1GoalQuat = streaming ? liveQ : idleRestQuat
                    cup2GoalQuat = companionSpinQuat
                    cup1ExtraY = activeHoverExtra
                    cup2ExtraY = activeHoverExtra * damping

                case .readyForSecond(let first):
                    companionAirborneInitialized = false
                    cup1GoalQuat = first.finalQuaternion
                    cup1ExtraY = 0
                    if acousticProbing {
                        // 声学探测中：副杯在半空轻微悬停摆动，静待声学结果揭晓真实正反面
                        let tFloat = Float(time)
                        let probeHover = simd_normalize(
                            simd_quatf(angle: 0.35 + 0.14 * sin(tFloat * 3.4), axis: SIMD3<Float>(0, 1, 0)) *
                            simd_quatf(angle: 0.32 * sin(tFloat * 4.2), axis: SIMD3<Float>(1, 0, 0)) *
                            simd_quatf(angle: 0.16 * cos(tFloat * 2.9), axis: SIMD3<Float>(0, 0, 1))
                        )
                        cup2GoalQuat = probeHover
                        cup2ExtraY = 0.16 + 0.03 * sin(tFloat * 5.0)
                    } else {
                        cup2GoalQuat = streaming ? liveQ : idleRestQuat
                        cup2ExtraY = activeHoverExtra
                    }

                case .secondInAir(let first), .secondSettling(let first, _):
                    companionAirborneInitialized = false
                    cup1GoalQuat = first.finalQuaternion
                    cup2GoalQuat = streaming ? liveQ : idleRestQuat
                    cup1ExtraY = 0
                    cup2ExtraY = activeHoverExtra

                case .completed(let first, let second, _):
                    companionAirborneInitialized = false
                    cup1GoalQuat = first.finalQuaternion
                    cup2GoalQuat = second.finalQuaternion
                    cup1ExtraY = 0
                    cup2ExtraY = 0
                }
            } else {
                companionAirborneInitialized = false
                switch phase {
                case .readyForFirst, .firstInAir, .firstSettling:
                    cup1GoalQuat = streaming ? liveQ : idleRestQuat
                    cup2GoalQuat = idleRestQuat
                    cup1ExtraY = activeHoverExtra
                    cup2ExtraY = 0

                case .readyForSecond(let first),
                     .secondInAir(let first),
                     .secondSettling(let first, _):
                    cup1GoalQuat = first.finalQuaternion
                    cup2GoalQuat = streaming ? liveQ : idleRestQuat
                    cup1ExtraY = 0
                    cup2ExtraY = activeHoverExtra

                case .completed(let first, let second, _):
                    cup1GoalQuat = first.finalQuaternion
                    cup2GoalQuat = second.finalQuaternion
                    cup1ExtraY = 0
                    cup2ExtraY = 0
                }
            }

            smoothedCup1Quat = slerpShortest(from: smoothedCup1Quat, to: cup1GoalQuat, t: quatLerp)
            smoothedCup2Quat = slerpShortest(from: smoothedCup2Quat, to: cup2GoalQuat, t: quatLerp)

            let cup1Y = JiaobeiStageFraming.restingCenterY(for: smoothedCup1Quat) + cup1ExtraY
            let cup2Y = JiaobeiStageFraming.restingCenterY(for: smoothedCup2Quat) + cup2ExtraY

            let cup1GoalPos = SIMD3<Float>(framing.cupOneXZ.x, cup1Y, framing.cupOneXZ.y)
            let cup2GoalPos = SIMD3<Float>(framing.cupTwoXZ.x, cup2Y, framing.cupTwoXZ.y)

            smoothedCup1Pos = simd_mix(smoothedCup1Pos, cup1GoalPos, SIMD3<Float>(repeating: posLerp))
            smoothedCup2Pos = simd_mix(smoothedCup2Pos, cup2GoalPos, SIMD3<Float>(repeating: posLerp))
            smoothedCup1Pos.y = max(smoothedCup1Pos.y, JiaobeiStageFraming.restingCenterY(for: smoothedCup1Quat))
            smoothedCup2Pos.y = max(smoothedCup2Pos.y, JiaobeiStageFraming.restingCenterY(for: smoothedCup2Quat))

            smoothedCameraPos = simd_mix(smoothedCameraPos, framing.cameraPosition, SIMD3<Float>(repeating: camLerp))

            cameraNode.simdPosition = smoothedCameraPos
            cameraNode.look(at: SCNVector3(framing.lookAtTarget.x, framing.lookAtTarget.y, framing.lookAtTarget.z))

            cupOneNode.simdOrientation = smoothedCup1Quat
            cupOneNode.simdPosition = smoothedCup1Pos

            cupTwoNode.simdOrientation = smoothedCup2Quat
            cupTwoNode.simdPosition = smoothedCup2Pos
            let targetOpacity: CGFloat = showTwoCups ? 1.0 : 0.0
            cupTwoNode.opacity += (targetOpacity - cupTwoNode.opacity) * CGFloat(posLerp)
        }

        private func slerpShortest(from a: simd_quatf, to b: simd_quatf, t: Float) -> simd_quatf {
            var target = b
            if simd_dot(a.vector, target.vector) < 0 {
                target = simd_quatf(vector: -target.vector)
            }
            return simd_normalize(simd_slerp(a, target, t))
        }
    }
}
