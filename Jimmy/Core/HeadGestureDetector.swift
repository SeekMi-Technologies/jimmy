import Foundation

public struct IMUSample: Codable, Sendable, Equatable {
    public let ts: Double
    public let pitch: Double
    public let roll: Double
    public let yaw: Double
    public let rx: Double
    public let ry: Double
    public let rz: Double
    public let gx: Double
    public let gy: Double
    public let gz: Double
    public let ax: Double
    public let ay: Double
    public let az: Double
    public let label: String
    public let setIndex: Int

    public init(
        ts: Double,
        pitch: Double,
        roll: Double,
        yaw: Double,
        rx: Double,
        ry: Double,
        rz: Double,
        gx: Double,
        gy: Double,
        gz: Double,
        ax: Double,
        ay: Double,
        az: Double,
        label: String,
        setIndex: Int = 0
    ) {
        self.ts = ts
        self.pitch = pitch
        self.roll = roll
        self.yaw = yaw
        self.rx = rx
        self.ry = ry
        self.rz = rz
        self.gx = gx
        self.gy = gy
        self.gz = gz
        self.ax = ax
        self.ay = ay
        self.az = az
        self.label = label
        self.setIndex = setIndex
    }

    public var csvRow: String {
        String(
            format: "%.4f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%@,%d",
            ts, pitch, roll, yaw, rx, ry, rz, gx, gy, gz, ax, ay, az, label, setIndex
        )
    }

    public static let csvHeader = "ts,pitch,roll,yaw,rx,ry,rz,gx,gy,gz,ax,ay,az,label,set_index"
}

public enum HeadGestureEvent: Equatable, Sendable {
    case nod
    case shake
}

public struct HeadGestureConfig: Sendable, Equatable {
    /// Minimum pitch angular velocity (rad/s) for a deliberate downward nod (calibrated on AirPods 4 @ 50Hz).
    public var nodPeakThreshold: Double = 1.35
    /// Maximum cross-axis yaw/roll velocity (rad/s) during a gentle nod pulse.
    public var nodMaxCrossAxis: Double = 1.2
    /// Biphasic reversal window for a single nod (down then up) in seconds.
    public var nodReversalWindow: Double = 0.45
    /// Minimum gap between distinct nod pulses to avoid double-counting one nod.
    public var nodMinPulseGap: Double = 0.18
    /// Brief settle period after a nod's return swing before enforcing multi-axis stillness.
    public var isolatedNodSettleSeconds: Double = 0.16
    /// Quiet period after an isolated nod to confirm it is not rhythmic music-vibe head bobbing (rejects >=90 BPM).
    public var isolatedNodConfirmSilence: Double = 0.58
    /// Maximum angular velocity (rad/s) on any axis allowed during isolated-nod confirmation stillness.
    public var isolatedNodStillnessMaxRate: Double = 1.8
    /// Lookback window in which a prior nod pulse marks continuous rhythmic head-bobbing.
    public var vibeLookbackSeconds: Double = 3.0
    /// Minimum yaw (`rz`) angular velocity (rad/s) for a crisp left-right shake pulse (AirPods 4).
    public var shakePeakThreshold: Double = 2.2
    /// Maximum cross-axis pitch (`rx`) velocity (rad/s) during a gentle shake pulse.
    public var shakeMaxCrossAxis: Double = 1.6
    /// Reversal window for left-right shake in seconds.
    public var shakeReversalWindow: Double = 0.55
    /// Cooldown after emitting a gesture to prevent duplicate fires.
    public var cooldownSeconds: Double = 0.65

    public init() {}
}

/// Detects two simple, universal AirPods head gestures:
/// - `.nod` (Yes / Advance): isolated directional single nod (DOWN -> UP + brief stillness),
///   automatically rejecting rhythmic music-vibe head bobbing.
/// - `.shake` (No / Undo / Skip): crisp left-right yaw (`rz`) reversal.
public final class HeadGestureDetector: @unchecked Sendable {
    public var config: HeadGestureConfig
    public var profile: GestureCalibrationProfile {
        didSet {
            config.nodPeakThreshold = profile.nodPeakThreshold
            config.shakePeakThreshold = profile.shakePeakThreshold
            config.nodMaxCrossAxis = profile.nodMaxCrossAxis
            config.shakeMaxCrossAxis = profile.shakeMaxCrossAxis
        }
    }

    private var nodPhaseSign: Int = 0
    private var nodPhaseStartTs: Double = -10
    private var shakePhaseSign: Int = 0
    private var shakePhaseStartTs: Double = -10

    private var recentNodPulseTimestamps: [Double] = []
    private var pendingNodTs: Double?
    private var lastEmittedTs: Double = -10
    private var lastShakeEmittedTs: Double = -10

    public init(
        config: HeadGestureConfig = HeadGestureConfig(),
        profile: GestureCalibrationProfile = .defaultAirPods4
    ) {
        self.config = config
        self.profile = profile
        if profile.isPersonalized {
            self.config.nodPeakThreshold = profile.nodPeakThreshold
            self.config.shakePeakThreshold = profile.shakePeakThreshold
            self.config.nodMaxCrossAxis = profile.nodMaxCrossAxis
            self.config.shakeMaxCrossAxis = profile.shakeMaxCrossAxis
        }
    }

