#if targetEnvironment(simulator)
import XCTest
import simd
@testable import Jiaobei

/// 用户反馈：「水平仪（只需晃动手机）」每次只出平面，必须把手机翻过去才有凸面。
/// 这些测试用与模拟器复现相同的合成晃手机轨迹，锁定修复后的行为；
/// 手机模式一次晃动同时掷两杯，两杯落面须各自均衡且互不相关。
final class ShakeTossModelTests: XCTestCase {
    private struct TossResult {
        var faces: [CupFace]
        var holdPitch: Float
    }

    /// 每个手势喂完整条轨迹，取停稳后两杯的结果
    private func tossOnce(gesture: SyntheticShakeTrace.Gesture, rng: inout SyntheticShakeTrace.SeededGenerator) -> [CupFace] {
        var model = ShakeTossModel()
        var touchdowns: [Int] = []
        for sample in SyntheticShakeTrace.samples(gesture: gesture, startTime: 0, using: &rng) {
            touchdowns += model.step(sample: sample)
        }
        XCTAssertEqual(model.stage, .resting, "轨迹末尾 1.3s 静止，两杯都必须已经倒下")
        XCTAssertEqual(touchdowns, [0, 1], "两杯各落地一次，第一杯先、第二杯后")
        return (0..<ShakeTossModel.cupCount).map { model.resolvedFace(cup: $0) }
    }

    private func runGestures(count: Int, seed: UInt64) -> [TossResult] {
        var rng = SyntheticShakeTrace.SeededGenerator(seed: seed)
        return (0..<count).map { _ in
            let gesture = SyntheticShakeTrace.randomGesture(using: &rng)
            return TossResult(faces: tossOnce(gesture: gesture, rng: &rng), holdPitch: gesture.holdPitch)
        }
    }

    func testShakingWithoutFlippingPhoneYieldsBothFacesInBalance() {
        let results = runGestures(count: 240, seed: 20261206)
        for cup in 0..<ShakeTossModel.cupCount {
            let faces = results.map { $0.faces[cup] }
            let flat = faces.filter { $0 == .flatUp }.count
            let convex = faces.filter { $0 == .convexUp }.count
            let standing = faces.filter { $0 == .standing }.count
            let n = Double(faces.count)
            let detail = "第\(cup + 1)杯 平面 \(flat) / 凸面 \(convex) / 立 \(standing)"
            XCTAssertGreaterThan(Double(flat) / n, 0.35, detail)
            XCTAssertLessThan(Double(flat) / n, 0.65, detail)
            XCTAssertGreaterThan(Double(convex) / n, 0.35, detail)
            XCTAssertLessThan(Double(standing) / n, 0.03, "立筊应极其罕见：\(detail)")
        }
    }

    /// 一次晃动同时掷两杯：两杯落面不能互相绑定，否则永远同面、出不了聖筊
    func testTwoCupsFromOneShakeAreIndependent() {
        let results = runGestures(count: 400, seed: 20261210)
        let pairs = results.map { ($0.faces[0], $0.faces[1]) }
        let same = pairs.filter { $0.0 == $0.1 }.count
        let outcomes = pairs.map { DivinationOutcome.evaluate(first: $0.0, second: $0.1) }
        let sheng = outcomes.filter { $0 == .shengjiao }.count
        let xiao = outcomes.filter { $0 == .xiaojiao }.count
        let yin = outcomes.filter { $0 == .yinjiao }.count
        let n = Double(pairs.count)
        let detail = "同面 \(same) / 聖 \(sheng) / 笑 \(xiao) / 陰 \(yin) / 共 \(pairs.count)"
        XCTAssertGreaterThan(Double(same) / n, 0.38, detail)
        XCTAssertLessThan(Double(same) / n, 0.62, detail)
        XCTAssertGreaterThan(Double(sheng) / n, 0.38, detail)
        XCTAssertLessThan(Double(sheng) / n, 0.62, detail)
        XCTAssertGreaterThan(Double(xiao) / n, 0.15, detail)
        XCTAssertGreaterThan(Double(yin) / n, 0.15, detail)
    }

    /// 根因回归：结果不应取决于手机停下时的朝向（平放 vs 竖拿朝向自己）
    func testOutcomeIndependentOfHowPhoneIsHeldAfterShake() {
        let results = runGestures(count: 240, seed: 7)
        let lowHold = results.filter { $0.holdPitch < 0.5 }
        let highHold = results.filter { $0.holdPitch >= 0.5 }
        XCTAssertGreaterThan(lowHold.count, 60)
        XCTAssertGreaterThan(highHold.count, 60)
        for group in [lowHold, highHold] {
            for cup in 0..<ShakeTossModel.cupCount {
                let convexShare = Double(group.filter { $0.faces[cup] == .convexUp }.count) / Double(group.count)
                XCTAssertGreaterThan(convexShare, 0.25)
                XCTAssertLessThan(convexShare, 0.75)
            }
        }
    }

