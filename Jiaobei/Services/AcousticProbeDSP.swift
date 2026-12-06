import Accelerate
import Foundation

/// 双耳声学感知纯 DSP 引擎（Accelerate / vDSP 实现，无硬件依赖，完全确定性可测）
///
/// 物理原理：
/// 1. 通过蓝牙 A2DP 立体声向 **左耳** 和 **右耳** 按固定时间间隔（520 ms）分别播放 1.8–14.5 kHz 对数扫频探测音；
/// 2. iPhone 机身麦克风以 48 kHz 同步录制单声道信号；
/// 3. 利用 FFT 匹配滤波互相关联合搜索间隔为 520 ms 的双峰，自动消除蓝牙 A2DP 未知传输延迟；
/// 4. 对锁定的左/右耳窗分别计算 **抗噪匹配滤波峰值幅度 (`matchedPeak_dB`)** 与 **子带匹配滤波频谱倾斜 (`HF 8–14.5 kHz - LF 1.8–4.5 kHz`)**；
/// 5. 结合正反面校准基线与主耳 IMU 真值同抛锚点补偿，判定副耳的朝向（平面朝上 / 凸面朝上）。
///    当副耳出音孔朝下被软垫捂住导致回声变弱时，依靠主耳精确锁定的 +520 ms 时刻仍能准确识别为「被捂住」一面，不会被误判为无信号。
enum AcousticProbeDSP {
    // MARK: - 探测波形参数（经真机实测基线调优：0.88 幅值 + 0.30s 扫频，相比初版净增 +5.6 dB SNR）
    static let defaultSampleRate: Double = 48_000
    static let chirpStartHz: Double = 1_800
    static let chirpEndHz: Double = 14_500
    static let chirpDurationSeconds: Double = 0.30
    static let preSilenceSeconds: Double = 0.10
    static let interChirpGapSeconds: Double = 0.22
    static let postSilenceSeconds: Double = 0.24
    /// 左耳起点到右耳起点的精确时间间隔（0.30 + 0.22 = 0.52 s）
    static let interPeakSpacingSeconds: Double = chirpDurationSeconds + interChirpGapSeconds
    /// 总播放时长（1.16 s）
    static let totalPlaybackDurationSeconds: Double =
        preSilenceSeconds + chirpDurationSeconds + interChirpGapSeconds + chirpDurationSeconds + postSilenceSeconds
    /// 录音总时长（1.74 s，为蓝牙 A2DP 100–350 ms 播放延迟留足余量）
    static let totalRecordingDurationSeconds: Double = totalPlaybackDurationSeconds + 0.58
    /// 离耳探测幅值（0.88 线性峰值，兼顾远距软垫信噪比与削波余量）
    static let defaultAmplitude: Float = 0.88

    // 频段边界（Hz）
    static let lowBandRange: ClosedRange<Double> = 1_800...4_500
    static let midBandRange: ClosedRange<Double> = 4_500...8_000
    static let highBandRange: ClosedRange<Double> = 8_000...14_500

    // MARK: - 波形生成
    /// 生成带 12 ms 汉宁窗淡入淡出的对数扫频正弦波（Exponential Chirp）
    static func makeLogChirp(
        sampleRate: Double = defaultSampleRate,
        duration: Double = chirpDurationSeconds,
        fStart: Double = chirpStartHz,
        fEnd: Double = chirpEndHz,
        amplitude: Float = defaultAmplitude
    ) -> [Float] {
        let count = max(64, Int((duration * sampleRate).rounded()))
        var out = [Float](repeating: 0, count: count)
        let ratio = fEnd / fStart
        let lnRatio = log(ratio)
        let k = 2.0 * Double.pi * fStart * duration / lnRatio
        let fadeSamples = max(1, min(count / 6, Int((0.012 * sampleRate).rounded())))

        for i in 0..<count {
            let t = Double(i) / sampleRate
            let phase = k * (exp(t * lnRatio / duration) - 1.0)
            var env = 1.0
            if i < fadeSamples {
                env = 0.5 * (1.0 - cos(Double.pi * Double(i) / Double(fadeSamples)))
            } else if i >= count - fadeSamples {
                let tail = count - 1 - i
                env = 0.5 * (1.0 - cos(Double.pi * Double(tail) / Double(fadeSamples)))
            }
            out[i] = amplitude * Float(env * sin(phase))
        }
        return out
    }

