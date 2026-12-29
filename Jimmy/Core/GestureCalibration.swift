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

/// Learn the user's rhythm without encouraging harder taps.
struct TapCalibration {
    private(set) var intervals: [TimeInterval] = []

    mutating func record(_ interval: TimeInterval, preserving profile: GestureCalibrationProfile) -> GestureCalibrationProfile? {
        guard intervals.count < 2 else { return nil }
        if let first = intervals.first, abs(first - interval) > 0.14 {
            intervals.removeAll()
        }
        intervals.append(interval)
        guard intervals.count == 2 else { return nil }
        var fitted = profile
        fitted.tapInterval = (intervals[0] + intervals[1]) / 2
        fitted.calibratedAt = Date()
        return fitted
    }
}
