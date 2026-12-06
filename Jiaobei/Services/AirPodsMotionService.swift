@preconcurrency import CoreMotion
import Foundation
import simd

/// 真实硬件姿态传感器服务（默认仅接入 AirPods `CMHeadphoneMotionManager`，可选切换 iPhone 本机 `CMMotionManager`）
@MainActor
final class AirPodsMotionService: NSObject {
    private let headphoneManager = CMHeadphoneMotionManager()
    private let deviceManager = CMMotionManager()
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
