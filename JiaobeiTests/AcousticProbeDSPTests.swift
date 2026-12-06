import Foundation
import XCTest
@testable import Jiaobei

final class AcousticProbeDSPTests: XCTestCase {
    private let mockRoute = AcousticRouteSnapshot(
        outputName: "AirPods Pro",
        outputPortType: "BluetoothA2DPOutput",
        isBluetoothA2DP: true,
        inputName: "iPhone 麦克风",
        inputPortType: "MicrophoneBuiltIn",
        isBuiltInMic: true,
        sampleRate: 48_000,
        outputVolume: 0.75
    )

    /// 验证 vDSP FFT 线性互相关的精确峰值位置与归一化幅度（与时域直接内积对照）
    func testLinearCrossCorrelationExactLagAndScale() {
        let sr = 48_000.0
        let chirp = AcousticProbeDSP.makeLogChirp(sampleRate: sr, duration: 0.05, amplitude: 0.8)
        let exactLag = 1_739
        var signal = [Float](repeating: 0, count: exactLag + chirp.count + 2_000)
        for i in 0..<chirp.count {
            signal[exactLag + i] = chirp[i]
        }

        let corr = AcousticProbeDSP.linearCrossCorrelation(signal: signal, template: chirp)
        XCTAssertEqual(corr.count, signal.count - chirp.count + 1)

        var maxIdx = 0
        var maxVal: Float = -Float.greatestFiniteMagnitude
        for (i, v) in corr.enumerated() where v > maxVal {
            maxVal = v
            maxIdx = i
        }
        XCTAssertEqual(maxIdx, exactLag, "FFT 互相关主峰必须精确落在注入延迟样本处")

        let directDot = chirp.reduce(Float(0)) { $0 + $1 * $1 }
        XCTAssertEqual(maxVal, directDot, accuracy: directDot * 0.01, "FFT 互相关幅度归一化应与时域内积一致")
    }

    /// 验证未知蓝牙 A2DP 延迟（237 ms）+ 室内底噪下，联合双峰搜索可锁定精确 520 ms 间隔
    func testStereoDualPeakDetectionWithUnknownBluetoothLatency() {
        let sr = AcousticProbeDSP.defaultSampleRate
        let (leftBuf, rightBuf) = AcousticProbeDSP.makeStereoProbeBuffers(sampleRate: sr, amplitude: 0.88)
        let btLatencySamples = Int((0.237 * sr).rounded())
        let totalSamples = Int((AcousticProbeDSP.totalRecordingDurationSeconds * sr).rounded())

        let muffledRight = applyOnePoleLowPass(rightBuf, cutoffHz: 3_500, sampleRate: sr)
        var rng = SeededPRNG(seed: 42)
        var recorded = [Float](repeating: 0, count: totalSamples)
        for i in 0..<totalSamples {
            recorded[i] = rng.nextGaussian() * 0.005
        }
        for i in 0..<leftBuf.count {
            let dst = btLatencySamples + i
            if dst < totalSamples {
                recorded[dst] += leftBuf[i] * 0.18 + muffledRight[i] * 0.12
            }
        }

        let result = AcousticProbeDSP.analyzeRecording(samples: recorded, sampleRate: sr, route: mockRoute)

        let expectedLeftMs = (0.237 + AcousticProbeDSP.preSilenceSeconds) * 1000.0
        XCTAssertEqual(result.left.arrivalOffsetMs, expectedLeftMs, accuracy: 2.0)
        XCTAssertEqual(result.measuredInterPeakMs, 520.0, accuracy: 2.0)
        XCTAssertGreaterThan(result.left.matchedSNR_dB, 22.0)
        XCTAssertGreaterThan(result.right.matchedSNR_dB, 14.0)
        // 右耳经 3.5kHz 低通（模拟贴枕头闷住），子带匹配频谱倾斜与匹配峰均显著低于敞开的左耳
        XCTAssertGreaterThan(result.left.spectralTilt_dB - result.right.spectralTilt_dB, 5.0)
        XCTAssertGreaterThan(result.left.matchedPeak_dB - result.right.matchedPeak_dB, 5.0)
    }

