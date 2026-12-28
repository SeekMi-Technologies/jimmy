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

    public static let zero = Vec3(x: 0, y: 0, z: 0)
    public static let unitX = Vec3(x: 1, y: 0, z: 0)
    public static let unitY = Vec3(x: 0, y: 1, z: 0)
    public static let unitZ = Vec3(x: 0, y: 0, z: 1)

    public var magnitude: Double {
        sqrt(x * x + y * y + z * z)
    }

    public func dot(_ other: Vec3) -> Double {
        x * other.x + y * other.y + z * other.z
    }

    public func scaled(by s: Double) -> Vec3 {
        Vec3(x: x * s, y: y * s, z: z * s)
    }

    public func subtracting(_ other: Vec3) -> Vec3 {
        Vec3(x: x - other.x, y: y - other.y, z: z - other.z)
    }

    public var normalized: Vec3 {
        let m = magnitude
        guard m > 1e-9 else { return .zero }
        return Vec3(x: x / m, y: y / m, z: z / m)
    }

    public func orthogonalized(against unitAxis: Vec3) -> Vec3 {
        let proj = unitAxis.scaled(by: dot(unitAxis))
        return subtracting(proj).normalized
    }
}

public struct GestureCalibrationProfile: Codable, Sendable, Equatable {
    public var calibratedAt: Date
    public var nodAxis: Vec3
    public var shakeAxis: Vec3
    public var nodPeakThreshold: Double
    public var shakePeakThreshold: Double
    public var nodMaxCrossAxis: Double
    public var shakeMaxCrossAxis: Double
    public var baselineNoiseFloor: Double
    public var sampleRateHz: Double
    public var isPersonalized: Bool

    public init(
        calibratedAt: Date = Date(),
        nodAxis: Vec3,
        shakeAxis: Vec3,
        nodPeakThreshold: Double,
        shakePeakThreshold: Double,
        nodMaxCrossAxis: Double,
        shakeMaxCrossAxis: Double,
        baselineNoiseFloor: Double,
        sampleRateHz: Double = 50.0,
        isPersonalized: Bool = true
    ) {
        self.calibratedAt = calibratedAt
        self.nodAxis = nodAxis
        self.shakeAxis = shakeAxis
        self.nodPeakThreshold = nodPeakThreshold
        self.shakePeakThreshold = shakePeakThreshold
        self.nodMaxCrossAxis = nodMaxCrossAxis
        self.shakeMaxCrossAxis = shakeMaxCrossAxis
        self.baselineNoiseFloor = baselineNoiseFloor
        self.sampleRateHz = sampleRateHz
        self.isPersonalized = isPersonalized
    }

    /// Baseline AirPods 4 profile (50Hz, `rx` nod axis, `rz` shake axis) used before personalized calibration.
    public static let defaultAirPods4 = GestureCalibrationProfile(
        calibratedAt: Date(timeIntervalSince1970: 0),
        nodAxis: .unitX,
        shakeAxis: .unitZ,
        nodPeakThreshold: 1.35,
        shakePeakThreshold: 2.2,
        nodMaxCrossAxis: 1.2,
        shakeMaxCrossAxis: 1.6,
        baselineNoiseFloor: 0.08,
        sampleRateHz: 50.0,
        isPersonalized: false
    )

    /// Projects an IMU sample's 3D angular velocity onto the personal nod, shake, and residual axes.
    public func project(sample: IMUSample) -> (nod: Double, shake: Double, residual: Double) {
        let omega = Vec3(x: sample.rx, y: sample.ry, z: sample.rz)
        let nod = omega.dot(nodAxis)
        let shake = omega.dot(shakeAxis)
        let reconstructed = Vec3(
            x: nodAxis.x * nod + shakeAxis.x * shake,
            y: nodAxis.y * nod + shakeAxis.y * shake,
            z: nodAxis.z * nod + shakeAxis.z * shake
        )
        let residual = omega.subtracting(reconstructed).magnitude
        return (nod: nod, shake: shake, residual: residual)
    }
}

public enum GestureCalibrationError: Error, Equatable, LocalizedError, Sendable {
    case insufficientStillSamples
    case excessiveStillnessMotion(Double)
    case insufficientNodSamples
    case insufficientShakeSamples
    case axesNotSeparable(Double)