    func testSameGestureIsDeterministic() {
        let a = runGestures(count: 30, seed: 99).map(\.faces)
        let b = runGestures(count: 30, seed: 99).map(\.faces)
        XCTAssertEqual(a, b)
    }

    func testRestingWithoutShakeStaysFlatAndHasNoToss() {
        var model = ShakeTossModel()
        for i in 0..<120 {
            model.step(sample: MotionSample(
                timestamp: Double(i) / 60,
                attitudeQuaternion: simd_quatf(angle: .pi, axis: SIMD3(1, 0, 0)), // 手机屏幕朝下也不影响
                gravityBody: SIMD3(0, 0, 1),
                userAcceleration: .zero,
                rotationRate: SIMD3(0.05, 0, 0),
                earbudSide: .unknown
            ))
        }
        XCTAssertEqual(model.resolvedFace(cup: 0), .flatUp)
        XCTAssertEqual(model.resolvedFace(cup: 1), .flatUp)
        XCTAssertFalse(model.hasUnconsumedToss, "没晃过就不能手动定卦")
    }

    func testLandingSnapsToNearestFace() {
        let tuning = ShakeTossModel.Tuning.default
        func land(_ angle: Float) -> Float {
            ShakeTossModel.landingFlipAngle(currentAngle: angle, velocity: 0, tuning: tuning)
        }
        XCTAssertEqual(land(0.3), 0, accuracy: 1e-5)
        XCTAssertEqual(land(2.9), .pi, accuracy: 1e-5)
        XCTAssertEqual(land(2 * .pi + 0.2), 2 * .pi, accuracy: 1e-5)
        XCTAssertEqual(land(-2.8), -.pi, accuracy: 1e-5)
        XCTAssertEqual(land(.pi / 2 + 0.004), .pi / 2, accuracy: 1e-5, "落在侧立窄带内为立筊")
        // 剩余转速会让杯子继续滚：0 处以 velocity·coast = π 的转速停手应倒向凸面
        XCTAssertEqual(
            ShakeTossModel.landingFlipAngle(currentAngle: 0, velocity: .pi / tuning.coastTimeConstant, tuning: tuning),
            .pi,
            accuracy: 1e-4
        )
    }

    /// 与真机相同的整条链路：两只虚拟杯 → ThrowDetector。第一杯落定的同一帧补定第二杯（与 JiaobeiViewModel 一致），
    /// 每次晃动都应直接出卦，且结果就是两只虚拟杯倒下的那两面
    func testFullPipelineThroughThrowDetectorCompletesEachShake() {
        var rng = SyntheticShakeTrace.SeededGenerator(seed: 20261206)
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        var model = ShakeTossModel()
        var outcomes: [DivinationOutcome] = []
        var t: TimeInterval = 0
        for _ in 0..<40 {
            let gesture = SyntheticShakeTrace.randomGesture(using: &rng)
            let trace = SyntheticShakeTrace.samples(gesture: gesture, startTime: t, using: &rng)
            for sample in trace {
                model.step(sample: sample)
                var events = detector.process(
                    sample: sample,
                    sceneQuaternion: model.resolvedQuaternion(cup: 0),
                    flatNormalY: model.resolvedFlatNormalY(cup: 0)
                )
                if events.contains(where: { if case .cupLanded(1, _) = $0 { return true } else { return false } }) {
                    events += detector.lockCurrentOrientation(
                        sceneQuaternion: model.resolvedQuaternion(cup: 1),
                        flatNormalY: model.resolvedFlatNormalY(cup: 1)
                    )
                }
                for case .cupLanded(let index, let result) in events {
                    XCTAssertEqual(result.face, model.resolvedFace(cup: index - 1), "定杯结果必须是对应虚拟杯倒下的那一面")
                }
                for case .divinationCompleted(let outcome) in events {
                    outcomes.append(outcome)
                    model.consumeToss()
                }
                if case .readyForSecond = detector.phase {
                    XCTFail("手机模式不应停在等第二杯")
                }
                if case .completed = detector.phase { detector.reset() }
            }
            t = (trace.last?.timestamp ?? t) + 0.5
        }
        XCTAssertGreaterThanOrEqual(outcomes.count, 30, "大部分晃动都应一次出卦")
        XCTAssertGreaterThan(outcomes.filter { $0 == .shengjiao }.count, 5)
        XCTAssertGreaterThan(outcomes.filter { $0 == .xiaojiao || $0 == .yinjiao }.count, 5)
    }
}
#endif
