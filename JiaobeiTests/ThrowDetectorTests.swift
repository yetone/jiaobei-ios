import AVFoundation
import XCTest
import simd
@testable import Jiaobei

final class ThrowDetectorTests: XCTestCase {
    private func makeSample(
        t: TimeInterval,
        userAcc: SIMD3<Float>,
        rotRate: SIMD3<Float>,
        attitude: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1),
        gravity: SIMD3<Float> = SIMD3<Float>(0, 0, -1)
    ) -> MotionSample {
        MotionSample(
            timestamp: t,
            attitudeQuaternion: simd_normalize(attitude),
            gravityBody: gravity,
            userAcceleration: userAcc,
            rotationRate: rotRate,
            earbudSide: .right
        )
    }

    func testFullTwoThrowSequenceProducesShengjiao() {
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        let flatQuat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        let convexQuat = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))

        // 第一杯：抛出（高角速度 + 加速度）
        let e1 = detector.process(
            sample: makeSample(t: 1.00, userAcc: SIMD3(0, 0, 1.5), rotRate: SIMD3(6, 2, 1)),
            sceneQuaternion: flatQuat,
            flatNormalY: 0.98
        )
        XCTAssertEqual(e1, [.launched(cupIndex: 1)])
        XCTAssertEqual(detector.phase, .firstInAir)

        // 空中翻滚后撞击反弹
        let eImpact = detector.process(
            sample: makeSample(
                t: 1.24,
                userAcc: SIMD3(0.4, 0.2, 1.2),
                rotRate: SIMD3(3, 1, 0),
                attitude: simd_quatf(angle: 0.9, axis: SIMD3(1, 0, 0))
            ),
            sceneQuaternion: flatQuat,
            flatNormalY: 0.92
        )
        XCTAssertTrue(eImpact.contains { if case .impactDetected = $0 { return true }; return false })

        // 连续 25Hz 静止帧（约 0.8s），平滑滤波衰减后稳定落定第一杯
        var landedCup1 = false
        for step in 0..<25 {
            let t = 1.32 + Double(step) * 0.04
            let ev = detector.process(
                sample: makeSample(t: t, userAcc: .zero, rotRate: .zero, attitude: flatQuat),
                sceneQuaternion: flatQuat,
                flatNormalY: 0.97
            )
            if ev.contains(where: { if case .cupLanded(1, _) = $0 { return true }; return false }) {
                landedCup1 = true
                break
            }
        }
        XCTAssertTrue(landedCup1, "静止后应顺利锁定第一杯")
        guard case .readyForSecond(let first) = detector.phase else {
            return XCTFail("第一杯落定后应进入 readyForSecond")
        }
        XCTAssertEqual(first.face, .flatUp)

        // 第二杯：抛出并落为凸面朝上 -> 应为聖筊
        let e2 = detector.process(
            sample: makeSample(t: 3.00, userAcc: SIMD3(0, 1.4, 0), rotRate: SIMD3(5.5, 0, 0), attitude: convexQuat),
            sceneQuaternion: convexQuat,
            flatNormalY: -0.95
        )
        XCTAssertEqual(e2, [.launched(cupIndex: 2)])

        var completedShengjiao = false
        for step in 0..<25 {
            let t = 3.28 + Double(step) * 0.04
            let ev = detector.process(
                sample: makeSample(t: t, userAcc: .zero, rotRate: .zero, attitude: convexQuat),
                sceneQuaternion: convexQuat,
                flatNormalY: -0.98
            )
            if ev.contains(.divinationCompleted(outcome: .shengjiao)) {
                completedShengjiao = true
                break
            }
        }
        XCTAssertTrue(completedShengjiao)
        XCTAssertEqual(detector.phase.outcome, .shengjiao)
    }

    /// 回归测试：模拟 AirPods 掉到硬桌面静止后，Core Motion 重力融合滞后导致 userAcceleration 残留 0.28G 直流偏置
    func testDeskLandingWithLingeringPostImpactAccelBiasStillSettles() {
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        let landedQuat = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))

        // 抛起
        _ = detector.process(
            sample: makeSample(t: 0.00, userAcc: SIMD3(0, 0, 1.8), rotRate: SIMD3(8.5, 2.0, 0)),
            sceneQuaternion: landedQuat,
            flatNormalY: -0.2
        )
        XCTAssertEqual(detector.phase, .firstInAir)

        // t=0.24 撞击桌面
        _ = detector.process(
            sample: makeSample(t: 0.24, userAcc: SIMD3(0.5, -0.4, 2.1), rotRate: SIMD3(4.0, 1.5, 0), attitude: landedQuat),
            sceneQuaternion: landedQuat,
            flatNormalY: -0.95
        )

        // t=0.32 起耳机已完全静止在桌面上，但 Core Motion 卡尔曼滤波仍有 ~0.28G 缓慢衰减的 userAcceleration 残余偏置
        var settledAt: TimeInterval?
        for step in 0..<35 {
            let t = 0.32 + Double(step) * 0.04
            let decay = Float(exp(-Double(step) * 0.03))
            let lingeringBias = SIMD3<Float>(0.22 * decay, -0.15 * decay, 0.08 * decay)
            let tinyGyroNoise = SIMD3<Float>(0.03, -0.02, 0.01)
            let ev = detector.process(
                sample: makeSample(
                    t: t,
                    userAcc: lingeringBias,
                    rotRate: tinyGyroNoise,
                    attitude: landedQuat,
                    gravity: SIMD3(0, 0, -1)
                ),
                sceneQuaternion: landedQuat,
                flatNormalY: -0.97
            )
            if ev.contains(where: { if case .cupLanded(1, _) = $0 { return true }; return false }) {
                settledAt = t
                break
            }
        }

        XCTAssertNotNil(settledAt, "耳机已静止在桌面上时，即使有 0.28G 重力估计残余偏置也不应卡在翻滚中")
        XCTAssertLessThan(settledAt ?? 99, 1.4, "应在落定后约 1 秒内迅速锁定结果")
        guard case .readyForSecond(let first) = detector.phase else {
            return XCTFail("落定后应进入 readyForSecond")
        }
        XCTAssertEqual(first.face, .convexUp)
    }

    func testGenuineBounceDuringSettlingCancelsPrematureLock() {
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        let flatQuat = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

        _ = detector.process(
            sample: makeSample(t: 0.00, userAcc: SIMD3(0, 0, 1.8), rotRate: SIMD3(7, 0, 0)),
            sceneQuaternion: flatQuat,
            flatNormalY: 0.9
        )

        // 连续静止帧进入 settling
        for step in 0..<8 {
            _ = detector.process(
                sample: makeSample(t: 0.24 + Double(step) * 0.04, userAcc: .zero, rotRate: .zero, attitude: flatQuat),
                sceneQuaternion: flatQuat,
                flatNormalY: 0.9
            )
        }
        XCTAssertTrue(detector.phase.isSettling, "应已进入落定倒计时阶段")

        // 倒计时未完成前发生明显再次翻滚 -> 应退回 firstInAir
        let bouncedAttitude = simd_quatf(angle: 1.1, axis: SIMD3<Float>(1, 0, 0))
        _ = detector.process(
            sample: makeSample(t: 0.58, userAcc: SIMD3(0.9, 0.3, 0.4), rotRate: SIMD3(3.2, 1.0, 0), attitude: bouncedAttitude),
            sceneQuaternion: flatQuat,
            flatNormalY: -0.8
        )
        XCTAssertEqual(detector.phase, .firstInAir)
    }

    func testDivinationOutcomeCombinations() {
        XCTAssertEqual(DivinationOutcome.evaluate(first: .flatUp, second: .convexUp), .shengjiao)
        XCTAssertEqual(DivinationOutcome.evaluate(first: .convexUp, second: .flatUp), .shengjiao)
        XCTAssertEqual(DivinationOutcome.evaluate(first: .flatUp, second: .flatUp), .xiaojiao)
        XCTAssertEqual(DivinationOutcome.evaluate(first: .convexUp, second: .convexUp), .yinjiao)
        XCTAssertEqual(DivinationOutcome.evaluate(first: .standing, second: .flatUp), .lijiao)
        XCTAssertEqual(DivinationOutcome.evaluate(first: .convexUp, second: .standing), .lijiao)
    }

    func testAllBundledAudioAssetsLoadAndDecode() throws {
        for name in WoodSoundEngine.expectedResourceNames {
            let url = try XCTUnwrap(
                WoodSoundEngine.resourceURL(named: name, bundle: .main),
                "缺少打包音频资源: \(name).m4a"
            )
            let player = try AVAudioPlayer(contentsOf: url)
            XCTAssertGreaterThan(player.duration, 0.2, "音频 \(name) 时长异常")
        }
    }
}