    /// 生成左右耳严格分离的立体声探测缓冲（左声道仅在 t=0.10s 发声，右声道仅在 t=0.62s 发声）
    static func makeStereoProbeBuffers(
        sampleRate: Double = defaultSampleRate,
        amplitude: Float = defaultAmplitude
    ) -> (left: [Float], right: [Float]) {
        let totalSamples = Int((totalPlaybackDurationSeconds * sampleRate).rounded())
        let preSamples = Int((preSilenceSeconds * sampleRate).rounded())
        let spacingSamples = Int((interPeakSpacingSeconds * sampleRate).rounded())
        let chirp = makeLogChirp(sampleRate: sampleRate, amplitude: amplitude)

        var left = [Float](repeating: 0, count: totalSamples)
        var right = [Float](repeating: 0, count: totalSamples)

        for i in 0..<chirp.count {
            if preSamples + i < totalSamples {
                left[preSamples + i] = chirp[i]
            }
            let rightIdx = preSamples + spacingSamples + i
            if rightIdx < totalSamples {
                right[rightIdx] = chirp[i]
            }
        }
        return (left, right)
    }

    // MARK: - FFT 线性互相关（vDSP）
    /// 计算 `R[lag] = Σ_{n=0}^{L-1} signal[lag + n] * template[n]`，返回有效滞后 `0 ..< max(1, signal.count - template.count + 1)`
    static func linearCrossCorrelation(signal: [Float], template: [Float]) -> [Float] {
        guard !signal.isEmpty, !template.isEmpty, signal.count >= template.count else {
            return []
        }

        let validLength = signal.count - template.count + 1
        let minFFTSize = signal.count + template.count
        var log2n: vDSP_Length = 1
        while (1 << log2n) < minFFTSize {
            log2n += 1
        }
        let fftSize = 1 << log2n
        let halfSize = fftSize / 2

        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return [Float](repeating: 0, count: validLength)
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        var paddedSignal = [Float](repeating: 0, count: fftSize)
        paddedSignal.replaceSubrange(0..<signal.count, with: signal)

        var paddedTemplate = [Float](repeating: 0, count: fftSize)
        paddedTemplate.replaceSubrange(0..<template.count, with: template)

        var sigReal = [Float](repeating: 0, count: halfSize)
        var sigImag = [Float](repeating: 0, count: halfSize)
        var tplReal = [Float](repeating: 0, count: halfSize)
        var tplImag = [Float](repeating: 0, count: halfSize)
        var prodReal = [Float](repeating: 0, count: halfSize)
        var prodImag = [Float](repeating: 0, count: halfSize)

        var outBuffer = [Float](repeating: 0, count: fftSize)

        sigReal.withUnsafeMutableBufferPointer { sr in
            sigImag.withUnsafeMutableBufferPointer { si in
                tplReal.withUnsafeMutableBufferPointer { tr in
                    tplImag.withUnsafeMutableBufferPointer { ti in
                        prodReal.withUnsafeMutableBufferPointer { pr in
                            prodImag.withUnsafeMutableBufferPointer { pi in
                                var sigSplit = DSPSplitComplex(realp: sr.baseAddress!, imagp: si.baseAddress!)
                                var tplSplit = DSPSplitComplex(realp: tr.baseAddress!, imagp: ti.baseAddress!)
                                var prodSplit = DSPSplitComplex(realp: pr.baseAddress!, imagp: pi.baseAddress!)

                                paddedSignal.withUnsafeBytes { raw in
                                    let complexPtr = raw.bindMemory(to: DSPComplex.self)
                                    vDSP_ctoz(complexPtr.baseAddress!, 2, &sigSplit, 1, vDSP_Length(halfSize))
                                }
                                paddedTemplate.withUnsafeBytes { raw in
                                    let complexPtr = raw.bindMemory(to: DSPComplex.self)
                                    vDSP_ctoz(complexPtr.baseAddress!, 2, &tplSplit, 1, vDSP_Length(halfSize))
                                }

                                vDSP_fft_zrip(fftSetup, &sigSplit, 1, log2n, FFTDirection(kFFTDirection_Forward))
                                vDSP_fft_zrip(fftSetup, &tplSplit, 1, log2n, FFTDirection(kFFTDirection_Forward))

                                let dcProd = sigSplit.realp[0] * tplSplit.realp[0]
                                let nyqProd = sigSplit.imagp[0] * tplSplit.imagp[0]

                                // X * conj(H) -> 传入 A=tplSplit, B=sigSplit, conjugate=-1 计算 conj(A)*B
                                vDSP_zvmul(&tplSplit, 1, &sigSplit, 1, &prodSplit, 1, vDSP_Length(halfSize), -1)
                                prodSplit.realp[0] = dcProd
                                prodSplit.imagp[0] = nyqProd

                                vDSP_fft_zrip(fftSetup, &prodSplit, 1, log2n, FFTDirection(kFFTDirection_Inverse))

                                outBuffer.withUnsafeMutableBytes { raw in
                                    let complexPtr = raw.bindMemory(to: DSPComplex.self)
                                    vDSP_ztoc(&prodSplit, 1, complexPtr.baseAddress!, 2, vDSP_Length(halfSize))
                                }
                            }
                        }
                    }
                }
            }
        }

        // vDSP_fft_zrip 前向放大 2x（两次共 4x），逆向放大 N x（总缩放 = 4 * fftSize）
        var scale = 1.0 / Float(4 * fftSize)
        vDSP_vsmul(outBuffer, 1, &scale, &outBuffer, 1, vDSP_Length(validLength))

        return Array(outBuffer[0..<validLength])
    }