    public var errorDescription: String? {
        switch self {
        case .insufficientStillSamples:
            return "Not enough stillness samples. Keep your head still for 2 seconds."
        case .excessiveStillnessMotion:
            return "Head moved too much during stillness. Try keeping still for 2 seconds."
        case .insufficientNodSamples:
            return "Could not detect 3 clear nods. Try nodding naturally 3 times."
        case .insufficientShakeSamples:
            return "Could not detect 3 clear shakes. Try shaking left and right 3 times."
        case .axesNotSeparable:
            return "Nod and shake motions overlapped too closely. Please retry calibration."
        }
    }
}

/// Pure, deterministic 3D axis & threshold fitting engine for personalized AirPods gesture calibration.
public enum GestureCalibrator {
    public static func fit(
        stillSamples: [IMUSample],
        nodSamples: [IMUSample],
        shakeSamples: [IMUSample],
        now: Date = Date()
    ) throws -> GestureCalibrationProfile {
        guard stillSamples.count >= 15 else {
            throw GestureCalibrationError.insufficientStillSamples
        }

        let stillMagnitudes = stillSamples
            .map { Vec3(x: $0.rx, y: $0.ry, z: $0.rz).magnitude }
            .sorted()
        let p95Index = min(stillMagnitudes.count - 1, Int(Double(stillMagnitudes.count) * 0.95))
        let noiseFloor = stillMagnitudes[p95Index]
        if noiseFloor > 1.2 {
            throw GestureCalibrationError.excessiveStillnessMotion(noiseFloor)
        }

        let activityFloor = max(0.60, noiseFloor * 2.5)
        guard let rawNodAxis = dominantAxis(samples: nodSamples, minMagnitude: activityFloor) else {
            throw GestureCalibrationError.insufficientNodSamples
        }

        // Align nodAxis sign so the initial swing of the user's nod bursts is negative (matching AirPods 4 DOWN = -rx).
        let nodAxis = alignNodSign(axis: rawNodAxis, samples: nodSamples, activityFloor: activityFloor)
        let nodPeaks = extractBurstPeaks(samples: nodSamples, axis: nodAxis, minPeak: activityFloor)
        guard nodPeaks.count >= 2 else {
            throw GestureCalibrationError.insufficientNodSamples
        }

        guard let rawShakeAxis = dominantAxis(samples: shakeSamples, minMagnitude: activityFloor) else {
            throw GestureCalibrationError.insufficientShakeSamples
        }

        let alignment = abs(nodAxis.dot(rawShakeAxis))
        if alignment > 0.70 {
            throw GestureCalibrationError.axesNotSeparable(alignment)
        }

        let shakeAxis = rawShakeAxis.orthogonalized(against: nodAxis)
        guard shakeAxis.magnitude > 0.5 else {
            throw GestureCalibrationError.axesNotSeparable(alignment)
        }

        let shakePeaks = extractBurstPeaks(samples: shakeSamples, axis: shakeAxis, minPeak: activityFloor)
        guard shakePeaks.count >= 2 else {
            throw GestureCalibrationError.insufficientShakeSamples
        }

        let medianNod = median(nodPeaks)
        let medianShake = median(shakePeaks)

        let nodThreshold = clamp(max(medianNod * 0.62, noiseFloor * 3.5), min: 0.70, max: 2.50)
        let shakeThreshold = clamp(max(medianShake * 0.62, noiseFloor * 3.5), min: 0.90, max: 3.50)
        guard medianNod >= nodThreshold * 1.12 else {
            throw GestureCalibrationError.insufficientNodSamples
        }
        guard medianShake >= shakeThreshold * 1.12 else {
            throw GestureCalibrationError.insufficientShakeSamples
        }
        let nodMaxCross = clamp(max(nodThreshold * 0.88, 0.90), min: 0.90, max: 2.00)
        let shakeMaxCross = clamp(max(shakeThreshold * 0.75, 1.10), min: 1.10, max: 2.40)

        let hz = estimateSampleRate(samples: stillSamples + nodSamples + shakeSamples)

        return GestureCalibrationProfile(
            calibratedAt: now,
            nodAxis: nodAxis,
            shakeAxis: shakeAxis,
            nodPeakThreshold: nodThreshold,
            shakePeakThreshold: shakeThreshold,
            nodMaxCrossAxis: nodMaxCross,
            shakeMaxCrossAxis: shakeMaxCross,
            baselineNoiseFloor: noiseFloor,
            sampleRateHz: hz,
            isPersonalized: true
        )
    }

