import Foundation

public struct Vec3: Codable, Sendable, Equatable {
    public var x: Double
    public var y: Double
    public var z: Double

    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public var magnitudeSquared: Double { dot(self) }

    public func dot(_ other: Vec3) -> Double {
        x * other.x + y * other.y + z * other.z
    }

    public func distanceSquared(to other: Vec3) -> Double {
        Vec3(x: x - other.x, y: y - other.y, z: z - other.z).magnitudeSquared
    }
}

public struct GestureCalibrationProfile: Codable, Sendable, Equatable {
    public var calibratedAt: Date
    // Keep the original keys so existing shake axes and cross-axis limits survive upgrades.
    public var nodAxis: Vec3
    public var shakeAxis: Vec3
    public var shakePeakThreshold: Double
    public var shakeMaxCrossAxis: Double
    public var tapInterval: TimeInterval?
    var tapSensitivity: TapSensitivity?

    public static let defaultAirPods4 = GestureCalibrationProfile(
        calibratedAt: Date(timeIntervalSince1970: 0),
        nodAxis: Vec3(x: 1, y: 0, z: 0),
        shakeAxis: Vec3(x: 0, y: 0, z: 1),
        shakePeakThreshold: 2.2,
        shakeMaxCrossAxis: 1.6
    )

    var tapWindow: ClosedRange<TimeInterval> {
        let standard = 0.15...0.36
        guard let tapInterval, standard.contains(tapInterval) else { return standard }
        return (tapInterval - 0.09 ... tapInterval + 0.09).clamped(to: standard)
    }
}

struct TapSensitivity: Codable, Equatable, Sendable {
    let acceleration: Double
    let rotation: Double

    static let standard = TapSensitivity(acceleration: 0.10, rotation: 0.50)
}

/// Use the same two-frame rotation alignment when fitting and when listening live.
struct TapImpact {
    let time: TimeInterval
    let acceleration: Double
    let rotation: Double

    init(_ sample: IMUSample, previous: IMUSample, earlier: IMUSample?) {
        time = sample.ts
        acceleration = sqrt(sample.acceleration.distanceSquared(to: previous.acceleration))
        let leading = earlier.map { previous.rotation.distanceSquared(to: $0.rotation) } ?? 0
        rotation = sqrt(max(leading, sample.rotation.distanceSquared(to: previous.rotation)))
    }

    var strength: Double { acceleration * rotation }

    static func curve(_ samples: [IMUSample]) -> [TapImpact] {
        samples.indices.dropFirst(2).compactMap { index in
            let sample = samples[index]
            let previous = samples[index - 1]
            let earlier = samples[index - 2]
            guard sample.follows(previous), previous.follows(earlier) else { return nil }
            return TapImpact(sample, previous: previous, earlier: earlier)
        }
    }
}

enum TapCalibration {
    enum Failure: LocalizedError {
        case source, incomplete, unclear

        var errorDescription: String? {
            switch self {
            case .source: return "Motion switched ears. Wait for the right AirPod and try again."
            case .incomplete: return "Wait for motion, then leave a moment before and after tapping."
            case .unclear: return "Couldn’t isolate one pair. Hold still and try two light taps."
            }
        }
    }

    static func fit(_ samples: [IMUSample], preserving profile: GestureCalibrationProfile) throws -> GestureCalibrationProfile {
        guard samples.count >= 30 else { throw Failure.incomplete }
        guard samples.allSatisfy({ $0.sensorLocation == .right }) else { throw Failure.source }

        let impacts = TapImpact.curve(samples)
        guard impacts.count >= 25 else { throw Failure.incomplete }

        // A rebound can peak up to two frames after onset. Use peaks for strength
        // and let the live detector validate spacing from the actual onsets.
        guard let strongest = impacts.max(by: { $0.strength < $1.strength }),
              let other = impacts.filter({ (0.11...0.405).contains(abs($0.time - strongest.time)) })
                .max(by: { $0.strength < $1.strength }) else { throw Failure.unclear }
        let noise = impacts.filter { abs($0.time - strongest.time) > 0.10 && abs($0.time - other.time) > 0.10 }
        guard noise.count >= 10 else { throw Failure.incomplete }
        func threshold(_ key: KeyPath<TapImpact, Double>, ceiling: Double) throws -> Double {
            let weakerPeak = min(strongest[keyPath: key], other[keyPath: key])
            let medianNoise = noise.map { $0[keyPath: key] }.sorted()[noise.count / 2]
            guard weakerPeak > 6 * medianNoise else { throw Failure.unclear }
            // A hard calibration tap shouldn't force the user to keep tapping hard.
            return min(ceiling, max(5 * medianNoise, 0.65 * weakerPeak))
        }

        var fitted = profile
        fitted.tapSensitivity = try TapSensitivity(
            acceleration: threshold(\.acceleration, ceiling: TapSensitivity.standard.acceleration),
            rotation: threshold(\.rotation, ceiling: TapSensitivity.standard.rotation)
        )
        fitted.tapInterval = nil
        fitted.calibratedAt = Date()

        // Only save settings that reproduce the labeled pair through the workout path.
        let detector = HeadGestureDetector(profile: fitted)
        var matches = 0
        for sample in samples {
            switch detector.process(sample: sample, allowTap: true, allowShake: true) {
            case .doubleTap(let interval):
                // Allow two frames of rebound and one sample of settling jitter.
                // Both onsets must correspond to the labeled impacts.
                let secondDelay = sample.ts - max(strongest.time, other.time)
                let firstDelay = sample.ts - interval - min(strongest.time, other.time)
                let settlingWindow = 0.17...0.29
                guard settlingWindow.contains(firstDelay), settlingWindow.contains(secondDelay),
                      abs(firstDelay - secondDelay) <= 0.045 else { throw Failure.unclear }
                fitted.tapInterval = interval
                matches += 1
            case .shake: throw Failure.unclear
            case nil: break
            }
        }
        guard matches == 1 else { throw Failure.unclear }
        return fitted
    }
}