    // MARK: - 联合双峰定位与抗噪子带匹配分析
    static func analyzeRecording(
        samples: [Float],
        sampleRate: Double,
        route: AcousticRouteSnapshot,
        timestamp: Date = Date()
    ) -> DualAcousticProbeResult {
        let chirp = makeLogChirp(sampleRate: sampleRate, amplitude: 1.0)
        let unitChirp = normalizeUnitEnergy(chirp)

        let spacingSamples = Int((interPeakSpacingSeconds * sampleRate).rounded())
        let xcorr = linearCrossCorrelation(signal: samples, template: unitChirp)

        let expectedMs = interPeakSpacingSeconds * 1000.0
        guard xcorr.count > spacingSamples + 64 else {
            return DualAcousticProbeResult(
                timestamp: timestamp,
                route: route,
                left: zeroMetrics(side: .left),
                right: zeroMetrics(side: .right),
                measuredInterPeakMs: 0,
                expectedInterPeakMs: expectedMs
            )
        }

        var absCorr = [Float](repeating: 0, count: xcorr.count)
        vDSP_vabs(xcorr, 1, &absCorr, 1, vDSP_Length(xcorr.count))

        // 2 ms 分桶加速粗搜
        let binSize = max(1, Int((0.002 * sampleRate).rounded()))
        let numBins = absCorr.count / binSize
        var binPeaks = [Float](repeating: 0, count: numBins)
        for b in 0..<numBins {
            let start = b * binSize
            let end = min(absCorr.count, start + binSize)
            var peak: Float = 0
            absCorr.withUnsafeBufferPointer { ptr in
                vDSP_maxv(ptr.baseAddress! + start, 1, &peak, vDSP_Length(end - start))
            }
            binPeaks[b] = peak
        }

        let spacingBins = Int((interPeakSpacingSeconds * sampleRate / Double(binSize)).rounded())
        let jitterBins = max(2, Int((0.012 * sampleRate / Double(binSize)).rounded()))

        var bestBinL = 0
        var bestScore: Float = -1
        let maxBinL = max(0, numBins - spacingBins - 1)
        for bL in 0...maxBinL {
            let pL = binPeaks[bL]
            let rLo = max(0, bL + spacingBins - jitterBins)
            let rHi = min(numBins - 1, bL + spacingBins + jitterBins)
            var pR: Float = 0
            for bR in rLo...rHi {
                if binPeaks[bR] > pR { pR = binPeaks[bR] }
            }
            let score = pL + pR + 0.25 * min(pL, pR)
            if score > bestScore {
                bestScore = score
                bestBinL = bL
            }
        }

        let fineWindow = max(binSize * 3, Int((0.012 * sampleRate).rounded()))
        let leftLo = max(0, bestBinL * binSize - fineWindow)
        let leftHi = min(absCorr.count - 1, bestBinL * binSize + fineWindow)
        var (peakIdxL, peakValL) = argMax(in: absCorr, range: leftLo...leftHi)

        let nominalR = peakIdxL + spacingSamples
        let fineWindowR = Int((0.014 * sampleRate).rounded())
        let rightLo = max(0, min(absCorr.count - 1, nominalR - fineWindowR))
        let rightHi = max(rightLo, min(absCorr.count - 1, nominalR + fineWindowR))
        let (peakIdxR, peakValR) = argMax(in: absCorr, range: rightLo...rightHi)

        // 若右耳极强而左耳被捂住很弱，以右耳精确峰值反推左耳精确窗口（±6 ms 精搜）防止左耳锁偏
        if peakValR > peakValL * 2.2 {
            let revNominalL = peakIdxR - spacingSamples
            let revWin = Int((0.006 * sampleRate).rounded())
            let revLo = max(0, min(absCorr.count - 1, revNominalL - revWin))
            let revHi = max(revLo, min(absCorr.count - 1, revNominalL + revWin))
            (peakIdxL, peakValL) = argMax(in: absCorr, range: revLo...revHi)
        }

        let excludeHalf = Int((0.045 * sampleRate).rounded())
        let corrNoiseRMS = estimateCorrelationNoiseRMS(
            absCorr: absCorr,
            excludeRanges: [
                max(0, peakIdxL - excludeHalf)...min(absCorr.count - 1, peakIdxL + excludeHalf),
                max(0, peakIdxR - excludeHalf)...min(absCorr.count - 1, peakIdxR + excludeHalf)
            ]
        )

        let snrL = 20.0 * log10f(max(peakValL, 1e-9) / max(corrNoiseRMS, 1e-9))
        let snrR = 20.0 * log10f(max(peakValR, 1e-9) / max(corrNoiseRMS, 1e-9))

        let subTemplates = makeSubbandChirpTemplates(fullChirp: chirp, sampleRate: sampleRate)

        let noiseSegment = selectNoiseSegment(
            samples: samples,
            sampleRate: sampleRate,
            leftOnset: peakIdxL,
            rightOnset: peakIdxR,
            chirpLength: unitChirp.count
        )
        let noiseRMS = rms(noiseSegment)

        let metricsL = buildMatchedMetrics(
            side: .left,
            onset: peakIdxL,
            peakVal: peakValL,
            snrDB: snrL,
            samples: samples,
            sampleRate: sampleRate,
            chirpLength: unitChirp.count,
            subTemplates: subTemplates,
            noiseRMS: noiseRMS
        )
        let metricsR = buildMatchedMetrics(
            side: .right,
            onset: peakIdxR,
            peakVal: peakValR,
            snrDB: snrR,
            samples: samples,
            sampleRate: sampleRate,
            chirpLength: unitChirp.count,
            subTemplates: subTemplates,
            noiseRMS: noiseRMS
        )

        let measuredInterPeakMs = Double(peakIdxR - peakIdxL) / sampleRate * 1000.0

        return DualAcousticProbeResult(
            timestamp: timestamp,
            route: route,
            left: metricsL,
            right: metricsR,
            measuredInterPeakMs: measuredInterPeakMs,
            expectedInterPeakMs: expectedMs
        )
    }

