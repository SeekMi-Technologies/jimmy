import XCTest
@testable import Jimmy

final class HeadGestureDetectorTests: XCTestCase {
    private func makeSample(ts: Double, rx: Double = 0, ry: Double = 0, rz: Double = 0,
                            ax: Double = 0, ear: IMUSample.SensorLocation = .right) -> IMUSample {
        IMUSample(
            ts: ts,
            pitch: 0, roll: 0, yaw: 0,
            rx: rx, ry: ry, rz: rz,
            gx: 0, gy: -1, gz: 0,
            ax: ax, ay: 0, az: 0,
            label: "test",
            setIndex: 1, sensorLocation: ear
        )
    }

    private func feedFrames(
        _ frames: [IMUSample],
        into detector: HeadGestureDetector,
        allowTap: Bool,
        allowShake: Bool
    ) -> [HeadGestureEvent] {
        var events: [HeadGestureEvent] = []
        for f in frames {
            if let ev = detector.process(sample: f, allowTap: allowTap, allowShake: allowShake) {
                events.append(ev)
            }
        }
        return events
    }

    func testRightTapFiresOnceOnlyWhenAllowed() throws {
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: 100)
        let detector = HeadGestureDetector()
        XCTAssertTrue(feedFrames(frames, into: detector, allowTap: false, allowShake: true).isEmpty)
        let events = feedFrames(frames, into: detector, allowTap: true, allowShake: true)
        XCTAssertEqual(events.count, 1)
        guard case .doubleTap(let interval) = events.first else { return XCTFail("Expected a tap") }
        XCTAssertEqual(interval, 0.22, accuracy: 0.001)
    }

    func testRejectsNormalMotionAndDiscontinuousPairs() {
        for script in [MockGestureScript.nod, .musicVibe, .still] {
            let frames = HeadphoneMotionEngine.buildMockFrames(for: script, startTs: 100)
            XCTAssertTrue(feedFrames(frames, into: HeadGestureDetector(), allowTap: true, allowShake: true).isEmpty)
        }
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: 100)
        for ear in [IMUSample.SensorLocation.left, .unknown] {
            var switched = frames
            switched[20] = makeSample(ts: frames[20].ts, ear: ear)
            XCTAssertTrue(feedFrames(switched, into: HeadGestureDetector(), allowTap: true, allowShake: true).isEmpty)
        }
        var missing = frames
        missing.remove(at: 20)
        XCTAssertTrue(feedFrames(missing, into: HeadGestureDetector(), allowTap: true, allowShake: true).isEmpty)
    }

    func testMotionBeforeBetweenOrAfterImpactsRejectsPair() {
        for range in [4...10, 19...22, 30...34] {
            var frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: 100)
            for index in range {
                frames[index] = makeSample(ts: frames[index].ts, rx: 4, ax: 0.45)
            }
            XCTAssertTrue(feedFrames(frames, into: HeadGestureDetector(), allowTap: true, allowShake: false).isEmpty)
        }
    }

    func testPhaseBoundaryCancelsPendingPair() {
        let detector = HeadGestureDetector()
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: 100)
        for (index, frame) in frames.enumerated() {
            if index == 30 { detector.clearPendingGesture(at: frame) }
            XCTAssertNil(detector.process(sample: frame, allowTap: true, allowShake: true))
        }
    }

    func testTapWithYawReversalStartsInsteadOfSkipping() {
        var frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: 100)
        frames[13] = makeSample(ts: frames[13].ts, rz: 1.2)
        frames[14] = makeSample(ts: frames[14].ts, rz: 3, ax: 0.55)
        frames[25] = makeSample(ts: frames[25].ts, rz: -3, ax: 0.55)
        let events = feedFrames(frames, into: HeadGestureDetector(), allowTap: true, allowShake: true)
        XCTAssertEqual(events.count, 1)
        guard case .doubleTap = events.first else { return XCTFail("Tap lost to shake") }
    }

    func testMissingFrameCannotReleaseContinuousShake() {
        let detector = HeadGestureDetector()
        let frames = (0..<70).filter { $0 != 19 }.map { frame in
            makeSample(ts: Double(frame) / 50, rz: 3 * sin(Double(frame) * .pi / 10))
        }
        XCTAssertEqual(feedFrames(frames, into: detector, allowTap: true, allowShake: true), [.shake])
    }

    func testSettlingAtTwentyFourMillisecondIntervals() {
        var frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: 100)
        let second = frames[25].ts
        for index in 26..<frames.count {
            frames[index] = makeSample(ts: second + Double(index - 25) * 0.024)
        }
        let events = feedFrames(frames, into: HeadGestureDetector(), allowTap: true, allowShake: true)
        XCTAssertEqual(events.count, 1)
    }

    func testRotationCanLeadEachAccelerationImpactByOneFrame() {
        var frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleTap, startTs: 100)
        for index in [13, 24] {
            frames[index] = makeSample(ts: frames[index].ts, rz: 1.8)
        }
        let events = feedFrames(frames, into: HeadGestureDetector(), allowTap: true, allowShake: true)
        XCTAssertEqual(events.count, 1)
        guard case .doubleTap = events.first else { return XCTFail("Split tap was missed") }
    }

    func testContinuousShakeSkipsOnceUntilYawSettles() {
        let detector = HeadGestureDetector()
        var skips = 0
        for frame in 0..<121 {
            let moving = frame < 60 || frame >= 81
            let yaw = moving ? 3 * sin(Double(frame) * .pi / 10) : 0
            let sample = makeSample(ts: Double(frame) / 50, rz: yaw)
            if detector.process(sample: sample, allowTap: true, allowShake: true) == .shake {
                skips += 1
                detector.clearPendingGesture(at: sample)
            }
            if frame == 60 { XCTAssertEqual(skips, 1) }
        }
        XCTAssertEqual(skips, 2)
    }

    func testAirPods4RzShakeWithRxCouplingTriggersShakeOnlyWhenAllowed() {
        let detector = HeadGestureDetector()
        let dt = 1.0 / 50.0
        var ts = 100.0
        var frames: [IMUSample] = []

        for _ in 0..<8 { frames.append(makeSample(ts: ts)); ts += dt }
        for i in 0..<8 {
            let rz = sin(Double(i + 1) / 9.0 * .pi) * -4.2
            frames.append(makeSample(ts: ts, rx: 1.5, rz: rz))
            ts += dt
        }
        for i in 0..<8 {
            let rz = sin(Double(i + 1) / 9.0 * .pi) * 3.8
            frames.append(makeSample(ts: ts, rx: -1.4, rz: rz))
            ts += dt
        }
        for _ in 0..<10 { frames.append(makeSample(ts: ts)); ts += dt }

        XCTAssertTrue(feedFrames(frames, into: detector, allowTap: true, allowShake: false).isEmpty)

        detector.reset()
        XCTAssertEqual(feedFrames(frames, into: detector, allowTap: true, allowShake: true), [.shake])
    }
}