    /// 验证距离拉远（整体衰减 -6 dB）时，子带匹配频谱倾斜近似保持距离不变性，而贴垫闷音显著拉低倾斜与匹配峰
    func testSpectralTiltInvarianceAcrossDistanceAndSensitivityToMuffling() {
        let sr = AcousticProbeDSP.defaultSampleRate
        let (leftOpen, rightOpen) = AcousticProbeDSP.makeStereoProbeBuffers(sampleRate: sr, amplitude: 0.88)
        let totalSamples = Int((AcousticProbeDSP.totalRecordingDurationSeconds * sr).rounded())
        let delay = Int((0.18 * sr).rounded())

        func simulate(leftGain: Float, rightGain: Float, muffleRight: Bool) -> DualAcousticProbeResult {
            let rSig = muffleRight ? applyOnePoleLowPass(rightOpen, cutoffHz: 3_200, sampleRate: sr) : rightOpen
            var rng = SeededPRNG(seed: 1001)
            var rec = [Float](repeating: 0, count: totalSamples)
            for i in 0..<totalSamples { rec[i] = rng.nextGaussian() * 0.001 }
            for i in 0..<leftOpen.count where delay + i < totalSamples {
                rec[delay + i] += leftOpen[i] * leftGain + rSig[i] * rightGain
            }
            return AcousticProbeDSP.analyzeRecording(samples: rec, sampleRate: sr, route: mockRoute)
        }

        let nearOpen = simulate(leftGain: 0.25, rightGain: 0.25, muffleRight: false)
        let farOpen = simulate(leftGain: 0.125, rightGain: 0.125, muffleRight: false)
        let nearMuffled = simulate(leftGain: 0.25, rightGain: 0.25, muffleRight: true)

        XCTAssertEqual(nearOpen.right.matchedPeak_dB - farOpen.right.matchedPeak_dB, 6.0, accuracy: 0.8)
        XCTAssertEqual(nearOpen.right.spectralTilt_dB, farOpen.right.spectralTilt_dB, accuracy: 0.8)
        XCTAssertGreaterThan(nearOpen.right.spectralTilt_dB - nearMuffled.right.spectralTilt_dB, 6.0)
    }

    /// 验证主耳 IMU 真值锚点补偿：即便实抛比校准时远一倍，仍能准确识别副耳正反面（含反向极性校准）
    func testSecondaryClassifierWithPrimaryIMUAnchorCompensatesDistanceShift() {
        let cal = AcousticCalibrationProfile(
            leftFlatUp: EarbudAcousticBaseline(spectralTilt_dB: 4.0, matchedPeak_dB: -36.0, totalEnergy_dB: -35.0, matchedSNR_dB: 26),
            leftConvexUp: EarbudAcousticBaseline(spectralTilt_dB: -8.5, matchedPeak_dB: -48.0, totalEnergy_dB: -47.0, matchedSNR_dB: 16),
            rightFlatUp: EarbudAcousticBaseline(spectralTilt_dB: 3.5, matchedPeak_dB: -36.5, totalEnergy_dB: -35.5, matchedSNR_dB: 25),
            rightConvexUp: EarbudAcousticBaseline(spectralTilt_dB: -9.0, matchedPeak_dB: -48.5, totalEnergy_dB: -47.5, matchedSNR_dB: 15)
        )
        XCTAssertEqual(cal.overallQuality, .strong)

        // 实抛位置更远（两只耳机匹配峰整体跌了 6 dB），主耳(左)=flatUp，副耳(右)=flatUp
        let shiftedProbe = DualAcousticProbeResult(
            timestamp: Date(),
            route: mockRoute,
            left: EarbudAcousticMetrics(
                side: .left, arrivalOffsetMs: 280, matchedSNR_dB: 20, matchedPeak_dB: -42.0,
                lowBandEnergy_dB: -44, midBandEnergy_dB: -42, highBandEnergy_dB: -40.2,
                totalEnergy_dB: -41.0, spectralTilt_dB: 3.8, noiseFloor_dB: -75
            ),
            right: EarbudAcousticMetrics(
                side: .right, arrivalOffsetMs: 800, matchedSNR_dB: 19, matchedPeak_dB: -42.5,
                lowBandEnergy_dB: -44.5, midBandEnergy_dB: -42.5, highBandEnergy_dB: -41.2,
                totalEnergy_dB: -41.5, spectralTilt_dB: 3.3, noiseFloor_dB: -75
            ),
            measuredInterPeakMs: 520.0,
            expectedInterPeakMs: 520.0
        )

        let pred = AcousticProbeDSP.classifySecondaryEarbud(
            probe: shiftedProbe,
            calibration: cal,
            primarySide: .left,
            primaryIMUFace: .flatUp
        )

        XCTAssertEqual(pred.targetSide, .right)
        XCTAssertEqual(pred.predictedFace, .flatUp)
        XCTAssertTrue(pred.usedPrimaryAnchor)
        XCTAssertTrue(pred.isReliable)
        XCTAssertGreaterThan(pred.confidence, 0.80)

        // 反向极性测试
        let invertedCal = AcousticCalibrationProfile(
            leftFlatUp: cal.leftConvexUp,
            leftConvexUp: cal.leftFlatUp,
            rightFlatUp: cal.rightConvexUp,
            rightConvexUp: cal.rightFlatUp
        )
        let predInv = AcousticProbeDSP.classifySecondaryEarbud(
            probe: shiftedProbe,
            calibration: invertedCal,
            primarySide: .left,
            primaryIMUFace: .convexUp
        )
        XCTAssertEqual(predInv.predictedFace, .convexUp)
        XCTAssertTrue(predInv.isReliable)
    }