    // MARK: - 副耳朝向分类器（主耳 IMU 真值同抛锚点补偿 + 支持低 SNR 捂音面判定）
    static func classifySecondaryEarbud(
        probe: DualAcousticProbeResult,
        calibration: AcousticCalibrationProfile,
        primarySide: EarbudSide,
        primaryIMUFace: CupFace?
    ) -> AcousticFacePrediction {
        let targetSide = primarySide.opposite
        let targetMetrics = probe.metrics(for: targetSide)
        let primaryMetrics = probe.metrics(for: primarySide)

        guard let flatCal = calibration.baseline(for: targetSide, face: .flatUp),
              let convexCal = calibration.baseline(for: targetSide, face: .convexUp) else {
            return AcousticFacePrediction(
                targetSide: targetSide,
                predictedFace: .flatUp,
                confidence: 0.5,
                marginDB: 0,
                targetSNR_dB: targetMetrics.matchedSNR_dB,
                usedPrimaryAnchor: false,
                anchorEnergyShiftDB: 0,
                anchorTiltShiftDB: 0,
                isReliable: false,
                reason: "尚未完成双耳声学正反面校准"
            )
        }

        // 若主耳有明确 IMU 真值且本次声学探测主耳锁住了清晰信号，利用主耳计算同抛距离/环境衰减偏移
        var usedAnchor = false
        var anchorPeakShift: Float = 0
        var anchorTiltShift: Float = 0

        if let imuFace = primaryIMUFace,
           (imuFace == .flatUp || imuFace == .convexUp),
           primarySide != .unknown,
           let primaryCal = calibration.baseline(for: primarySide, face: imuFace),
           primaryMetrics.hasUsableSignal {
            anchorPeakShift = clamp(primaryMetrics.matchedPeak_dB - primaryCal.matchedPeak_dB, min: -14, max: 14) * 0.65
            anchorTiltShift = clamp(primaryMetrics.spectralTilt_dB - primaryCal.spectralTilt_dB, min: -10, max: 10) * 0.40
            usedAnchor = true
        }

        let adjTilt = targetMetrics.spectralTilt_dB - anchorTiltShift
        let adjPeak = targetMetrics.matchedPeak_dB - anchorPeakShift

        let wTilt: Float = usedAnchor ? 0.42 : 0.48
        let wPeak: Float = usedAnchor ? 0.58 : 0.52

        let fFlatT = wTilt * flatCal.spectralTilt_dB
        let fFlatP = wPeak * flatCal.matchedPeak_dB
        let fConvT = wTilt * convexCal.spectralTilt_dB
        let fConvP = wPeak * convexCal.matchedPeak_dB

        let diffT = fFlatT - fConvT
        let diffP = fFlatP - fConvP
        let separation = sqrt(diffT * diffT + diffP * diffP)

        guard separation >= 0.30 else {
            return AcousticFacePrediction(
                targetSide: targetSide,
                predictedFace: .flatUp,
                confidence: 0.5,
                marginDB: 0,
                targetSNR_dB: targetMetrics.matchedSNR_dB,
                usedPrimaryAnchor: usedAnchor,
                anchorEnergyShiftDB: anchorPeakShift,
                anchorTiltShiftDB: anchorTiltShift,
                isReliable: false,
                reason: "校准基线的正反面声学差异几乎为零（\(String(format: "%.1f", separation)) dB），请重新校准"
            )
        }

        let midT = 0.5 * (fFlatT + fConvT)
        let midP = 0.5 * (fFlatP + fConvP)
        let uT = diffT / separation
        let uP = diffP / separation

        let obsT = wTilt * adjTilt
        let obsP = wPeak * adjPeak
        let marginDB = (obsT - midT) * uT + (obsP - midP) * uP
        let predictedFace: CupFace = marginDB >= 0 ? .flatUp : .convexUp

        let halfSep = max(0.8, separation * 0.5)
        let normalized = Double(abs(marginDB) / halfSep)
        let confidence = min(0.99, max(0.50, 0.50 + 0.49 * tanh(normalized * 1.15)))

        // 物理判定门限：
        // 1. 纯白噪下双耳最高峰均低于 ~13.8 dB；
        // 2. 真实双抛时，若主耳锁定清晰（>= 14.5 dB）且副耳刚好出音孔朝下被软垫捂住，
        //    副耳回声变弱（如 8–12 dB）本身正是「被捂住」那一面的物理特征，不能误拒！
        let louderCalFace: CupFace = flatCal.matchedPeak_dB >= convexCal.matchedPeak_dB ? .flatUp : .convexUp
        let predictedIsMuffledFace = (predictedFace != louderCalFace)
        let maxPairSNR = max(probe.left.matchedSNR_dB, probe.right.matchedSNR_dB)
        let timingOK = probe.interPeakErrorMs <= 22.0

        let signalOK: Bool
        if targetMetrics.matchedSNR_dB >= 14.5 {
            signalOK = true
        } else if primaryMetrics.matchedSNR_dB >= 14.5 && timingOK && predictedIsMuffledFace {
            signalOK = true
        } else if maxPairSNR >= 14.0 && targetMetrics.matchedSNR_dB >= 11.5 && timingOK {
            signalOK = true
        } else {
            signalOK = false
        }

        let sepOK = separation >= 1.4
        let isReliable = signalOK && timingOK && sepOK && abs(marginDB) >= 0.35

        let reason: String
        if !signalOK {
            reason = "双耳探测信噪比偏低（\(targetSide.displayName) \(String(format: "%.1f", targetMetrics.matchedSNR_dB)) dB / 主耳 \(String(format: "%.1f", primaryMetrics.matchedSNR_dB)) dB），请靠近手机或调高音量"
        } else if !timingOK {
            reason = "左右耳峰间隔偏差较大（实测 \(Int(probe.measuredInterPeakMs.rounded())) ms），疑似环境杂音干扰"
        } else if !sepOK {
            reason = "校准基线分离度偏低（\(String(format: "%.1f", separation)) dB），建议重新校准"
        } else if usedAnchor {
            reason = "主耳\(primarySide.displayName)真值锚点补偿 · 裕度 \(String(format: "%+.1f", marginDB)) dB"
        } else {
            reason = "独立声学判定 · 裕度 \(String(format: "%+.1f", marginDB)) dB"
        }

        return AcousticFacePrediction(
            targetSide: targetSide,
            predictedFace: predictedFace,
            confidence: confidence,
            marginDB: marginDB,
            targetSNR_dB: targetMetrics.matchedSNR_dB,
            usedPrimaryAnchor: usedAnchor,
            anchorEnergyShiftDB: anchorPeakShift,
            anchorTiltShiftDB: anchorTiltShift,
            isReliable: isReliable,
            reason: reason
        )
    }