    /// Principal eigenvector of the 3x3 angular-velocity scatter matrix via deterministic power iteration.
    public static func dominantAxis(samples: [IMUSample], minMagnitude: Double) -> Vec3? {
        var sxx = 0.0, sxy = 0.0, sxz = 0.0
        var syy = 0.0, syz = 0.0, szz = 0.0
        var activeCount = 0

        for s in samples {
            let v = Vec3(x: s.rx, y: s.ry, z: s.rz)
            guard v.magnitude >= minMagnitude else { continue }
            sxx += v.x * v.x
            sxy += v.x * v.y
            sxz += v.x * v.z
            syy += v.y * v.y
            syz += v.y * v.z
            szz += v.z * v.z
            activeCount += 1
        }

        guard activeCount >= 4 else { return nil }

        // Start from the axis with largest diagonal variance to guarantee fast, deterministic convergence.
        var vec: Vec3
        if sxx >= syy && sxx >= szz {
            vec = Vec3(x: 1, y: 0.1, z: 0.1).normalized
        } else if syy >= sxx && syy >= szz {
            vec = Vec3(x: 0.1, y: 1, z: 0.1).normalized
        } else {
            vec = Vec3(x: 0.1, y: 0.1, z: 1).normalized
        }

        for _ in 0..<24 {
            let next = Vec3(
                x: sxx * vec.x + sxy * vec.y + sxz * vec.z,
                y: sxy * vec.x + syy * vec.y + syz * vec.z,
                z: sxz * vec.x + syz * vec.y + szz * vec.z
            ).normalized
            if next.magnitude < 1e-9 { return nil }
            vec = next
        }

        return vec.magnitude > 0.5 ? vec : nil
    }

    private static func alignNodSign(axis: Vec3, samples: [IMUSample], activityFloor: Double) -> Vec3 {
        var negativeFirstCount = 0
        var positiveFirstCount = 0
        var inBurst = false
        var lastActiveTs = -100.0

        for s in samples {
            let proj = Vec3(x: s.rx, y: s.ry, z: s.rz).dot(axis)
            if abs(proj) >= activityFloor {
                if !inBurst && (s.ts - lastActiveTs) >= 0.25 {
                    if proj < 0 { negativeFirstCount += 1 } else { positiveFirstCount += 1 }
                    inBurst = true
                }
                lastActiveTs = s.ts
            } else if (s.ts - lastActiveTs) >= 0.25 {
                inBurst = false
            }
        }

        if positiveFirstCount > negativeFirstCount {
            return axis.scaled(by: -1)
        }
        return axis
    }

    public static func extractBurstPeaks(samples: [IMUSample], axis: Vec3, minPeak: Double) -> [Double] {
        var peaks: [Double] = []
        var currentPeak = 0.0
        var inBurst = false
        var hasSplitBurst = false
        var burstStartTs = -100.0
        var lastActiveTs = -100.0

        for s in samples {
            let mag = abs(Vec3(x: s.rx, y: s.ry, z: s.rz).dot(axis))
            if mag >= minPeak {
                if !inBurst && (s.ts - lastActiveTs) >= 0.22 {
                    inBurst = true
                    hasSplitBurst = false
                    burstStartTs = s.ts
                    currentPeak = mag
                } else if inBurst {
                    currentPeak = max(currentPeak, mag)
                    // Support continuous unpaused repetitions (e.g. continuous left-right-left-right shakes)
                    if (s.ts - burstStartTs) >= 0.55 {
                        peaks.append(currentPeak)
                        burstStartTs = s.ts
                        hasSplitBurst = true
                        currentPeak = mag
                    }
                }
                lastActiveTs = s.ts
            } else if inBurst && (s.ts - lastActiveTs) >= 0.20 {
                if !hasSplitBurst || (lastActiveTs - burstStartTs) >= 0.25 {
                    peaks.append(currentPeak)
                }
                currentPeak = 0
                inBurst = false
                hasSplitBurst = false
            }
        }

        if inBurst && currentPeak >= minPeak && (!hasSplitBurst || (lastActiveTs - burstStartTs) >= 0.25) {
            peaks.append(currentPeak)
        }
        return peaks
    }