    /// Clears any in-flight nod confirmation without erasing shake cooldown or rhythmic-bobbing history.
    public func clearPendingNod() {
        nodPhaseSign = 0
        nodPhaseStartTs = -10
        pendingNodTs = nil
    }

    public func reset() {
        nodPhaseSign = 0
        nodPhaseStartTs = -10
        shakePhaseSign = 0
        shakePhaseStartTs = -10
        recentNodPulseTimestamps.removeAll()
        pendingNodTs = nil
        lastEmittedTs = -10
        lastShakeEmittedTs = -10
    }

    public func process(
        sample: IMUSample,
        allowNod: Bool,
        allowShake: Bool
    ) -> HeadGestureEvent? {
        let ts = sample.ts
        recentNodPulseTimestamps.removeAll { ts - $0 > config.vibeLookbackSeconds }

        if !allowNod {
            pendingNodTs = nil
        }

        // 1. Left-right shake (rz axis on AirPods 4).
        if allowShake && (ts - lastShakeEmittedTs >= config.cooldownSeconds) {
            if let shakeEvent = detectShake(sample: sample) {
                lastShakeEmittedTs = ts
                lastEmittedTs = ts
                nodPhaseSign = 0
                pendingNodTs = nil
                return shakeEvent
            }
        } else {
            shakePhaseSign = 0
        }

        // 2. Directional nod pulse (DOWN rx <= -threshold -> UP rx >= threshold * 0.72).
        if detectNodPulse(sample: sample) {
            if let lastPulse = recentNodPulseTimestamps.last, (ts - lastPulse) < config.nodMinPulseGap {
                return nil
            }

            // Do not pollute rhythmic-bobbing history with a nod that falls inside post-shake cooldown.
            if ts - lastShakeEmittedTs < config.cooldownSeconds {
                return nil
            }

            let priorPulses = recentNodPulseTimestamps
            recentNodPulseTimestamps.append(ts)

            // Any 2nd pulse while a nod is pending means continuous bobbing -> cancel.
            if pendingNodTs != nil {
                pendingNodTs = nil
                return nil
            }

            // If a nod pulse already occurred within the lookback window, treat as rhythmic head-bobbing.
            guard priorPulses.isEmpty else {
                return nil
            }

            guard allowNod, ts - lastEmittedTs >= config.cooldownSeconds else {
                return nil
            }

            pendingNodTs = ts
            return nil
        }

        // 3. Confirm pending isolated single-nod once head settles still without continued swaying.
        if allowNod, let armedTs = pendingNodTs {
            let elapsed = ts - armedTs
            let peakMotion = max(abs(sample.rx), max(abs(sample.ry), abs(sample.rz)))
            if elapsed >= config.isolatedNodSettleSeconds &&
                (nodPhaseSign != 0 || peakMotion > config.isolatedNodStillnessMaxRate) {
                pendingNodTs = nil
                return nil
            }
            if elapsed >= config.isolatedNodConfirmSilence {
                pendingNodTs = nil
                lastEmittedTs = ts
                recentNodPulseTimestamps.removeAll()
                return .nod
            }
        }

        return nil
    }

    private func detectNodPulse(sample: IMUSample) -> Bool {
        let ts = sample.ts
        let proj = profile.project(sample: sample)
        let rx = proj.nod
        let crossAxis = max(abs(proj.shake), proj.residual)

        if crossAxis > max(config.nodMaxCrossAxis, abs(rx) * 0.55) {
            nodPhaseSign = 0
            return false
        }

        if nodPhaseSign != 0 && (ts - nodPhaseStartTs) > config.nodReversalWindow {
            nodPhaseSign = 0
        }

        if nodPhaseSign == 0 {
            if rx <= -config.nodPeakThreshold {
                nodPhaseSign = -1
                nodPhaseStartTs = ts
            }
            return false
        } else {
            let oppositeThreshold = config.nodPeakThreshold * 0.72
            if rx >= oppositeThreshold {
                nodPhaseSign = 0
                return true
            }
            return false
        }
    }

    private func detectShake(sample: IMUSample) -> HeadGestureEvent? {
        let ts = sample.ts
        let proj = profile.project(sample: sample)
        let rz = proj.shake
        let absRx = abs(proj.nod)

        if absRx > max(config.shakeMaxCrossAxis, abs(rz) * 0.55) {
            shakePhaseSign = 0
            return nil
        }

        if shakePhaseSign != 0 && (ts - shakePhaseStartTs) > config.shakeReversalWindow {
            shakePhaseSign = 0
        }

        if shakePhaseSign == 0 {
            if abs(rz) >= config.shakePeakThreshold {
                shakePhaseSign = rz > 0 ? 1 : -1
                shakePhaseStartTs = ts
            }
            return nil
        } else {
            let oppositeThreshold = config.shakePeakThreshold * 0.72
            if (shakePhaseSign == 1 && rz <= -oppositeThreshold) ||
               (shakePhaseSign == -1 && rz >= oppositeThreshold) {
                shakePhaseSign = 0
                return .shake
            }
            return nil
        }
    }
}