    // MARK: - 抗噪子带匹配模板与特征构建
    private struct SubbandChirpTemplates {
        let lowRange: Range<Int>
        let lowUnit: [Float]
        let midRange: Range<Int>
        let midUnit: [Float]
        let highRange: Range<Int>
        let highUnit: [Float]
    }

    private static func makeSubbandChirpTemplates(fullChirp: [Float], sampleRate: Double) -> SubbandChirpTemplates {
        let n = fullChirp.count
        let lnTotal = log(chirpEndHz / chirpStartHz)
        func indexForFreq(_ hz: Double) -> Int {
            let frac = max(0.0, min(1.0, log(hz / chirpStartHz) / lnTotal))
            return max(0, min(n, Int((frac * Double(n)).rounded())))
        }

        let i0 = 0
        let iLowEnd = max(32, indexForFreq(lowBandRange.upperBound))
        let iMidEnd = max(iLowEnd + 32, indexForFreq(midBandRange.upperBound))
        let iHighEnd = n

        func windowedUnit(_ range: Range<Int>) -> [Float] {
            var seg = Array(fullChirp[range])
            let fade = max(1, min(seg.count / 8, Int((0.006 * sampleRate).rounded())))
            for i in 0..<fade {
                let w = Float(0.5 * (1.0 - cos(Double.pi * Double(i) / Double(fade))))
                seg[i] *= w
                seg[seg.count - 1 - i] *= w
            }
            return normalizeUnitEnergy(seg)
        }

        let lowR = i0..<iLowEnd
        let midR = iLowEnd..<iMidEnd
        let highR = iMidEnd..<iHighEnd
        return SubbandChirpTemplates(
            lowRange: lowR,
            lowUnit: windowedUnit(lowR),
            midRange: midR,
            midUnit: windowedUnit(midR),
            highRange: highR,
            highUnit: windowedUnit(highR)
        )
    }