    private static func estimateSampleRate(samples: [IMUSample]) -> Double {
        guard samples.count >= 2 else { return 50.0 }
        var dts: [Double] = []
        for i in 1..<samples.count {
            let dt = samples[i].ts - samples[i - 1].ts
            if dt > 0.005 && dt < 0.1 {
                dts.append(dt)
            }
        }
        guard !dts.isEmpty else { return 50.0 }
        let medDt = median(dts)
        return medDt > 0 ? clamp(1.0 / medDt, min: 20.0, max: 120.0) : 50.0
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }

    private static func clamp(_ v: Double, min lo: Double, max hi: Double) -> Double {
        Swift.min(Swift.max(v, lo), hi)
    }
}

public enum CalibrationStep: Equatable, Sendable {
    case still(progress: Double)
    case nod(completed: Int, target: Int)
    case shake(completed: Int, target: Int)
    case sandbox(GestureCalibrationProfile)
    case failed(String)

    public var stepIndex: Int {
        switch self {
        case .still: return 0
        case .nod: return 1
        case .shake: return 2
        case .sandbox: return 3
        case .failed: return 0
        }
    }
}

public enum SandboxFeedback: Equatable, Sendable {
    case none
    case nodDetected
    case shakeDetected
}

public enum CalibrationTransitionEvent: Equatable, Sendable {
    case stepEntered(CalibrationStep)
    case burstRecorded(step: CalibrationStep)
    case profileFitted(GestureCalibrationProfile)
    case failed(String)
    case sandboxEvent(SandboxFeedback)
}

/// Pure, UI-independent state machine for the 4-step personalized gesture calibration flow:
/// 1. Stillness (2.0s) -> measures noise floor & captures attitude tare
/// 2. Nod naturally x3 -> records 3D angular velocity bursts
/// 3. Shake left & right x3 -> records 3D angular velocity bursts
/// 4. Fits personal `GestureCalibrationProfile` and enters live gesture sandbox
public final class CalibrationSessionEngine: @unchecked Sendable {
    public let stillnessDuration: Double
    public let targetRepetitions: Int

    public private(set) var step: CalibrationStep = .still(progress: 0)
    public private(set) var tarePitch: Double = 0
    public private(set) var tareRoll: Double = 0
    public private(set) var tareYaw: Double = 0
    public private(set) var latestRelativeAttitude: (pitch: Double, roll: Double, yaw: Double) = (0, 0, 0)
    public private(set) var latestProjection: (nod: Double, shake: Double) = (0, 0)
    public private(set) var activeProfile: GestureCalibrationProfile
    public private(set) var sandboxFeedback: SandboxFeedback = .none
    public private(set) var isCoolingDown: Bool = false
    public private(set) var canRetryShakeOnly: Bool = false

    private var stillSamples: [IMUSample] = []
    private var nodSamples: [IMUSample] = []
    private var shakeSamples: [IMUSample] = []

    private var stepStartTs: Double?
    private var inBurst: Bool = false
    private var burstStartTs: Double = -100
    private var lastActiveTs: Double = -100
    private var cooldownUntilTs: Double = -100
    private var transitionHoldUntilTs: Double = -100
    private var completedBursts: Int = 0
    private var sandboxDetector: HeadGestureDetector

    public init(
        initialProfile: GestureCalibrationProfile = .defaultAirPods4,
        stillnessDuration: Double = 2.0,
        targetRepetitions: Int = 3
    ) {
        self.activeProfile = initialProfile
        self.stillnessDuration = stillnessDuration
        self.targetRepetitions = targetRepetitions
        self.sandboxDetector = HeadGestureDetector(profile: initialProfile)
    }

