import Foundation
import Testing
@testable import Jimmy

struct GestureCalibrationTests {
    private func makeSamples(
        startTs: Double = 0,
        count: Int,
        dt: Double = 1.0 / 50.0,
        omegaAt: (Int) -> Vec3,
        attitudeAt: (Int) -> (pitch: Double, roll: Double, yaw: Double) = { _ in (0, 0, 0) }
    ) -> [IMUSample] {
        var samples: [IMUSample] = []
        var ts = startTs
        for i in 0..<count {
            let w = omegaAt(i)
            let att = attitudeAt(i)
            samples.append(
                IMUSample(
                    ts: ts,
                    pitch: att.pitch,
                    roll: att.roll,
                    yaw: att.yaw,
                    rx: w.x,
                    ry: w.y,
                    rz: w.z,
                    gx: 0,
                    gy: -1,
                    gz: 0,
                    ax: 0,
                    ay: 0,
                    az: 0,
                    label: "calibration"
                )
            )
            ts += dt
        }
        return samples
    }

    private func makeGestureSequence(
        startTs: Double,
        axis: Vec3,
        amplitude: Double,
        repetitions: Int,
        dt: Double = 1.0 / 50.0
    ) -> [IMUSample] {
        var result: [IMUSample] = []
        var ts = startTs
        let unit = axis.normalized

        for _ in 0..<repetitions {
            // Down / first swing (negative along axis)
            for i in 0..<6 {
                let s = sin(Double(i + 1) / 7.0 * .pi) * -amplitude
                let w = unit.scaled(by: s)
                result.append(IMUSample(ts: ts, pitch: 0, roll: 0, yaw: 0, rx: w.x, ry: w.y, rz: w.z, gx: 0, gy: -1, gz: 0, ax: 0, ay: 0, az: 0, label: "cal"))
                ts += dt
            }
            // Return swing (positive along axis)
            for i in 0..<6 {
                let s = sin(Double(i + 1) / 7.0 * .pi) * amplitude
                let w = unit.scaled(by: s)
                result.append(IMUSample(ts: ts, pitch: 0, roll: 0, yaw: 0, rx: w.x, ry: w.y, rz: w.z, gx: 0, gy: -1, gz: 0, ax: 0, ay: 0, az: 0, label: "cal"))
                ts += dt
            }
            // Quiet gap between reps (0.40s)
            for _ in 0..<20 {
                result.append(IMUSample(ts: ts, pitch: 0, roll: 0, yaw: 0, rx: 0, ry: 0, rz: 0, gx: 0, gy: -1, gz: 0, ax: 0, ay: 0, az: 0, label: "cal"))
                ts += dt
            }
        }
        return result
    }

    @Test func rotatedWearingAngle30DegreesRecoversAxesAndDetectsGestures() throws {
        // Rotate standard AirPods 4 axes by 30 deg around Y (tilted ear / wearing angle).
        let theta = 30.0 * .pi / 180.0
        let trueNodAxis = Vec3(x: cos(theta), y: 0.12, z: sin(theta)).normalized
        let trueShakeAxis = Vec3(x: -sin(theta), y: 0.08, z: cos(theta)).orthogonalized(against: trueNodAxis)

        let still = makeSamples(startTs: 0, count: 100) { i in
            Vec3(x: sin(Double(i)) * 0.03, y: cos(Double(i)) * 0.02, z: 0.02)
        }
        let nods = makeGestureSequence(startTs: 3.0, axis: trueNodAxis, amplitude: 2.1, repetitions: 3)
        let shakes = makeGestureSequence(startTs: 6.0, axis: trueShakeAxis, amplitude: 2.8, repetitions: 3)

        let profile = try GestureCalibrator.fit(stillSamples: still, nodSamples: nods, shakeSamples: shakes)

        #expect(profile.isPersonalized)
        // Recovered axes match true rotated axes within < 3 degrees (dot > 0.998)
        #expect(profile.nodAxis.dot(trueNodAxis) > 0.998)
        #expect(abs(profile.shakeAxis.dot(trueShakeAxis)) > 0.998)
        // Nod & shake axes are strictly orthogonal
        #expect(abs(profile.nodAxis.dot(profile.shakeAxis)) < 0.01)

        // Feed a rotated double nod at 30 deg -> MUST fire with personalized profile!
        let detector = HeadGestureDetector(profile: profile)
        let rotatedDoubleNod = makeGestureSequence(startTs: 10.0, axis: trueNodAxis, amplitude: 2.1, repetitions: 2)

        var events: [HeadGestureEvent] = []
        for s in rotatedDoubleNod {
            if let e = detector.process(sample: s, allowNod: true, allowShake: true) {
                events.append(e)
            }
        }
        #expect(events == [.nod])

        let rotatedShake = makeGestureSequence(startTs: 15.0, axis: trueShakeAxis, amplitude: 2.7, repetitions: 1)
        events.removeAll()
        for s in rotatedShake {
            if let e = detector.process(sample: s, allowNod: true, allowShake: true) {
                events.append(e)
            }
        }
        #expect(events == [.shake])
    }