    private static func localMatchedPeak(
        samples: [Float],
        nominalStart: Int,
        template: [Float],
        searchHalfSamples: Int
    ) -> Float {
        guard !template.isEmpty else { return 1e-9 }
        let lo = max(0, nominalStart - searchHalfSamples)
        let hi = min(samples.count - template.count, nominalStart + searchHalfSamples)
        guard lo <= hi else { return 1e-9 }

        var best: Float = 0
        samples.withUnsafeBufferPointer { sPtr in
            template.withUnsafeBufferPointer { tPtr in
                let sBase = sPtr.baseAddress!
                let tBase = tPtr.baseAddress!
                let len = vDSP_Length(template.count)
                var dot: Float = 0
                for offset in lo...hi {
                    vDSP_dotpr(sBase + offset, 1, tBase, 1, &dot, len)
                    let mag = abs(dot)
                    if mag > best { best = mag }
                }
            }
        }
        return max(best, 1e-9)
    }

    private static func buildMatchedMetrics(
        side: EarbudSide,
        onset: Int,
        peakVal: Float,
        snrDB: Float,
        samples: [Float],
        sampleRate: Double,
        chirpLength: Int,
        subTemplates: SubbandChirpTemplates,
        noiseRMS: Float
    ) -> EarbudAcousticMetrics {
        let searchHalf = max(8, Int((0.0025 * sampleRate).rounded()))

        let lowPeak = localMatchedPeak(
            samples: samples,
            nominalStart: onset + subTemplates.lowRange.lowerBound,
            template: subTemplates.lowUnit,
            searchHalfSamples: searchHalf
        )
        let midPeak = localMatchedPeak(
            samples: samples,
            nominalStart: onset + subTemplates.midRange.lowerBound,
            template: subTemplates.midUnit,
            searchHalfSamples: searchHalf
        )
        let highPeak = localMatchedPeak(
            samples: samples,
            nominalStart: onset + subTemplates.highRange.lowerBound,
            template: subTemplates.highUnit,
            searchHalfSamples: searchHalf
        )

        let fullPeakNorm = max(peakVal / sqrt(Float(max(1, chirpLength))), 1e-9)
        let lowNorm = max(lowPeak / sqrt(Float(max(1, subTemplates.lowUnit.count))), 1e-9)
        let midNorm = max(midPeak / sqrt(Float(max(1, subTemplates.midUnit.count))), 1e-9)
        let highNorm = max(highPeak / sqrt(Float(max(1, subTemplates.highUnit.count))), 1e-9)

        let matchedPeakDB = 20.0 * log10f(fullPeakNorm)
        let lowDB = 20.0 * log10f(lowNorm)
        let midDB = 20.0 * log10f(midNorm)
        let highDB = 20.0 * log10f(highNorm)
        let totalDB = 10.0 * log10f(max(lowNorm * lowNorm + midNorm * midNorm + highNorm * highNorm, 1e-18))
        let tiltDB = highDB - lowDB
        let noiseDB = 20.0 * log10f(max(noiseRMS, 1e-9))

        return EarbudAcousticMetrics(
            side: side,
            arrivalOffsetMs: Double(onset) / sampleRate * 1000.0,
            matchedSNR_dB: snrDB.isFinite ? snrDB : -60,
            matchedPeak_dB: matchedPeakDB,
            lowBandEnergy_dB: lowDB,
            midBandEnergy_dB: midDB,
            highBandEnergy_dB: highDB,
            totalEnergy_dB: totalDB,
            spectralTilt_dB: tiltDB,
            noiseFloor_dB: noiseDB
        )
    }

