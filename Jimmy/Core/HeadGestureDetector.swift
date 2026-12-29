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
    case doubleTap(interval: TimeInterval)
    case shake
}

extension IMUSample {
    func follows(_ previous: IMUSample) -> Bool {
        sensorLocation == previous.sensorLocation && (0.001...0.030).contains(ts - previous.ts)
    }

    var rotation: Vec3 { Vec3(x: rx, y: ry, z: rz) }
    var acceleration: Vec3 { Vec3(x: ax, y: ay, z: az) }
}

/// Detect local impacts on the streaming right AirPod, independently of head orientation.
private struct RightEarTapDetector {
    private var history: [IMUSample] = []
    private var lastImpact: TimeInterval?
    private var firstTap: TimeInterval?
    private var pending: (second: TimeInterval, interval: TimeInterval)?

    var isTrackingTap: Bool { firstTap != nil || pending != nil }

    mutating func process(_ sample: IMUSample, profile: GestureCalibrationProfile) -> TimeInterval? {
        let window = profile.tapWindow
        guard sample.sensorLocation == .right else { return nil }
        if let firstTap, sample.ts - firstTap > window.upperBound {
            self.firstTap = nil
        }
        defer {
            history.append(sample)
            if history.count > 60 { history.removeFirst() }
        }
        // At 50 Hz the settling window normally spans eight samples.
        // Removing or reseating the bud tends to produce sustained rotation here.
        if let pending {
            guard sample.ts - pending.second >= 0.215 else { return nil }
            self.pending = nil
            let settled = history.drop { $0.ts - pending.second < 0.07 }
            let tail = settled + [sample]
            guard tail.count >= 5, meanSquare(tail, of: \.rotation) < 2 * 2 else { return nil }
            guard hasDistinctPeaks(first: pending.second - pending.interval, second: pending.second, end: sample)
            else { return nil }
            return pending.interval
        }

        guard let previous = history.last,
              sample.ts - (lastImpact ?? -.infinity) > 0.14 else { return nil }
        let impact = TapImpact(sample, previous: previous, earlier: history.dropLast().last)
        let limit = profile.tapSensitivity ?? .standard
        guard impact.acceleration > limit.acceleration, impact.rotation > limit.rotation else { return nil }
        lastImpact = sample.ts

        if let firstTap, window.contains(sample.ts - firstTap) {
            let between = history.drop { $0.ts - firstTap < 0.075 }
            if between.count >= 3, meanSquare(between, of: \.acceleration) < 0.15 * 0.15 {
                pending = (sample.ts, sample.ts - firstTap)
                self.firstTap = nil
                return nil
            }
        }
        // Rotation can precede the acceleration spike by one frame.
        let baseline = history.dropLast().suffix(10)
        firstTap = nil
        if baseline.count == 10,
           meanSquare(baseline, of: \.acceleration) < 0.12 * 0.12,
           meanSquare(baseline, of: \.rotation) < 0.8 * 0.8 {
            firstTap = sample.ts
        }
        return nil
    }

    /// Light taps must stand out from motion both around and between the impacts.
    private func hasDistinctPeaks(first: TimeInterval, second: TimeInterval, end: IMUSample) -> Bool {
        let curve = TapImpact.curve(history + [end])
        func peak(at time: TimeInterval) -> Double {
            curve.filter { abs($0.time - time) < 0.045 }.map(\.strength).max() ?? 0
        }
        func median(from start: TimeInterval, to stop: TimeInterval) -> Double {
            let values = curve.filter { $0.time >= start && $0.time <= stop }.map(\.strength).sorted()
            return values.isEmpty ? .infinity : values[values.count / 2]
        }
        let weaker = min(peak(at: first), peak(at: second))
        // Strength is the product of two changes. Compare with 6x the baseline
        // and 2.5x the ring-down noise on the geometric-mean scale.
        return weaker > 36 * median(from: first - 0.24, to: first - 0.035)
            && weaker > 6.25 * median(from: first + 0.075, to: second - 0.035)
            && weaker > 6.25 * median(from: second + 0.07, to: end.ts)
    }

    private func meanSquare(_ samples: ArraySlice<IMUSample>, of path: KeyPath<IMUSample, Vec3>) -> Double {
        samples.reduce(0) { $0 + $1[keyPath: path].magnitudeSquared } / Double(samples.count)
    }
}

public final class HeadGestureDetector {
    public var profile: GestureCalibrationProfile {
        didSet { reset() }
    }