    public func restart() -> CalibrationTransitionEvent {
        stillSamples.removeAll()
        nodSamples.removeAll()
        shakeSamples.removeAll()
        activeProfile = .defaultAirPods4
        sandboxDetector = HeadGestureDetector(profile: .defaultAirPods4)
        stepStartTs = nil
        inBurst = false
        burstStartTs = -100
        lastActiveTs = -100
        cooldownUntilTs = -100
        transitionHoldUntilTs = -100
        completedBursts = 0
        isCoolingDown = false
        canRetryShakeOnly = false
        sandboxFeedback = .none
        step = .still(progress: 0)
        return .stepEntered(step)
    }

    public func retryShakeStep() -> CalibrationTransitionEvent {
        guard canRetryShakeOnly else { return restart() }
        shakeSamples.removeAll()
        inBurst = false
        burstStartTs = -100
        lastActiveTs = -100
        cooldownUntilTs = -100
        transitionHoldUntilTs = -100
        completedBursts = 0
        isCoolingDown = false
        canRetryShakeOnly = false
        step = .shake(completed: 0, target: targetRepetitions)
        return .stepEntered(step)
    }

    public func enterSandbox(with profile: GestureCalibrationProfile) -> CalibrationTransitionEvent {
        activeProfile = profile
        sandboxDetector = HeadGestureDetector(profile: profile)
        sandboxFeedback = .none
        isCoolingDown = false
        canRetryShakeOnly = false
        step = .sandbox(profile)
        return .stepEntered(step)
    }

    public func tare(pitch: Double, roll: Double, yaw: Double) {
        tarePitch = pitch
        tareRoll = roll
        tareYaw = yaw
    }

    @discardableResult
    public func ingest(_ sample: IMUSample) -> [CalibrationTransitionEvent] {
        latestRelativeAttitude = (
            pitch: sample.pitch - tarePitch,
            roll: sample.roll - tareRoll,
            yaw: sample.yaw - tareYaw
        )
        let proj = activeProfile.project(sample: sample)
        latestProjection = (nod: proj.nod, shake: proj.shake)

        switch step {
        case .still:
            return processStill(sample)
        case .nod:
            return processRepetition(sample, isNod: true)
        case .shake:
            return processRepetition(sample, isNod: false)
        case .sandbox:
            return processSandbox(sample)
        case .failed:
            return []
        }
    }

    private func processStill(_ sample: IMUSample) -> [CalibrationTransitionEvent] {
        if stepStartTs == nil {
            stepStartTs = sample.ts
        }
        stillSamples.append(sample)
        let elapsed = max(0, sample.ts - (stepStartTs ?? sample.ts))
        let progress = min(1.0, elapsed / stillnessDuration)

        if elapsed >= stillnessDuration && stillSamples.count >= 15 {
            // Capture mean attitude during stillness as tare reference for 3D avatar tracking.
            let count = Double(stillSamples.count)
            tarePitch = stillSamples.reduce(0) { $0 + $1.pitch } / count
            tareRoll = stillSamples.reduce(0) { $0 + $1.roll } / count
            tareYaw = stillSamples.reduce(0) { $0 + $1.yaw } / count

            let mags = stillSamples.map { Vec3(x: $0.rx, y: $0.ry, z: $0.rz).magnitude }.sorted()
            let p95 = mags[min(mags.count - 1, Int(Double(mags.count) * 0.95))]
            if p95 > 1.2 {
                let msg = GestureCalibrationError.excessiveStillnessMotion(p95).localizedDescription
                step = .failed(msg)
                return [.failed(msg)]
            }

            stepStartTs = nil
            inBurst = false
            burstStartTs = -100
            lastActiveTs = -100
            cooldownUntilTs = -100
            transitionHoldUntilTs = sample.ts + 0.45
            completedBursts = 0
            isCoolingDown = true
            step = .nod(completed: 0, target: targetRepetitions)
            return [.stepEntered(step)]
        } else {
            step = .still(progress: progress)
            return []
        }
    }

