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
        label: String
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
    }

    public var csvRow: String {
        String(
            format: "%.4f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%@",
            ts, pitch, roll, yaw, rx, ry, rz, gx, gy, gz, ax, ay, az, label
        )
    }

    public static let csvHeader = "ts,pitch,roll,yaw,rx,ry,rz,gx,gy,gz,ax,ay,az,label"
}

public enum HeadGestureEvent: Equatable, Sendable {
    case singleNod
    case doubleNod
    case shake
}

public struct HeadGestureConfig: Sendable, Equatable {
    /// Minimum pitch angular velocity (rad/s) to consider a crisp nod pulse (calibrated on AirPods 4 @ 50Hz).
    public var nodPeakThreshold: Double = 1.35
    /// Maximum cross-axis yaw/roll velocity (rad/s) during a gentle nod pulse.
    public var nodMaxCrossAxis: Double = 1.2
    /// Biphasic reversal window for a single nod (down then up) in seconds.
    public var nodReversalWindow: Double = 0.45
    /// Time window between two nod pulses to qualify as a deliberate double-nod.
    public var doubleNodMinGap: Double = 0.18
    public var doubleNodMaxGap: Double = 1.00
    /// Minimum yaw (`rz`) angular velocity (rad/s) to consider a crisp left-right shake pulse.
    public var shakePeakThreshold: Double = 2.2
    /// Maximum cross-axis pitch (`rx`) velocity (rad/s) during a gentle shake pulse.
    public var shakeMaxCrossAxis: Double = 1.6
    /// Reversal window for left-right shake in seconds.
    public var shakeReversalWindow: Double = 0.55
    /// Cooldown after emitting a gesture to prevent duplicate fires.
    public var cooldownSeconds: Double = 0.65
    /// Confirmation silence after a 2nd nod pulse to verify it is a deliberate double-nod rather than continuous rhythmic head-bobbing.
    public var doubleNodConfirmSilence: Double = 0.55
    /// Brief settle period after the 2nd nod's return swing before enforcing multi-axis stillness.
    public var doubleNodSettleSeconds: Double = 0.18
    /// Maximum angular velocity (rad/s) on any axis allowed during double-nod confirmation stillness.
    public var doubleNodStillnessMaxRate: Double = 1.8
    /// If >= this many nod-like pulses occur in the lookback window, treat as music-vibe head bobbing and suppress.
    public var vibeLookbackSeconds: Double = 3.0
    public var vibePulseSuppressThreshold: Int = 3

    public init() {}
}

/// Detects crisp AirPods head gestures while rejecting rhythmic music-vibe head bobbing.
/// Single nod/shake is gated by `isResponseWindowOpen` or `isUndoWindowOpen`.
public final class HeadGestureDetector: @unchecked Sendable {
    public var config: HeadGestureConfig

    private var nodPhaseSign: Int = 0
    private var nodPhaseStartTs: Double = -10
    private var shakePhaseSign: Int = 0
    private var shakePhaseStartTs: Double = -10

    private var recentNodPulseTimestamps: [Double] = []
    private var pendingDoubleNodTs: Double?
    private var lastEmittedTs: Double = -10
    private var lastShakeEmittedTs: Double = -10

    public init(config: HeadGestureConfig = HeadGestureConfig()) {
        self.config = config
    }

    public func reset() {
        nodPhaseSign = 0
        nodPhaseStartTs = -10
        shakePhaseSign = 0
        shakePhaseStartTs = -10
        recentNodPulseTimestamps.removeAll()
        pendingDoubleNodTs = nil
        lastEmittedTs = -10
        lastShakeEmittedTs = -10
    }

    public func process(
        sample: IMUSample,
        isResponseWindowOpen: Bool,
        isActiveSet: Bool,
        isUndoWindowOpen: Bool
    ) -> HeadGestureEvent? {
        let ts = sample.ts
        recentNodPulseTimestamps.removeAll { ts - $0 > config.vibeLookbackSeconds }

        if !isActiveSet {
            pendingDoubleNodTs = nil
        }

        // 1. Detect shake (left-right yaw reversal) when in response window or 3s undo window.
        if (isResponseWindowOpen || isUndoWindowOpen) && (ts - lastShakeEmittedTs >= config.cooldownSeconds) {
            if let shakeEvent = detectShake(sample: sample) {
                lastShakeEmittedTs = ts
                lastEmittedTs = ts
                nodPhaseSign = 0
                pendingDoubleNodTs = nil
                return shakeEvent
            }
        } else {
            shakePhaseSign = 0
        }

        // 2. Detect nod pulse (biphasic pitch velocity reversal).
        if detectNodPulse(sample: sample) {
            // Prevent counting a single nod twice within 180ms.
            if let lastPulse = recentNodPulseTimestamps.last, (ts - lastPulse) < config.doubleNodMinGap {
                return nil
            }

            let priorPulses = recentNodPulseTimestamps
            recentNodPulseTimestamps.append(ts)

            // A 3rd pulse while a double-nod is pending indicates continuous music-vibe bobbing -> cancel.
            if pendingDoubleNodTs != nil {
                pendingDoubleNodTs = nil
                return nil
            }

            // Reject continuous rhythmic head-bobbing (music vibe): 3+ pulses in 3s window.
            if priorPulses.count >= config.vibePulseSuppressThreshold {
                return nil
            }

            guard ts - lastEmittedTs >= config.cooldownSeconds else {
                return nil
            }

            // 3. In active set: arm a pending double-nod and confirm after brief stillness so music vibe cannot trigger on bob #2.
            if isActiveSet {
                if let prev = priorPulses.last {
                    let gap = ts - prev
                    if gap >= config.doubleNodMinGap && gap <= config.doubleNodMaxGap && priorPulses.count == 1 {
                        pendingDoubleNodTs = ts
                    }
                }
                return nil
            }

            // 4. Outside active set: single nod is ONLY valid inside an explicit response window.
            if isResponseWindowOpen {
                lastEmittedTs = ts
                recentNodPulseTimestamps.removeAll()
                return .singleNod
            }

            return nil
        }

        // Confirm pending double-nod once head settles still without a 3rd pulse or continued swaying.
        if isActiveSet, let armedTs = pendingDoubleNodTs {
            let elapsed = ts - armedTs
            let peakMotion = max(abs(sample.rx), max(abs(sample.ry), abs(sample.rz)))
            if elapsed >= config.doubleNodSettleSeconds &&
                (nodPhaseSign != 0 || peakMotion > config.doubleNodStillnessMaxRate) {
                pendingDoubleNodTs = nil
                return nil
            }
            if elapsed >= config.doubleNodConfirmSilence {
                pendingDoubleNodTs = nil
                lastEmittedTs = ts
                recentNodPulseTimestamps.removeAll()
                return .doubleNod
            }
        }

        return nil
    }

    /// Detects one complete directional nod cycle: pitch DOWN (`rx <= -nodPeakThreshold`)
    /// followed by return UP (`rx >= nodPeakThreshold * 0.72`). Directional detection ensures
    /// a deliberate double-nod (DOWN1 -> UP1 -> DOWN2 -> UP2) counts as 2 pulses rather than 3.
    private func detectNodPulse(sample: IMUSample) -> Bool {
        let ts = sample.ts
        let rx = sample.rx
        let crossAxis = max(abs(sample.ry), abs(sample.rz))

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
        let rz = sample.rz
        let absRx = abs(sample.rx)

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