    /// 回归测试（复现 iPhone Air 真机实测工况）：主耳敞开强锁定（25 dB），副耳出音孔朝下被软垫捂住导致 SNR 仅 9.5 dB，
    /// 必须可靠判定为被捂住一面（不误拒而迫使用户掷第二次）
    func testMuffledSecondaryEarbudWithLowSNRAcceptedWhenPrimaryLocks() {
        let cal = AcousticCalibrationProfile(
            leftFlatUp: EarbudAcousticBaseline(spectralTilt_dB: 6.0, matchedPeak_dB: -38.0, totalEnergy_dB: -38.0, matchedSNR_dB: 22),
            leftConvexUp: EarbudAcousticBaseline(spectralTilt_dB: -10.0, matchedPeak_dB: -53.0, totalEnergy_dB: -53.0, matchedSNR_dB: 10),
            rightFlatUp: EarbudAcousticBaseline(spectralTilt_dB: -11.0, matchedPeak_dB: -52.0, totalEnergy_dB: -52.0, matchedSNR_dB: 11),
            rightConvexUp: EarbudAcousticBaseline(spectralTilt_dB: 8.0, matchedPeak_dB: -35.0, totalEnergy_dB: -35.0, matchedSNR_dB: 25)
        )

        let realThrowProbe = DualAcousticProbeResult(
            timestamp: Date(),
            route: mockRoute,
            left: EarbudAcousticMetrics(
                side: .left, arrivalOffsetMs: 260, matchedSNR_dB: 9.5, matchedPeak_dB: -54.0,
                lowBandEnergy_dB: -50, midBandEnergy_dB: -55, highBandEnergy_dB: -61,
                totalEnergy_dB: -53.5, spectralTilt_dB: -11.0, noiseFloor_dB: -70
            ),
            right: EarbudAcousticMetrics(
                side: .right, arrivalOffsetMs: 781, matchedSNR_dB: 24.8, matchedPeak_dB: -36.0,
                lowBandEnergy_dB: -41, midBandEnergy_dB: -36, highBandEnergy_dB: -33,
                totalEnergy_dB: -35.5, spectralTilt_dB: 8.0, noiseFloor_dB: -70
            ),
            measuredInterPeakMs: 521.0,
            expectedInterPeakMs: 520.0
        )

        let pred = AcousticProbeDSP.classifySecondaryEarbud(
            probe: realThrowProbe,
            calibration: cal,
            primarySide: .right,
            primaryIMUFace: .convexUp
        )

        XCTAssertEqual(pred.targetSide, .left)
        XCTAssertEqual(pred.predictedFace, .convexUp)
        XCTAssertTrue(pred.isReliable, "主耳精确锁定 + 副耳落入捂音基线时不应被误拒")
    }

    /// 验证纯环境噪音下（未听到任何一只耳机探测音）诚实标记为不可靠
    func testPureNoiseReportsUnreliable() {
        let sr = AcousticProbeDSP.defaultSampleRate
        let count = Int((AcousticProbeDSP.totalRecordingDurationSeconds * sr).rounded())
        var rng = SeededPRNG(seed: 999)
        var noise = [Float](repeating: 0, count: count)
        for i in 0..<count { noise[i] = rng.nextGaussian() * 0.02 }

        let probe = AcousticProbeDSP.analyzeRecording(samples: noise, sampleRate: sr, route: mockRoute)
        let cal = AcousticCalibrationProfile(
            leftFlatUp: EarbudAcousticBaseline(spectralTilt_dB: 4, matchedPeak_dB: -36, totalEnergy_dB: -36, matchedSNR_dB: 25),
            leftConvexUp: EarbudAcousticBaseline(spectralTilt_dB: -9, matchedPeak_dB: -49, totalEnergy_dB: -49, matchedSNR_dB: 14),
            rightFlatUp: EarbudAcousticBaseline(spectralTilt_dB: 4, matchedPeak_dB: -36, totalEnergy_dB: -36, matchedSNR_dB: 25),
            rightConvexUp: EarbudAcousticBaseline(spectralTilt_dB: -9, matchedPeak_dB: -49, totalEnergy_dB: -49, matchedSNR_dB: 14)
        )
        let pred = AcousticProbeDSP.classifySecondaryEarbud(
            probe: probe,
            calibration: cal,
            primarySide: .left,
            primaryIMUFace: .flatUp
        )
        XCTAssertFalse(pred.isReliable)
    }

    // MARK: - 确定性测试辅助
    private func applyOnePoleLowPass(_ samples: [Float], cutoffHz: Double, sampleRate: Double) -> [Float] {
        let rc = 1.0 / (2.0 * Double.pi * cutoffHz)
        let dt = 1.0 / sampleRate
        let alpha = Float(dt / (rc + dt))
        var out = [Float](repeating: 0, count: samples.count)
        var y: Float = 0
        for i in 0..<samples.count {
            y += alpha * (samples[i] - y)
            out[i] = y
        }
        return out
    }

    private struct SeededPRNG {
        var state: UInt64
        init(seed: UInt64) { self.state = seed }

        mutating func nextUniform() -> Float {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let v = Double((state >> 11) & 0x1FFFFF) / Double(0x200000)
            return Float(max(1e-6, min(1.0 - 1e-6, v)))
        }

        mutating func nextGaussian() -> Float {
            let u1 = nextUniform()
            let u2 = nextUniform()
            return sqrt(-2.0 * log(u1)) * cos(2.0 * Float.pi * u2)
        }
    }
}