    private var taps = RightEarTapDetector()
    private var previous: IMUSample?
    private var blockedUntil: TimeInterval = -.infinity
    private var shakeStart: (time: TimeInterval, velocity: Double)?
    private var waitingForRelease = false
    private var quietSince: TimeInterval?
    private var nodStartedAt: TimeInterval?
    private var nodPrevious: IMUSample?

    public init(profile: GestureCalibrationProfile = .defaultAirPods4) {
        self.profile = profile
    }

    public func reset() {
        previous = nil
        blockedUntil = -.infinity
        waitingForRelease = false
        clearPendingGesture()
    }

    public func clearPendingGesture(at boundary: IMUSample? = nil) {
        nodStartedAt = nil
        nodPrevious = nil
        taps = RightEarTapDetector()
        shakeStart = nil
        quietSince = nil
        if let boundary, abs(boundary.rotation.dot(profile.shakeAxis)) >= profile.shakePeakThreshold * 0.45 {
            waitingForRelease = true
        }
    }

    /// One deliberate down-and-back pitch motion or a yaw reversal after a rest prompt.
    enum RestAnswer { case start, extend }

    func restAnswer(_ sample: IMUSample, allowShake: Bool) -> RestAnswer? {
        if process(sample: sample, allowTap: false, allowShake: allowShake) == .shake { return .extend }
        defer { nodPrevious = sample }
        guard let previous = nodPrevious, sample.follows(previous) else {
            nodStartedAt = nil
            return nil
        }
        let pitch = sample.rotation.dot(profile.nodAxis)
        let priorPitch = previous.rotation.dot(profile.nodAxis)
        guard sample.rotation.magnitudeSquared - pitch * pitch < 1.6 * 1.6 else {
            nodStartedAt = nil
            return nil
        }
        if let start = nodStartedAt {
            let elapsed = sample.ts - start
            if elapsed > 0.65 { nodStartedAt = nil }
            if (0.06...0.65).contains(elapsed), pitch > 1.45, priorPitch > 0.85 {
                nodStartedAt = nil
                return .start
            }
        } else if pitch < -1.8, priorPitch < -1.0 {
            nodStartedAt = sample.ts
        }
        return nil
    }

    public func process(sample: IMUSample, allowTap: Bool, allowShake: Bool) -> HeadGestureEvent? {
        if let previous, !sample.follows(previous) {
            // A gap invalidates a partial gesture, but cannot prove a shake ended.
            clearPendingGesture()
            self.previous = nil
        }
        let prior = previous
        previous = sample
        guard sample.ts >= blockedUntil else { return nil }
        if allowTap {
            if let interval = taps.process(sample, profile: profile) {
                clearPendingGesture()
                // Settling already takes ~220 ms. Allow a fresh baseline for pairs a second apart.
                blockedUntil = sample.ts + 0.30
                return .doubleTap(interval: interval)
            }
            // A shell impact can also rotate the bud. Never use that motion to skip.
            if taps.isTrackingTap {
                shakeStart = nil
                return nil
            }
        } else {
            taps = RightEarTapDetector()
        }

        let yaw = sample.rotation.dot(profile.shakeAxis)
        if waitingForRelease {
            if abs(yaw) >= profile.shakePeakThreshold * 0.20 {
                quietSince = nil
            } else if let quietSince {
                if sample.ts - quietSince >= 0.10 { waitingForRelease = false }
            } else {
                quietSince = sample.ts
            }
            return nil
        }
        guard allowShake, abs(sample.rotation.dot(profile.nodAxis)) <= max(profile.shakeMaxCrossAxis, abs(yaw) * 0.55) else {
            shakeStart = nil
            return nil
        }
        // An isolated impact can have a large yaw component. Require sustained motion
        // before accepting the reversal as a skip.
        if let start = shakeStart, sample.ts - start.time <= 0.55 {
            if yaw * start.velocity < 0, abs(yaw) >= profile.shakePeakThreshold * 0.72 {
                clearPendingGesture()
                waitingForRelease = true
                return .shake
            }
        } else if let prior, abs(yaw) >= profile.shakePeakThreshold,
                  yaw * prior.rotation.dot(profile.shakeAxis) > 0,
                  abs(prior.rotation.dot(profile.shakeAxis)) > profile.shakePeakThreshold * 0.45 {
            shakeStart = (sample.ts, yaw)
        }
        return nil
    }
}