    @Test func gentleVsEnergeticUsersFitDistinctPersonalThresholds() throws {
        let still = makeSamples(startTs: 0, count: 100) { _ in Vec3(x: 0.03, y: 0.02, z: 0.02) }

        // Gentle user: natural nod peak ~1.25 rad/s (below default 1.35 rad/s!)
        let gentleNods = makeGestureSequence(startTs: 3.0, axis: .unitX, amplitude: 1.25, repetitions: 3)
        let gentleShakes = makeGestureSequence(startTs: 6.0, axis: .unitZ, amplitude: 1.90, repetitions: 3)
        let gentleProfile = try GestureCalibrator.fit(stillSamples: still, nodSamples: gentleNods, shakeSamples: gentleShakes)

        // Energetic user: natural nod peak ~3.20 rad/s
        let heavyNods = makeGestureSequence(startTs: 3.0, axis: .unitX, amplitude: 3.20, repetitions: 3)
        let heavyShakes = makeGestureSequence(startTs: 6.0, axis: .unitZ, amplitude: 4.10, repetitions: 3)
        let heavyProfile = try GestureCalibrator.fit(stillSamples: still, nodSamples: heavyNods, shakeSamples: heavyShakes)

        #expect(gentleProfile.nodPeakThreshold < 1.0)
        #expect(heavyProfile.nodPeakThreshold > 1.8)
        #expect(gentleProfile.shakePeakThreshold < heavyProfile.shakePeakThreshold)

        // Gentle 1.15 rad/s double nod MUST trigger with gentleProfile, and MUST NOT trigger with heavyProfile
        let testDoubleNod = makeGestureSequence(startTs: 10.0, axis: .unitX, amplitude: 1.15, repetitions: 2)

        let gentleDetector = HeadGestureDetector(profile: gentleProfile)
        let heavyDetector = HeadGestureDetector(profile: heavyProfile)

        let gentleEvents = testDoubleNod.compactMap { gentleDetector.process(sample: $0, allowNod: true, allowShake: true) }
        let heavyEvents = testDoubleNod.compactMap { heavyDetector.process(sample: $0, allowNod: true, allowShake: true) }

        #expect(gentleEvents == [.nod])
        #expect(heavyEvents.isEmpty)
    }

    @Test func rejectsExcessiveStillnessMotionAndNonSeparableAxes() {
        let noisyStill = makeSamples(startTs: 0, count: 100) { _ in Vec3(x: 1.8, y: 0.2, z: 0.1) }
        let nods = makeGestureSequence(startTs: 3.0, axis: .unitX, amplitude: 2.0, repetitions: 3)
        let shakes = makeGestureSequence(startTs: 6.0, axis: .unitZ, amplitude: 2.5, repetitions: 3)

        #expect(throws: GestureCalibrationError.self) {
            _ = try GestureCalibrator.fit(stillSamples: noisyStill, nodSamples: nods, shakeSamples: shakes)
        }

