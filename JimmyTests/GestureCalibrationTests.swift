import Foundation
import Testing
@testable import Jimmy

struct GestureCalibrationTests {
    private func lightPair(scale: Double = 1) -> [IMUSample] {
        (0..<60).map { index in
            let hit = index == 18 || index == 29
            let noise = Double(index % 2) * 0.002
            return IMUSample(ts: Double(index) / 50, pitch: 0, roll: 0, yaw: 0,
                             rx: 0, ry: 0, rz: hit ? 0.5 * scale : noise,
                             gx: 0, gy: -1, gz: 0, ax: hit ? 0.1 * scale : noise,
                             ay: 0, az: 0, label: "calibration", sensorLocation: .right)
        }
    }

    @Test func learnOneLightPairWithoutPassingOldThresholds() throws {
        var profile = GestureCalibrationProfile.defaultAirPods4
        profile.shakePeakThreshold = 1.9
        let detector = HeadGestureDetector(profile: profile)
        let samples = lightPair(scale: 0.75)
        let before = samples.compactMap { detector.process(sample: $0, allowTap: true, allowShake: true) }
        #expect(before.isEmpty)
        let fitted = try TapCalibration.fit(samples, preserving: profile)
        #expect(fitted.shakePeakThreshold == 1.9)
        #expect(fitted.tapWindow.contains(0.22))
        let limit = try #require(fitted.tapSensitivity)
        #expect(limit.acceleration < 0.1)
        #expect(limit.rotation < 0.5)
        detector.profile = fitted
        let after = lightPair(scale: 0.6).compactMap { detector.process(sample: $0, allowTap: true, allowShake: true) }
        #expect(after.count == 1)
        guard case .doubleTap = after.first else {
            Issue.record("Expected a slightly lighter tap to trigger")
            return
        }
    }

    @Test func spacingUsesOnsetsWhenFirstReboundIsStronger() throws {
        var samples = lightPair(scale: 0)
        for (index, strength) in [(18, 1.4), (19, -0.6), (26, 1.3)] {
            samples[index] = IMUSample(ts: samples[index].ts, pitch: 0, roll: 0, yaw: 0,
                                       rx: 0, ry: 0, rz: strength * 0.5, gx: 0, gy: -1, gz: 0,
                                       ax: strength * 0.1, ay: 0, az: 0, label: "calibration", sensorLocation: .right)
        }
        let profile = try TapCalibration.fit(samples, preserving: .defaultAirPods4)
        let interval = try #require(profile.tapInterval)
        #expect(abs(interval - 0.16) < 0.001)
    }

    @Test func noisyRecordingCannotRaiseDefaultLimits() throws {
        var samples = lightPair(scale: 3)
        for index in samples.indices where index != 18 && index != 29 {
            let sign = index.isMultiple(of: 2) ? 1.0 : -1.0
            samples[index] = IMUSample(ts: samples[index].ts, pitch: 0, roll: 0, yaw: 0,
                                       rx: 0, ry: 0, rz: sign * 0.06, gx: 0, gy: -1, gz: 0,
                                       ax: sign * 0.012, ay: 0, az: 0, label: "calibration", sensorLocation: .right)
        }
        let profile = try TapCalibration.fit(samples, preserving: .defaultAirPods4)
        #expect(profile.tapSensitivity == TapSensitivity.standard)
    }

    @Test func lightPairMustStandOutFromOngoingMotion() throws {
        let profile = try TapCalibration.fit(lightPair(), preserving: .defaultAirPods4)
        let detector = HeadGestureDetector(profile: profile)
        var samples = lightPair()
        for index in 6...15 {
            let sign = index.isMultiple(of: 2) ? 1.0 : -1.0
            samples[index] = IMUSample(ts: samples[index].ts, pitch: 0, roll: 0, yaw: 0,
                                       rx: sign * 0.1, ry: 0, rz: 0, gx: 0, gy: -1, gz: 0,
                                       ax: sign * 0.02, ay: 0, az: 0, label: "motion", sensorLocation: .right)
        }
        let events = samples.compactMap { detector.process(sample: $0, allowTap: true, allowShake: true) }
        #expect(events.isEmpty)
    }

    @Test func rejectsNoiseSingleImpactsAndSourceChanges() {
        var brushed = lightPair(scale: 1.8)
        brushed[12] = IMUSample(ts: brushed[12].ts, pitch: 0, roll: 0, yaw: 0,
                                rx: 0, ry: 0, rz: 0.6, gx: 0, gy: -1, gz: 0,
                                ax: 0.12, ay: 0, az: 0, label: "calibration", sensorLocation: .right)
        var single = lightPair(scale: 0)
        let pair = lightPair()
        single[18] = pair[18]
        var switched = pair
        switched[24] = IMUSample(ts: pair[24].ts, pitch: 0, roll: 0, yaw: 0,
                                 rx: 0, ry: 0, rz: 0, gx: 0, gy: -1, gz: 0,
                                 ax: 0, ay: 0, az: 0, label: "calibration", sensorLocation: .left)
        for samples in [lightPair(scale: 0), single, switched, brushed, Array(pair.prefix(20))] {
            #expect(throws: TapCalibration.Failure.self) {
                try TapCalibration.fit(samples, preserving: .defaultAirPods4)
            }
        }
    }

    @Test func existingCalibrationWithoutTapIntervalRetainsShake() throws {
        let legacy = """
        {"calibratedAt":0,"nodAxis":{"x":1,"y":0,"z":0},"shakeAxis":{"x":0,"y":0,"z":1},
         "shakePeakThreshold":1.8,"shakeMaxCrossAxis":1.3,"nodPeakThreshold":1.0,"isPersonalized":true}
        """
        let profile = try JSONDecoder().decode(GestureCalibrationProfile.self, from: Data(legacy.utf8))
        #expect(profile.tapWindow == 0.15...0.36)
        #expect(profile.shakePeakThreshold == 1.8)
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
            shakePeakThreshold: 1.95,
            shakeMaxCrossAxis: 1.46,
            tapInterval: 0.22,
            tapSensitivity: TapSensitivity(acceleration: 0.08, rotation: 0.6)
        )

        try store.save(profile)
        let loaded = try store.loadProfile()
        #expect(loaded == profile)

        try store.clear()
        #expect(try store.loadProfile() == nil)
    }
}