    // MARK: - 统计与数组辅助
    private static func normalizeUnitEnergy(_ input: [Float]) -> [Float] {
        var energy: Float = 0
        vDSP_svesq(input, 1, &energy, vDSP_Length(input.count))
        var inv = 1.0 / max(sqrt(energy), 1e-6)
        var out = [Float](repeating: 0, count: input.count)
        vDSP_vsmul(input, 1, &inv, &out, 1, vDSP_Length(input.count))
        return out
    }

    private static func rms(_ input: [Float]) -> Float {
        guard !input.isEmpty else { return 1e-9 }
        var sumSq: Float = 0
        vDSP_svesq(input, 1, &sumSq, vDSP_Length(input.count))
        return sqrt(sumSq / Float(input.count))
    }

    private static func selectNoiseSegment(
        samples: [Float],
        sampleRate: Double,
        leftOnset: Int,
        rightOnset: Int,
        chirpLength: Int
    ) -> [Float] {
        let desired = Int((0.10 * sampleRate).rounded())
        let guardMargin = Int((0.025 * sampleRate).rounded())

        if leftOnset > desired + guardMargin {
            return Array(samples[0..<(leftOnset - guardMargin)])
        }
        let gapStart = leftOnset + chirpLength + guardMargin
        let gapEnd = rightOnset - guardMargin
        if gapEnd - gapStart >= 1024 {
            return Array(samples[gapStart..<gapEnd])
        }
        let tailStart = rightOnset + chirpLength + guardMargin
        if samples.count - tailStart >= 1024 {
            return Array(samples[tailStart..<samples.count])
        }
        return Array(samples.prefix(min(1024, samples.count)))
    }

