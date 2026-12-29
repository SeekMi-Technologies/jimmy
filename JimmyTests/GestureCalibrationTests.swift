import Foundation
import Testing
@testable import Jimmy

struct GestureCalibrationTests {
    @Test func twoPairsLearnSpacingAndKeepShakeSettings() throws {
        var profile = GestureCalibrationProfile.defaultAirPods4
        profile.shakePeakThreshold = 1.9
        var calibration = TapCalibration()
        let first = calibration.record(0.20, preserving: profile)
        #expect(first == nil)
        let second = calibration.record(0.24, preserving: profile)
        let result = try #require(second)
        #expect(result.tapInterval == 0.22)
        #expect(result.shakePeakThreshold == 1.9)
        #expect(result.tapWindow.lowerBound == 0.15)
        #expect(!result.tapWindow.contains(0.32))
    }

    @Test func inconsistentPairsRestartLearning() {
        var calibration = TapCalibration()
        _ = calibration.record(0.16, preserving: .defaultAirPods4)
        let second = calibration.record(0.34, preserving: .defaultAirPods4)
        #expect(second == nil)
        #expect(calibration.intervals == [0.34])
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
            tapInterval: 0.22
        )

        try store.save(profile)
        let loaded = try store.loadProfile()
        #expect(loaded == profile)

        try store.clear()
        #expect(try store.loadProfile() == nil)
    }
}