        // Same axis for both nod and shake -> axesNotSeparable
        let cleanStill = makeSamples(startTs: 0, count: 100) { _ in Vec3(x: 0.03, y: 0.02, z: 0.02) }
        #expect(throws: GestureCalibrationError.self) {
            _ = try GestureCalibrator.fit(stillSamples: cleanStill, nodSamples: nods, shakeSamples: nods)
        }

        // Ultra-gentle shakes below minimum detectable threshold (< 1.0 rad/s) must be rejected
        let weakShakes = makeGestureSequence(startTs: 6.0, axis: .unitZ, amplitude: 0.85, repetitions: 3)
        #expect(throws: GestureCalibrationError.insufficientShakeSamples) {
            _ = try GestureCalibrator.fit(stillSamples: cleanStill, nodSamples: nods, shakeSamples: weakShakes)
        }
    }

    @Test func calibrationStoreRoundTripsAndClearsProfile() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("jimmy-cal-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = JSONGestureCalibrationStore(directory: tempDir)
        #expect(try store.loadProfile() == nil)

        let profile = GestureCalibrationProfile(
            calibratedAt: Date(timeIntervalSince1970: 1_798_500_000),
            nodAxis: Vec3(x: 0.866, y: 0.0, z: 0.5),
            shakeAxis: Vec3(x: -0.5, y: 0.0, z: 0.866),
            nodPeakThreshold: 1.12,
            shakePeakThreshold: 1.95,
            nodMaxCrossAxis: 1.05,
            shakeMaxCrossAxis: 1.46,
            baselineNoiseFloor: 0.06,
            sampleRateHz: 50.0,
            isPersonalized: true
        )

        try store.save(profile)
        let loaded = try store.loadProfile()
        #expect(loaded == profile)

        try store.clear()
        #expect(try store.loadProfile() == nil)
    }

    @Test func calibrationSessionEngineRunsFullFourStepFlowAndSandbox() {
        let engine = CalibrationSessionEngine(stillnessDuration: 2.0, targetRepetitions: 3)

        // Step 1: 2.2s stillness with tilted natural posture (pitch = -0.35 rad looking down at phone)
        let still = makeSamples(
            startTs: 0,
            count: 110,
            omegaAt: { _ in Vec3(x: 0.02, y: 0.01, z: 0.02) },
            attitudeAt: { _ in (pitch: -0.35, roll: 0.05, yaw: 0.1) }
        )
        var enteredNod = false
        for s in still {
            for ev in engine.ingest(s) {
                if case .stepEntered(.nod(0, 3)) = ev { enteredNod = true }
            }
        }
        #expect(enteredNod)
        #expect(abs(engine.tarePitch - (-0.35)) < 0.01)

        // Step 2: 3 paced natural nods (spaced >1.2s apart to respect 0.85s cooldown)
        var nods: [IMUSample] = []
        for rep in 0..<3 {
            nods += makeGestureSequence(startTs: 3.0 + Double(rep) * 1.6, axis: .unitX, amplitude: 2.2, repetitions: 1)
        }
        var enteredShake = false
        for s in nods {
            for ev in engine.ingest(s) {
                if case .stepEntered(.shake(0, 3)) = ev { enteredShake = true }
            }
        }
        #expect(enteredShake)

        // Step 3: 3 paced natural shakes (after 1.0s nod->shake transition buffer) -> fits profile & enters sandbox
        var shakes: [IMUSample] = []
        for rep in 0..<3 {
            shakes += makeGestureSequence(startTs: 9.0 + Double(rep) * 1.6, axis: .unitZ, amplitude: 2.9, repetitions: 1)
        }
        var fittedProfile: GestureCalibrationProfile?
        for s in shakes {
            for ev in engine.ingest(s) {
                if case .profileFitted(let p) = ev { fittedProfile = p }
            }
        }
        #expect(fittedProfile != nil)
        #expect(fittedProfile?.isPersonalized == true)

        // Step 4: Sandbox detects double nods and shakes cleanly, while ignoring single accidental nods
        let singleNod = HeadphoneMotionEngine.buildMockFrames(for: .nod, startTs: 14.0)
        var singleNodCount = 0
        for s in singleNod {
            for ev in engine.ingest(s) {
                if ev == .sandboxEvent(.nodDetected) { singleNodCount += 1 }
            }
        }
        #expect(singleNodCount == 0)

        let sandboxDN1 = HeadphoneMotionEngine.buildMockFrames(for: .doubleNod, startTs: 15.5)
        let sandboxDN2 = HeadphoneMotionEngine.buildMockFrames(for: .doubleNod, startTs: 17.5)
        var nodCount = 0
        for s in (sandboxDN1 + sandboxDN2) {
            for ev in engine.ingest(s) {
                if ev == .sandboxEvent(.nodDetected) { nodCount += 1 }
            }
        }
        #expect(nodCount == 2)

        let sandboxShake = HeadphoneMotionEngine.buildMockFrames(for: .shake, startTs: 20.0)
        var sawShake = false
        for s in sandboxShake {
            for ev in engine.ingest(s) {
                if ev == .sandboxEvent(.shakeDetected) { sawShake = true }
            }
        }
        #expect(sawShake)
    }

    @Test func continuousUnpausedShakesCompleteCalibrationWithoutStalling() {
        let engine = CalibrationSessionEngine(stillnessDuration: 2.0, targetRepetitions: 3)

        let still = makeSamples(startTs: 0, count: 110) { _ in Vec3(x: 0.02, y: 0.01, z: 0.02) }
        for s in still { _ = engine.ingest(s) }

        var nods: [IMUSample] = []
        for rep in 0..<3 {
            nods += makeGestureSequence(startTs: 3.0 + Double(rep) * 1.6, axis: .unitX, amplitude: 2.2, repetitions: 1)
        }
        for s in nods { _ = engine.ingest(s) }

        // Continuous sinusoidal left-right shakes starting after 1.0s transition buffer
        let continuousShakes = makeSamples(startTs: 9.0, count: 260) { i in
            let t = Double(i) / 50.0
            return Vec3(x: 0, y: 0, z: sin(t * 2.0 * .pi * 1.5) * 2.8)
        }
        var fittedProfile: GestureCalibrationProfile?
        for s in continuousShakes {
            for ev in engine.ingest(s) {
                if case .profileFitted(let p) = ev { fittedProfile = p }
            }
        }
        #expect(fittedProfile != nil)
        #expect(fittedProfile?.isPersonalized == true)
    }

    @Test func slowSingleNodDoesNotDoubleCountOnSettle() {
        let engine = CalibrationSessionEngine(stillnessDuration: 2.0, targetRepetitions: 3)
        let still = makeSamples(startTs: 0, count: 110) { _ in Vec3(x: 0.02, y: 0.01, z: 0.02) }
        for s in still { _ = engine.ingest(s) }
        #expect(engine.step == .nod(completed: 0, target: 3))

        // Single slow nod lasting 0.70s active + 0.40s settle + 0.30s bounce inside 0.85s cooldown
        var slowNod = makeSamples(startTs: 3.0, count: 35) { i in
            let phase = Double(i) / 35.0 * 2.0 * .pi
            return Vec3(x: -sin(phase) * 1.8, y: 0, z: 0)
        }
        slowNod += makeSamples(startTs: 3.70, count: 25) { _ in .zero }
        slowNod += makeSamples(startTs: 4.20, count: 10) { i in
            Vec3(x: sin(Double(i) / 10.0 * .pi) * 1.3, y: 0, z: 0)
        }

        for s in slowNod { _ = engine.ingest(s) }
        #expect(engine.step == .nod(completed: 1, target: 3))
    }
}
