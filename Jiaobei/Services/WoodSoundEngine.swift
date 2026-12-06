import AVFoundation
import Foundation
import UIKit

/// 真实物理建模音效、无缝古韵背景音乐与四卦象专属配乐引擎
/// - 独立管理 BGM（无缝循环 + 卦象出炉自动平滑闪避 Ducking）、红木音效、卦象乐曲与触觉反馈
@MainActor
final class WoodSoundEngine {
    private var bgmPlayer: AVAudioPlayer?
    private var outcomePlayer: AVAudioPlayer?
    private var sfxPlayers: [AVAudioPlayer] = []

    private var clackURLs: [URL] = []
    private var launchURL: URL?
    private var landCup1URL: URL?
    private var outcomeURLs: [DivinationOutcome: URL] = [:]
    private var bgmURL: URL?

    private var duckRestoreTask: Task<Void, Never>?
    private var isAppActive: Bool = true
    private var isSessionConfigured = false

    private let bgmBaseVolume: Float = 0.24
    private let bgmDuckedVolume: Float = 0.05

    private let lightImpact = UIImpactFeedbackGenerator(style: .light)
    private let mediumImpact = UIImpactFeedbackGenerator(style: .medium)
    private let heavyImpact = UIImpactFeedbackGenerator(style: .heavy)
    private let notificationFeedback = UINotificationFeedbackGenerator()

    var soundEnabled: Bool = true {
        didSet {
            if !soundEnabled {
                outcomePlayer?.stop()
                sfxPlayers.forEach { $0.stop() }
                sfxPlayers.removeAll()
            }
        }
    }

    var bgmEnabled: Bool = true {
        didSet {
            updateBGMPlayback()
        }
    }

    var hapticsEnabled: Bool = true

    init() {
        loadBundledAudioURLs()
        prepareHaptics()
    }

    func prepareHaptics() {
        lightImpact.prepare()
        mediumImpact.prepare()
        heavyImpact.prepare()
        notificationFeedback.prepare()
    }

    func setAppActive(_ active: Bool) {
        isAppActive = active
        updateBGMPlayback()
    }

    func startBGMIfEnabled() {
        updateBGMPlayback()
    }

    /// 双耳声学探测前临时让出 AVAudioSession（暂停 BGM 与音效，确保探测音纯净无干扰）
    func suspendForAcousticProbe() {
        duckRestoreTask?.cancel()
        outcomePlayer?.stop()
        sfxPlayers.forEach { $0.stop() }
        sfxPlayers.removeAll()
        bgmPlayer?.pause()
        isSessionConfigured = false
    }

    /// 双耳声学探测结束后恢复正常音频会话与背景音乐
    func resumeAfterAcousticProbe() {
        isSessionConfigured = false
        ensureAudioSession()
        updateBGMPlayback()
    }