    private static func estimateCorrelationNoiseRMS(
        absCorr: [Float],
        excludeRanges: [ClosedRange<Int>]
    ) -> Float {
        let stride = max(1, absCorr.count / 2000)
        var values: [Float] = []
        values.reserveCapacity(2000)

        var idx = 0
        while idx < absCorr.count {
            let excluded = excludeRanges.contains { $0.contains(idx) }
            if !excluded {
                values.append(absCorr[idx])
            }
            idx += stride
        }

        guard !values.isEmpty else { return 1e-6 }
        values.sort()
        let median = values[values.count / 2]
        return max(median / 0.6745, 1e-9)
    }

    private static func argMax(in array: [Float], range: ClosedRange<Int>) -> (Int, Float) {
        var bestIdx = range.lowerBound
        var bestVal: Float = -Float.greatestFiniteMagnitude
        for i in range {
            if array[i] > bestVal {
                bestVal = array[i]
                bestIdx = i
            }
        }
        return (bestIdx, bestVal)
    }

    private static func zeroMetrics(side: EarbudSide) -> EarbudAcousticMetrics {
        EarbudAcousticMetrics(
            side: side,
            arrivalOffsetMs: 0,
            matchedSNR_dB: -60,
            matchedPeak_dB: -120,
            lowBandEnergy_dB: -120,
            midBandEnergy_dB: -120,
            highBandEnergy_dB: -120,
            totalEnergy_dB: -120,
            spectralTilt_dB: 0,
            noiseFloor_dB: -120
        )
    }

    private static func clamp(_ value: Float, min lo: Float, max hi: Float) -> Float {
        Swift.min(hi, Swift.max(lo, value))
    }
}