    private func processRepetition(_ sample: IMUSample, isNod: Bool) -> [CalibrationTransitionEvent] {
        // Drop transition-buffer samples so tail motion from the previous step never contaminates PCA.
        if sample.ts < transitionHoldUntilTs {
            isCoolingDown = true
            return []
        }

        if isNod {
            nodSamples.append(sample)
        } else {
            shakeSamples.append(sample)
        }

        let mag = Vec3(x: sample.rx, y: sample.ry, z: sample.rz).magnitude

        // Paced cooldown between individual repetitions to prevent 1 nod/shake from double-counting.
        if sample.ts < cooldownUntilTs {
            isCoolingDown = true
            if mag >= 0.70 {
                lastActiveTs = sample.ts
            }
            return []
        }
        isCoolingDown = false

        let burstThreshold = 1.10
        let quietThreshold = 0.65
        let settleRequired = 0.28

        var repCompleted = false
        if mag >= burstThreshold {
            if !inBurst {
                inBurst = true
                burstStartTs = sample.ts
            } else if !isNod && (sample.ts - burstStartTs) >= 0.95 {
                // Allow continuous unpaused left-right shakes to advance without stalling,
                // and close the burst so stillness after cooldown cannot count a phantom rep.
                inBurst = false
                burstStartTs = sample.ts
                repCompleted = true
            }
            lastActiveTs = sample.ts
        } else if mag >= quietThreshold && inBurst {
            // Keep extending the active window while the return swing is still finishing.
            lastActiveTs = sample.ts
        } else if inBurst && (sample.ts - lastActiveTs) >= settleRequired {
            inBurst = false
            repCompleted = true
        }

        if repCompleted {
            completedBursts += 1
            if isNod {
                if completedBursts >= targetRepetitions {
                    completedBursts = 0
                    inBurst = false
                    burstStartTs = -100
                    lastActiveTs = -100
                    cooldownUntilTs = -100
                    // 1.0s transition guard before recording shake samples so nod tail never leaks into shake PCA.
                    transitionHoldUntilTs = sample.ts + 1.0
                    isCoolingDown = true
                    step = .shake(completed: 0, target: targetRepetitions)
                    return [.burstRecorded(step: .nod(completed: targetRepetitions, target: targetRepetitions)), .stepEntered(step)]
                } else {
                    cooldownUntilTs = sample.ts + 0.85
                    isCoolingDown = true
                    step = .nod(completed: completedBursts, target: targetRepetitions)
                    return [.burstRecorded(step: step)]
                }
            } else {
                if completedBursts >= targetRepetitions {
                    do {
                        let fitted = try GestureCalibrator.fit(
                            stillSamples: stillSamples,
                            nodSamples: nodSamples,
                            shakeSamples: shakeSamples
                        )
                        activeProfile = fitted
                        sandboxDetector = HeadGestureDetector(profile: fitted)
                        sandboxFeedback = .none
                        isCoolingDown = false
                        canRetryShakeOnly = false
                        step = .sandbox(fitted)
                        return [
                            .burstRecorded(step: .shake(completed: targetRepetitions, target: targetRepetitions)),
                            .profileFitted(fitted),
                            .stepEntered(step)
                        ]
                    } catch {
                        let msg = error.localizedDescription
                        isCoolingDown = false
                        if let calErr = error as? GestureCalibrationError {
                            switch calErr {
                            case .insufficientShakeSamples, .axesNotSeparable:
                                canRetryShakeOnly = true
                            default:
                                canRetryShakeOnly = false
                            }
                        } else {
                            canRetryShakeOnly = false
                        }
                        step = .failed(msg)
                        return [.failed(msg)]
                    }
                } else {
                    cooldownUntilTs = sample.ts + 0.75
                    isCoolingDown = true
                    step = .shake(completed: completedBursts, target: targetRepetitions)
                    return [.burstRecorded(step: step)]
                }
            }
        }
        return []
    }

    private func processSandbox(_ sample: IMUSample) -> [CalibrationTransitionEvent] {
        if let event = sandboxDetector.process(sample: sample, allowNod: true, allowShake: true) {
            let fb: SandboxFeedback = (event == .nod) ? .nodDetected : .shakeDetected
            sandboxFeedback = fb
            return [.sandboxEvent(fb)]
        }
        return []
    }
}
