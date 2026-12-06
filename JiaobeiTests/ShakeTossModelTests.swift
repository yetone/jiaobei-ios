#if targetEnvironment(simulator)
import XCTest
import simd
@testable import Jiaobei

/// 用户反馈：「水平仪（只需晃动手机）」每次只出平面，必须把手机翻过去才有凸面。
/// 这些测试用与模拟器复现相同的合成晃手机轨迹，锁定修复后的行为。
final class ShakeTossModelTests: XCTestCase {
    private struct TossResult {
        var face: CupFace
        var holdPitch: Float
    }

    /// 每个手势喂完整条轨迹，取停稳后的结果
    private func tossOnce(gesture: SyntheticShakeTrace.Gesture, rng: inout SyntheticShakeTrace.SeededGenerator) -> CupFace {
        var model = ShakeTossModel()
        for sample in SyntheticShakeTrace.samples(gesture: gesture, startTime: 0, using: &rng) {
            model.step(sample: sample)
        }
        XCTAssertEqual(model.stage, .resting, "轨迹末尾 1.3s 静止，杯子必须已经倒下")
        return model.resolvedFace
    }

    private func runGestures(count: Int, seed: UInt64) -> [TossResult] {
        var rng = SyntheticShakeTrace.SeededGenerator(seed: seed)
        return (0..<count).map { _ in
            let gesture = SyntheticShakeTrace.randomGesture(using: &rng)
            return TossResult(face: tossOnce(gesture: gesture, rng: &rng), holdPitch: gesture.holdPitch)
        }
    }

    func testShakingWithoutFlippingPhoneYieldsBothFacesInBalance() {
        let results = runGestures(count: 240, seed: 20261206)
        let flat = results.filter { $0.face == .flatUp }.count
        let convex = results.filter { $0.face == .convexUp }.count
        let standing = results.filter { $0.face == .standing }.count
        let n = Double(results.count)
        XCTAssertGreaterThan(Double(flat) / n, 0.35, "平面 \(flat) / 凸面 \(convex) / 立 \(standing)")
        XCTAssertLessThan(Double(flat) / n, 0.65, "平面 \(flat) / 凸面 \(convex) / 立 \(standing)")
        XCTAssertGreaterThan(Double(convex) / n, 0.35, "平面 \(flat) / 凸面 \(convex) / 立 \(standing)")
        XCTAssertLessThan(Double(standing) / n, 0.03, "立筊应极其罕见")
    }

    /// 根因回归：结果不应取决于手机停下时的朝向（平放 vs 竖拿朝向自己）
    func testOutcomeIndependentOfHowPhoneIsHeldAfterShake() {
        let results = runGestures(count: 240, seed: 7)
        let lowHold = results.filter { $0.holdPitch < 0.5 }
        let highHold = results.filter { $0.holdPitch >= 0.5 }
        XCTAssertGreaterThan(lowHold.count, 60)
        XCTAssertGreaterThan(highHold.count, 60)
        for group in [lowHold, highHold] {
            let convexShare = Double(group.filter { $0.face == .convexUp }.count) / Double(group.count)
            XCTAssertGreaterThan(convexShare, 0.25)
            XCTAssertLessThan(convexShare, 0.75)
        }
    }

    func testSameGestureIsDeterministic() {
        let a = runGestures(count: 30, seed: 99).map(\.face)
        let b = runGestures(count: 30, seed: 99).map(\.face)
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
        XCTAssertEqual(model.resolvedFace, .flatUp)
        XCTAssertFalse(model.hasUnconsumedToss, "没晃过就不能手动定杯")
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

    /// 与真机相同的整条链路：虚拟杯 → ThrowDetector，连掷多卦应同时出现平面与凸面（不再永远笑筊）
    func testFullPipelineThroughThrowDetectorProducesBothFaces() {
        var rng = SyntheticShakeTrace.SeededGenerator(seed: 20261206)
        let detector = ThrowDetector(sensitivity: .pillowFriendly)
        var model = ShakeTossModel()
        var faces: [CupFace] = []
        var t: TimeInterval = 0
        for _ in 0..<40 {
            let gesture = SyntheticShakeTrace.randomGesture(using: &rng)
            let trace = SyntheticShakeTrace.samples(gesture: gesture, startTime: t, using: &rng)
            for sample in trace {
                model.step(sample: sample)
                let events = detector.process(
                    sample: sample,
                    sceneQuaternion: model.resolvedQuaternion,
                    flatNormalY: model.resolvedFlatNormalY
                )
                for case .cupLanded(_, let result) in events {
                    faces.append(result.face)
                    XCTAssertEqual(result.face, model.resolvedFace, "定杯结果必须是虚拟杯倒下的那一面")
                    model.consumeToss()
                }
                if case .completed = detector.phase { detector.reset() }
            }
            t = (trace.last?.timestamp ?? t) + 0.5
        }
        XCTAssertGreaterThanOrEqual(faces.count, 30, "大部分晃动都应被识别为一次落杯")
        XCTAssertGreaterThan(faces.filter { $0 == .flatUp }.count, 5)
        XCTAssertGreaterThan(faces.filter { $0 == .convexUp }.count, 5)
    }
}
#endif
