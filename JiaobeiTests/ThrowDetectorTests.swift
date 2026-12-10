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

    /// 杯子翻面落定后 Core Motion 的重力估计滞后：估计方向与真实重力差 `lagDegrees`。
    /// 加速度计读数（gravity + userAcceleration）仍是 1G，但 userAcceleration 残留 2·sin(θ/2) 的直流偏置。
    private func laggingRest(lagDegrees: Float) -> (gravity: SIMD3<Float>, userAcc: SIMD3<Float>) {
        let trueGravity = SIMD3<Float>(0, 0, -1)
        let lag = simd_quatf(angle: lagDegrees * .pi / 180, axis: SIMD3<Float>(1, 0, 0))
        let estimated = lag.act(trueGravity)
        return (estimated, trueGravity - estimated)
    }

    private func restingSample(t: TimeInterval, lagDegrees: Float, attitude: simd_quatf) -> MotionSample {
        let rest = laggingRest(lagDegrees: lagDegrees)
        return makeSample(t: t, userAcc: rest.userAcc, rotRate: SIMD3(0.03, -0.02, 0.01), attitude: attitude, gravity: rest.gravity)
    }

    /// 抛出并落定第一杯，落定时重力估计仍滞后 `lagDegrees`，返回锁定时刻
    private func landFirstCup(on detector: ThrowDetector, landedQuat: simd_quatf, flatNormalY: Float, lagDegrees: Float) -> TimeInterval? {
        _ = detector.process(
            sample: makeSample(t: 0.00, userAcc: SIMD3(0, 0, 1.8), rotRate: SIMD3(8.5, 2.0, 0)),
            sceneQuaternion: landedQuat,
            flatNormalY: 0.3
        )
        _ = detector.process(
            sample: makeSample(t: 0.24, userAcc: SIMD3(0.5, -0.4, 1.6), rotRate: SIMD3(4.0, 1.5, 0), attitude: landedQuat),
            sceneQuaternion: landedQuat,
            flatNormalY: flatNormalY
        )
        for step in 0..<40 {
            let t = 0.32 + Double(step) * 0.04
            let ev = detector.process(
                sample: restingSample(t: t, lagDegrees: lagDegrees, attitude: landedQuat),
                sceneQuaternion: landedQuat,
                flatNormalY: flatNormalY
            )
            if ev.contains(where: { if case .cupLanded(1, _) = $0 { return true }; return false }) {
                return t
            }
        }
        return nil
    }

    /// 回归测试（2026-12-10 用户反馈「单只 AirPods 抛一次，第二次自动完成」）：
    /// 第一杯翻面落定后重力估计滞后，静止的耳机仍报告 >1G 的 userAcceleration。
    /// 这个残余偏置不能被当成第二次抛掷，否则第二杯会原地「落定」成同一面。
    func testLingeringBiasAfterFirstLandingDoesNotAutoThrowSecondCup() {
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        let convexQuat = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        XCTAssertGreaterThan(simd_length(laggingRest(lagDegrees: 75).userAcc), ThrowSensitivity.pillowFriendly.launchAccelerationG)

        let landedAt = landFirstCup(on: detector, landedQuat: convexQuat, flatNormalY: -0.97, lagDegrees: 75)
        XCTAssertNotNil(landedAt, "耳机静止时第一杯应正常落定")
        guard let landedAt, case .readyForSecond = detector.phase else {
            return XCTFail("第一杯落定后应进入 readyForSecond，实际为 \(detector.phase)")
        }

        // 耳机原地静止 3 秒，重力估计从 75° 缓慢收敛
        var allEvents: [ThrowDetectorEvent] = []
        for step in 1...75 {
            let lag = 75 * Float(exp(-Double(step) * 0.02))
            allEvents += detector.process(
                sample: restingSample(t: landedAt + Double(step) * 0.04, lagDegrees: lag, attitude: convexQuat),
                sceneQuaternion: convexQuat,
                flatNormalY: -0.97
            )
        }
        XCTAssertFalse(allEvents.contains(.launched(cupIndex: 2)), "耳机没被拿起来，不应判定第二杯已抛出")
        guard case .readyForSecond = detector.phase else {
            return XCTFail("应继续等待第二次抛掷，实际为 \(detector.phase)")
        }
    }

    /// 偏置仍在时，真正拿起来再抛第二杯必须照常触发（只有线加速度、几乎无旋转的向上抛）
    func testRealSecondThrowStillLaunchesWhileBiasLingers() {
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        let convexQuat = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        guard let landedAt = landFirstCup(on: detector, landedQuat: convexQuat, flatNormalY: -0.97, lagDegrees: 75) else {
            return XCTFail("第一杯应落定")
        }
        for step in 1...10 {
            _ = detector.process(
                sample: restingSample(t: landedAt + Double(step) * 0.04, lagDegrees: 75, attitude: convexQuat),
                sceneQuaternion: convexQuat,
                flatNormalY: -0.97
            )
        }

        let rest = laggingRest(lagDegrees: 75)
        let ev = detector.process(
            sample: makeSample(t: landedAt + 0.6, userAcc: rest.userAcc + SIMD3(0, 0, 1.3), rotRate: SIMD3(0.8, 0, 0), attitude: convexQuat, gravity: rest.gravity),
            sceneQuaternion: convexQuat,
            flatNormalY: -0.97
        )
        XCTAssertEqual(ev, [.launched(cupIndex: 2)])
    }

    /// 「再掷一卦」重置后耳机仍躺在原地带着偏置，第一杯同样不能自己抛出
    func testLingeringBiasAfterResetDoesNotAutoThrowFirstCup() {
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        let convexQuat = simd_quatf(angle: .pi, axis: SIMD3<Float>(1, 0, 0))
        detector.reset()

        var allEvents: [ThrowDetectorEvent] = []
        for step in 0..<50 {
            allEvents += detector.process(
                sample: restingSample(t: 10 + Double(step) * 0.04, lagDegrees: 75, attitude: convexQuat),
                sceneQuaternion: convexQuat,
                flatNormalY: -0.97
            )
        }
        XCTAssertFalse(allEvents.contains(.launched(cupIndex: 1)))
        XCTAssertEqual(detector.phase, .readyForFirst)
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
