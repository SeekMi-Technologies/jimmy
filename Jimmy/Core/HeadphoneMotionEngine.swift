import CoreMotion
import Foundation

public enum MockGestureScript: String, CaseIterable, Sendable {
    case singleNod = "Single Nod"
    case doubleNod = "Double Nod"
    case shake = "Shake"
    case musicVibe = "Music Vibe (4s bob)"
}

@MainActor
public final class HeadphoneMotionEngine: NSObject {
    public var onSample: ((IMUSample) -> Void)?
    public var onConnectionChanged: ((Bool) -> Void)?
    public var onLog: ((String) -> Void)?

    public private(set) var isDeviceMotionAvailable: Bool = false
    public private(set) var isConnected: Bool = false
    public private(set) var isStreaming: Bool = false
    public private(set) var measuredHz: Double = 0
    public var currentLabelProvider: (() -> String)?

    private let motionManager = CMHeadphoneMotionManager()
    private let motionQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "com.seekmi.jimmy.headphoneMotion"
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .userInteractive
        return q
    }()

    private var sampleCounter: Int = 0
    private var lastRateCheckTime: TimeInterval = 0
    private var mockTask: Task<Void, Never>?
    private var mockTs: Double = 0

    public override init() {
        super.init()
        motionManager.delegate = self
        isDeviceMotionAvailable = motionManager.isDeviceMotionAvailable
        isConnected = motionManager.isDeviceMotionActive
    }

    public func start() {
        isDeviceMotionAvailable = motionManager.isDeviceMotionAvailable
        guard isDeviceMotionAvailable else {
            onLog?("CMHeadphoneMotionManager unavailable (Simulator or unsupported device) — use Mock IMU controls.")
            return
        }
        guard !motionManager.isDeviceMotionActive else { return }

        sampleCounter = 0
        lastRateCheckTime = ProcessInfo.processInfo.systemUptime

        let handler = Self.makeDeviceMotionHandler(owner: self)
        motionManager.startDeviceMotionUpdates(to: motionQueue, withHandler: handler)
        isStreaming = true
        onLog?("CMHeadphoneMotionManager streaming started")
    }

    /// Created in a `nonisolated` context so Swift 6 does not insert a `@MainActor`
    /// queue assertion when CoreMotion invokes the handler on `motionQueue`.
    nonisolated static func makeDeviceMotionHandler(
        owner: HeadphoneMotionEngine
    ) -> CMHeadphoneMotionManager.DeviceMotionHandler {
        { [weak owner] motion, error in
            if let error {
                let message = error.localizedDescription
                Task { @MainActor [weak owner] in
                    owner?.onLog?("Headphone motion error: \(message)")
                }
                return
            }
            guard let motion else { return }
            let ts = motion.timestamp
            let pitch = motion.attitude.pitch
            let roll = motion.attitude.roll
            let yaw = motion.attitude.yaw
            let rx = motion.rotationRate.x
            let ry = motion.rotationRate.y
            let rz = motion.rotationRate.z
            let gx = motion.gravity.x
            let gy = motion.gravity.y
            let gz = motion.gravity.z
            let ax = motion.userAcceleration.x
            let ay = motion.userAcceleration.y
            let az = motion.userAcceleration.z

            Task { @MainActor [weak owner] in
                guard let owner else { return }
                let label = owner.currentLabelProvider?() ?? "idle"
                let sample = IMUSample(
                    ts: ts,
                    pitch: pitch,
                    roll: roll,
                    yaw: yaw,
                    rx: rx,
                    ry: ry,
                    rz: rz,
                    gx: gx,
                    gy: gy,
                    gz: gz,
                    ax: ax,
                    ay: ay,
                    az: az,
                    label: label
                )
                owner.recordRateAndEmit(sample)
            }
        }
    }

    public func stop() {
        mockTask?.cancel()
        mockTask = nil
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
        isStreaming = false
        measuredHz = 0
        onLog?("Headphone motion streaming stopped")
    }

    /// Generates a synthetic 60Hz IMU burst for Simulator E2E verification.
    public func runMockScript(_ script: MockGestureScript) {
        guard !motionManager.isDeviceMotionActive else {
            onLog?("Ignored mock script (\(script.rawValue)) while real AirPods IMU is streaming")
            return
        }
        mockTask?.cancel()
        onLog?("Mock IMU script: \(script.rawValue)")
        mockTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let dt = 1.0 / 60.0
            let startTs = max(self.mockTs + 1.0, ProcessInfo.processInfo.systemUptime)
            let frames = Self.buildMockFrames(for: script, startTs: startTs, dt: dt)
            for frame in frames {
                if Task.isCancelled { break }
                self.mockTs = frame.ts
                let labeled = IMUSample(
                    ts: frame.ts,
                    pitch: frame.pitch,
                    roll: frame.roll,
                    yaw: frame.yaw,
                    rx: frame.rx,
                    ry: frame.ry,
                    rz: frame.rz,
                    gx: frame.gx,
                    gy: frame.gy,
                    gz: frame.gz,
                    ax: frame.ax,
                    ay: frame.ay,
                    az: frame.az,
                    label: self.currentLabelProvider?() ?? frame.label
                )
                self.recordRateAndEmit(labeled)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func recordRateAndEmit(_ sample: IMUSample) {
        sampleCounter += 1
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - lastRateCheckTime
        if elapsed >= 1.0 {
            measuredHz = Double(sampleCounter) / elapsed
            sampleCounter = 0
            lastRateCheckTime = now
        }
        onSample?(sample)
    }

    nonisolated public static func buildMockFrames(for script: MockGestureScript, startTs: Double, dt: Double = 1.0 / 60.0) -> [IMUSample] {
        var result: [IMUSample] = []
        var ts = startTs

        func appendSamples(count: Int, rxAt: (Int) -> Double = { _ in 0 }, rzAt: (Int) -> Double = { _ in 0 }, label: String) {
            for i in 0..<count {
                let rx = rxAt(i)
                let rz = rzAt(i)
                result.append(
                    IMUSample(
                        ts: ts,
                        pitch: rx * 0.08,
                        roll: 0,
                        yaw: rz * 0.08,
                        rx: rx,
                        ry: 0,
                        rz: rz,
                        gx: 0,
                        gy: -1.0,
                        gz: 0,
                        ax: 0,
                        ay: 0,
                        az: 0,
                        label: label
                    )
                )
                ts += dt
            }
        }

        func appendNodPulse(amplitude: Double = 2.6, label: String) {
            // 6 frames down, 6 frames up (~0.2s total)
            appendSamples(count: 6, rxAt: { i in sin(Double(i + 1) / 7.0 * .pi) * -amplitude }, label: label)
            appendSamples(count: 6, rxAt: { i in sin(Double(i + 1) / 7.0 * .pi) * amplitude }, label: label)
        }

        func appendShakePulse(amplitude: Double = 3.0, label: String) {
            // AirPods 4 yaw (left-right shake) is on the rz axis.
            appendSamples(count: 7, rzAt: { i in sin(Double(i + 1) / 8.0 * .pi) * -amplitude }, label: label)
            appendSamples(count: 7, rzAt: { i in sin(Double(i + 1) / 8.0 * .pi) * amplitude }, label: label)
        }

        switch script {
        case .singleNod:
            appendSamples(count: 10, label: "nod")
            appendNodPulse(label: "nod")
            appendSamples(count: 15, label: "nod")
        case .doubleNod:
            appendSamples(count: 10, label: "nod")
            appendNodPulse(label: "nod")
            appendSamples(count: 14, label: "nod") // ~0.23s gap
            appendNodPulse(label: "nod")
            appendSamples(count: 42, label: "nod") // ~0.70s trailing stillness to confirm double-nod
        case .shake:
            appendSamples(count: 10, label: "shake")
            appendShakePulse(label: "shake")
            appendSamples(count: 15, label: "shake")
        case .musicVibe:
            // 6 continuous rhythmic head-bobs spaced ~0.45s apart (130 BPM vibe)
            for _ in 0..<6 {
                appendNodPulse(amplitude: 2.3, label: "vibe")
                appendSamples(count: 15, label: "vibe")
            }
        }
        return result
    }
}

extension HeadphoneMotionEngine: CMHeadphoneMotionManagerDelegate {
    nonisolated public func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor [weak self] in
            self?.isConnected = true
            self?.onLog?("AirPods HeadphoneMotion connected")
            self?.onConnectionChanged?(true)
        }
    }

    nonisolated public func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        Task { @MainActor [weak self] in
            self?.isConnected = false
            self?.onLog?("AirPods HeadphoneMotion disconnected")
            self?.onConnectionChanged?(false)
        }
    }
}
