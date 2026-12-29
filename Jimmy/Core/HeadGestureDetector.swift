import Foundation

public struct IMUSample: Codable, Sendable, Equatable {
    public enum SensorLocation: String, Codable, Sendable {
        case left, right, unknown
    }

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
    /// Older JSONL recordings omit this field. New samples use unknown when no ear is identified.
    public let sensorLocation: SensorLocation?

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
        setIndex: Int = 0,
        sensorLocation: SensorLocation = .unknown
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
        self.sensorLocation = sensorLocation
    }

    public var csvRow: String {
        String(
            format: "%.4f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%@,%d,%@",
            ts, pitch, roll, yaw, rx, ry, rz, gx, gy, gz, ax, ay, az, label, setIndex,
            (sensorLocation ?? .unknown).rawValue
        )
    }

    public static let csvHeader = "ts,pitch,roll,yaw,rx,ry,rz,gx,gy,gz,ax,ay,az,label,set_index,sensor_location"
}

public enum HeadGestureEvent: Equatable, Sendable {
    case nod
    case shake
}

public struct HeadGestureConfig: Sendable, Equatable {
    /// Minimum pitch angular velocity (rad/s) for a deliberate nod (calibrated on AirPods 4 @ 50Hz).
    public var nodPeakThreshold: Double = 1.35
    /// Maximum cross-axis yaw/roll velocity (rad/s) during a gentle nod pulse.
    public var nodMaxCrossAxis: Double = 1.2
    /// Biphasic reversal window for a single nod pulse (down then up, or up then down) in seconds.
    public var nodReversalWindow: Double = 0.55
    /// Minimum interval between the two pulses of a double nod (blocks single-nod overshoot bounce).
    public var doubleNodMinInterval: Double = 0.18
    /// Maximum interval between the two pulses of a double nod (blocks spaced exercise reps).
    public var doubleNodMaxInterval: Double = 0.95
    /// Minimum yaw (`rz`) angular velocity (rad/s) for a crisp left-right shake pulse (AirPods 4).
    public var shakePeakThreshold: Double = 2.2
    /// Maximum cross-axis pitch (`rx`) velocity (rad/s) during a gentle shake pulse.
    public var shakeMaxCrossAxis: Double = 1.6
    /// Reversal window for left-right shake in seconds.
    public var shakeReversalWindow: Double = 0.55
    /// Yaw must settle across several samples to distinguish rest from a direction change.
    public var shakeQuietDuration: TimeInterval = 0.10

    public init() {}
}

/// Detects two simple, universal AirPods head gestures:
/// - `.nod` (Yes / Advance): unified deliberate Double Nod (two crisp biphasic nod pulses within ~0.95s).
/// - `.shake` (Skip): crisp left-right reversal along the personal shake axis.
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
    private var nodPulseTailSign: Int = 0
    private var firstNodPulseTs: Double = -10
    private var shakePhaseSign: Int = 0
    private var shakePhaseStartTs: Double = -10

    private enum Release {
        case free
        case nod
        case shake(quietSince: TimeInterval?)
    }

    private var release: Release = .free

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

    private func clearPendingNod() {
        nodPhaseSign = 0
        nodPhaseStartTs = -10
        nodPulseTailSign = 0
        firstNodPulseTs = -10
    }

    public func reset() {
        release = .free
        clearPendingGesture()
    }

    public func clearPendingGesture(at boundary: IMUSample? = nil) {
        clearPendingNod()
        shakePhaseSign = 0
        guard let boundary else { return }
        let projected = profile.project(sample: boundary)
        if abs(projected.shake) >= config.shakePeakThreshold * 0.45 {
            release = .shake(quietSince: nil)
        } else if abs(projected.nod) >= config.nodPeakThreshold * 0.45 {
            release = .nod
        }
    }

    private func updateRelease(_ sample: IMUSample) {
        switch release {
        case .free: break
        case .nod:
            let projected = profile.project(sample: sample)
            if abs(projected.nod) < config.nodPeakThreshold * 0.45 &&
                abs(projected.shake) < config.shakePeakThreshold * 0.45 {
                release = .free
            }
        case .shake(let quietSince):
            if abs(profile.project(sample: sample).shake) >= config.shakePeakThreshold * 0.20 {
                release = .shake(quietSince: nil)
            } else if let quietSince {
                if sample.ts - quietSince >= config.shakeQuietDuration { release = .free }
            } else {
                release = .shake(quietSince: sample.ts)
            }
        }
    }

    public func process(
        sample: IMUSample,
        allowNod: Bool,
        allowShake: Bool
    ) -> HeadGestureEvent? {
        let ts = sample.ts

        updateRelease(sample)
        if case .nod = release { return nil }
        if allowShake, case .free = release {
            if let shakeEvent = detectShake(sample: sample) {
                release = .shake(quietSince: nil)
                clearPendingNod()
                return shakeEvent
            }
        } else {
            shakePhaseSign = 0
        }

        // 2. Unified Double Nod (two biphasic nod pulses within [doubleNodMinInterval, doubleNodMaxInterval]).
        if allowNod {
            if firstNodPulseTs > -9 && (ts - firstNodPulseTs) > config.doubleNodMaxInterval {
                firstNodPulseTs = -10
            }
            if detectNodPulse(sample: sample) {
                let elapsed = ts - firstNodPulseTs
                if firstNodPulseTs > -9 &&
                    elapsed >= config.doubleNodMinInterval &&
                    elapsed <= config.doubleNodMaxInterval {
                    firstNodPulseTs = -10
                    release = .nod
                    shakePhaseSign = 0
                    return .nod
                } else {
                    firstNodPulseTs = ts
                }
            }
        } else {
            clearPendingNod()
        }

        return nil
    }

    private func detectNodPulse(sample: IMUSample) -> Bool {
        let ts = sample.ts
        let proj = profile.project(sample: sample)
        let rx = proj.nod
        let crossAxis = max(abs(proj.shake), proj.residual)

        // Release tail guard once velocity drops below 45% of threshold or reverses direction.
        if nodPulseTailSign != 0 {
            let stillInTail = (nodPulseTailSign > 0 && rx > config.nodPeakThreshold * 0.45) ||
                (nodPulseTailSign < 0 && rx < -config.nodPeakThreshold * 0.45)
            if stillInTail {
                return false
            }
            nodPulseTailSign = 0
        }

        if crossAxis > max(config.nodMaxCrossAxis, abs(rx) * 0.60) {
            nodPhaseSign = 0
            return false
        }

        if nodPhaseSign != 0 && (ts - nodPhaseStartTs) > config.nodReversalWindow {
            nodPhaseSign = 0
        }

        if nodPhaseSign == 0 {
            if abs(rx) >= config.nodPeakThreshold {
                nodPhaseSign = rx > 0 ? 1 : -1
                nodPhaseStartTs = ts
            }
            return false
        } else {
            let oppositeThreshold = config.nodPeakThreshold * 0.65
            if (nodPhaseSign == -1 && rx >= oppositeThreshold) ||
               (nodPhaseSign == 1 && rx <= -oppositeThreshold) {
                nodPulseTailSign = rx > 0 ? 1 : -1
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
