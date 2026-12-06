@preconcurrency import CoreMotion
import Foundation
import simd

/// 真实硬件姿态传感器服务（默认仅接入 AirPods `CMHeadphoneMotionManager`，可选切换 iPhone 本机 `CMMotionManager`）
@MainActor
final class AirPodsMotionService: NSObject {
    private let headphoneManager = CMHeadphoneMotionManager()
    private let deviceManager = CMMotionManager()
    private let activityManager = CMMotionActivityManager()
    private let pedometer = CMPedometer()
    private let motionQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "com.yetone.jiaobei.motion"
        queue.qualityOfService = .userInteractive
        queue.maxConcurrentOperationCount = 1
        return queue
    }()

    private var watchdogTimer: Timer?
    private var lastSampleArrival: Date?
    private var isHeadphoneConnected = false
    private(set) var activeSource: SensorSource = .airPods

    var onSample: ((MotionSample) -> Void)?
    var onStateChange: ((SensorStreamState) -> Void)?

    override init() {
        super.init()
        headphoneManager.delegate = self
    }

    func start(source: SensorSource) {
        stop()
        activeSource = source

        switch source {
        case .airPods:
            startAirPods()
        case .iphoneIMU:
            startIPhoneIMU()
        }
    }

    // MARK: - 「运动与健身」权限

    static var permission: MotionPermission {
        switch CMHeadphoneMotionManager.authorizationStatus() {
        case .authorized: return .granted
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notDetermined
        @unknown default: return .notDetermined
        }
    }

    /// 主动弹出「运动与健身」系统授权框。
    ///
    /// `CMHeadphoneMotionManager.startDeviceMotionUpdates` 只会在 AirPods 已连接并开始推送时才触发授权框，
    /// 没连耳机的首次启动里用户永远等不到这个弹窗。这里改用同属「运动与健身」权限的运动活动查询来触发，
    /// 不依赖耳机连接状态；授权结果对 AirPods 姿态数据同样生效。
    func requestPermission() async -> MotionPermission {
        guard Self.permission == .notDetermined else { return Self.permission }

        if CMMotionActivityManager.isActivityAvailable() {
            let now = Date()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                activityManager.queryActivityStarting(from: now.addingTimeInterval(-60), to: now, to: .main) { _, _ in
                    continuation.resume()
                }
            }
        } else if CMPedometer.isStepCountingAvailable() {
            let now = Date()
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                pedometer.queryPedometerData(from: now.addingTimeInterval(-60), to: now) { _, _ in
                    continuation.resume()
                }
            }
        }
        return Self.permission
    }

    func stop() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        lastSampleArrival = nil

        if headphoneManager.isDeviceMotionActive {
            headphoneManager.stopDeviceMotionUpdates()
        }
        if deviceManager.isDeviceMotionActive {
            deviceManager.stopDeviceMotionUpdates()
        }
    }

    private func startAirPods() {
        let authStatus = CMHeadphoneMotionManager.authorizationStatus()
        if authStatus == .denied || authStatus == .restricted {
            onStateChange?(.unauthorized)
            return
        }
        guard headphoneManager.isDeviceMotionAvailable else {
            onStateChange?(.unavailable)
            return
        }

        isHeadphoneConnected = false
        onStateChange?(.waitingForConnection)

        headphoneManager.startDeviceMotionUpdates(to: motionQueue) { [weak self] motion, error in
            guard let self else { return }
            if error != nil {
                Task { @MainActor in
                    let status = CMHeadphoneMotionManager.authorizationStatus()
                    if status == .denied || status == .restricted {
                        self.onStateChange?(.unauthorized)
                    } else {
                        self.onStateChange?(.waitingForConnection)
                    }
                }
                return
            }
            guard let motion else { return }
            let sample = Self.makeSample(from: motion)
            Task { @MainActor in
                self.isHeadphoneConnected = true
                self.lastSampleArrival = Date()
                self.onStateChange?(.streaming(sample.earbudSide))
                self.onSample?(sample)
            }
        }

        startWatchdog()
    }

    private func startIPhoneIMU() {
        guard deviceManager.isDeviceMotionAvailable else {
            onStateChange?(.unavailable)
            return
        }

        deviceManager.deviceMotionUpdateInterval = 1.0 / 60.0
        deviceManager.startDeviceMotionUpdates(
            using: .xArbitraryZVertical,
            to: motionQueue
        ) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let sample = Self.makeSample(from: motion)
            Task { @MainActor in
                self.lastSampleArrival = Date()
                self.onStateChange?(.streaming(.unknown))
                self.onSample?(sample)
            }
        }
        startWatchdog()
    }

    private func startWatchdog() {
        watchdogTimer?.invalidate()
        watchdogTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.activeSource == .airPods else { return }

                let authStatus = CMHeadphoneMotionManager.authorizationStatus()
                if authStatus == .denied || authStatus == .restricted {
                    self.onStateChange?(.unauthorized)
                    return
                }

                if let last = self.lastSampleArrival {
                    if Date().timeIntervalSince(last) > 1.5 {
                        self.onStateChange?(self.isHeadphoneConnected ? .connectedPaused : .waitingForConnection)
                    }
                } else if self.isHeadphoneConnected {
                    self.onStateChange?(.connectedPaused)
                } else {
                    self.onStateChange?(.waitingForConnection)
                }
            }
        }
    }

    private nonisolated static func makeSample(from motion: CMDeviceMotion) -> MotionSample {
        let q = motion.attitude.quaternion
        let attitude = simd_quatf(
            ix: Float(q.x),
            iy: Float(q.y),
            iz: Float(q.z),
            r: Float(q.w)
        )
        let gravity = SIMD3<Float>(
            Float(motion.gravity.x),
            Float(motion.gravity.y),
            Float(motion.gravity.z)
        )
        let userAcc = SIMD3<Float>(
            Float(motion.userAcceleration.x),
            Float(motion.userAcceleration.y),
            Float(motion.userAcceleration.z)
        )
        let rotRate = SIMD3<Float>(
            Float(motion.rotationRate.x),
            Float(motion.rotationRate.y),
            Float(motion.rotationRate.z)
        )
        let side: EarbudSide
        switch motion.sensorLocation {
        case .headphoneLeft:
            side = .left
        case .headphoneRight:
            side = .right
        default:
            side = .unknown
        }

        return MotionSample(
            timestamp: motion.timestamp,
            attitudeQuaternion: simd_normalize(attitude),
            gravityBody: gravity,
            userAcceleration: userAcc,
            rotationRate: rotRate,
            earbudSide: side
        )
    }
}

extension AirPodsMotionService: CMHeadphoneMotionManagerDelegate {
    nonisolated func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in
            guard self.activeSource == .airPods else { return }
            self.isHeadphoneConnected = true
            if self.lastSampleArrival == nil {
                self.onStateChange?(.connectedPaused)
            }
        }
    }

    nonisolated func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor in
            guard self.activeSource == .airPods else { return }
            self.isHeadphoneConnected = false
            self.lastSampleArrival = nil
            self.onStateChange?(.waitingForConnection)
        }
    }
}