    func stopOutcomeMusic() {
        duckRestoreTask?.cancel()
        if let player = outcomePlayer, player.isPlaying {
            player.setVolume(0, fadeDuration: 0.25)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(260))
                if player.volume < 0.02 {
                    player.stop()
                }
            }
        }
        restoreBGMVolume(fadeDuration: 0.8)
    }

    func playLaunch() {
        if hapticsEnabled {
            lightImpact.impactOccurred(intensity: 0.65)
        }
        guard soundEnabled, let url = launchURL else { return }
        playOneShotSFX(url: url, volume: 0.72)
    }

    func playWoodClack(intensity: Float = 0.8) {
        let clamped = max(0.25, min(1.0, intensity))
        if hapticsEnabled {
            mediumImpact.impactOccurred(intensity: CGFloat(clamped))
        }
        guard soundEnabled, !clackURLs.isEmpty else { return }
        let url = clackURLs[Int.random(in: 0..<clackURLs.count)]
        playOneShotSFX(url: url, volume: 0.45 + 0.50 * clamped)
    }

    func playLanded(isFinal: Bool, outcome: DivinationOutcome? = nil) {
        if hapticsEnabled {
            if let outcome {
                switch outcome {
                case .shengjiao, .lijiao:
                    notificationFeedback.notificationOccurred(.success)
                case .xiaojiao:
                    notificationFeedback.notificationOccurred(.warning)
                case .yinjiao:
                    heavyImpact.impactOccurred(intensity: 0.92)
                }
            } else {
                heavyImpact.impactOccurred(intensity: 0.80)
            }
        }

        guard soundEnabled else { return }

        if isFinal, let outcome, let url = outcomeURLs[outcome] {
            playOutcomeMusic(url: url)
        } else if let url = landCup1URL {
            playOneShotSFX(url: url, volume: 0.90)
        }
    }

    // MARK: - 资源索引（供单元测试核验）
    nonisolated static let expectedResourceNames: [String] = [
        "sfx_launch",
        "sfx_clack_1",
        "sfx_clack_2",
        "sfx_clack_3",
        "sfx_land_cup1",
        "bgm_temple_zen",
        "outcome_shengjiao",
        "outcome_xiaojiao",
        "outcome_yinjiao",
        "outcome_lijiao"
    ]

    nonisolated static func resourceURL(named name: String, bundle: Bundle = .main) -> URL? {
        bundle.url(forResource: name, withExtension: "m4a", subdirectory: "Audio")
            ?? bundle.url(forResource: name, withExtension: "m4a")
    }

    // MARK: - 内部音频管理
    private func loadBundledAudioURLs() {
        launchURL = Self.resourceURL(named: "sfx_launch")
        landCup1URL = Self.resourceURL(named: "sfx_land_cup1")
        bgmURL = Self.resourceURL(named: "bgm_temple_zen")
        clackURLs = ["sfx_clack_1", "sfx_clack_2", "sfx_clack_3"].compactMap {
            Self.resourceURL(named: $0)
        }
        outcomeURLs = [
            .shengjiao: Self.resourceURL(named: "outcome_shengjiao"),
            .xiaojiao: Self.resourceURL(named: "outcome_xiaojiao"),
            .yinjiao: Self.resourceURL(named: "outcome_yinjiao"),
            .lijiao: Self.resourceURL(named: "outcome_lijiao")
        ].compactMapValues { $0 }
    }

    private func ensureAudioSession() {
        guard !isSessionConfigured else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])
            isSessionConfigured = true
        } catch {
            isSessionConfigured = false
        }
    }

    private func updateBGMPlayback() {
        guard bgmEnabled && isAppActive else {
            if let player = bgmPlayer, player.isPlaying {
                player.setVolume(0, fadeDuration: 0.35)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(370))
                    if !(self.bgmEnabled && self.isAppActive) {
                        player.pause()
                    }
                }
            }
            return
        }

        ensureAudioSession()
        if bgmPlayer == nil, let url = bgmURL {
            do {
                let player = try AVAudioPlayer(contentsOf: url)
                player.numberOfLoops = -1
                player.volume = 0
                player.prepareToPlay()
                bgmPlayer = player
            } catch {
                return
            }
        }

        guard let player = bgmPlayer else { return }
        if !player.isPlaying {
            player.volume = 0
            player.play()
        }
        player.setVolume(bgmBaseVolume, fadeDuration: 1.2)
    }

    private func playOneShotSFX(url: URL, volume: Float) {
        ensureAudioSession()
        // 清理已播放完毕的临时播放器
        sfxPlayers.removeAll { !$0.isPlaying }
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = volume
            player.prepareToPlay()
            player.play()
            sfxPlayers.append(player)
        } catch {
            // 忽略单次音频解码异常
        }
    }

    private func playOutcomeMusic(url: URL) {
        ensureAudioSession()
        duckRestoreTask?.cancel()
        outcomePlayer?.stop()

        // 平滑压低背景音乐，突出卦象专属乐曲
        if let bgm = bgmPlayer, bgm.isPlaying {
            bgm.setVolume(bgmDuckedVolume, fadeDuration: 0.22)
        }

        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 0.94
            player.prepareToPlay()
            player.play()
            outcomePlayer = player

            let restoreDelayMs = Int(max(1.5, player.duration - 0.8) * 1000)
            duckRestoreTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(restoreDelayMs))
                guard !Task.isCancelled else { return }
                self?.restoreBGMVolume(fadeDuration: 1.5)
            }
        } catch {
            restoreBGMVolume(fadeDuration: 0.6)
        }
    }

    private func restoreBGMVolume(fadeDuration: TimeInterval) {
        guard bgmEnabled && isAppActive, let bgm = bgmPlayer, bgm.isPlaying else { return }
        bgm.setVolume(bgmBaseVolume, fadeDuration: fadeDuration)
    }
}
