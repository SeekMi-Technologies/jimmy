import XCTest
@testable import Jimmy

final class HeadGestureDetectorTests: XCTestCase {
    private func makeSample(ts: Double, rx: Double = 0, ry: Double = 0, rz: Double = 0) -> IMUSample {
        IMUSample(
            ts: ts,
            pitch: 0, roll: 0, yaw: 0,
            rx: rx, ry: ry, rz: rz,
            gx: 0, gy: -1, gz: 0,
            ax: 0, ay: 0, az: 0,
            label: "test",
            setIndex: 1
        )
    }

    private func feedFrames(
        _ frames: [IMUSample],
        into detector: HeadGestureDetector,
        allowNod: Bool,
        allowShake: Bool
    ) -> [HeadGestureEvent] {
        var events: [HeadGestureEvent] = []
        for f in frames {
            if let ev = detector.process(sample: f, allowNod: allowNod, allowShake: allowShake) {
                events.append(ev)
            }
        }
        return events
    }

    func testDoubleNodFiresWhenAllowedAndStaysSilentWhenDisallowed() {
        let detector = HeadGestureDetector()
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleNod, startTs: 10.0)

        XCTAssertTrue(
            feedFrames(frames, into: detector, allowNod: false, allowShake: false).isEmpty,
            "Double nod must never fire when allowNod is false (e.g. during rest or timed sets)"
        )

        detector.reset()
        let events = feedFrames(frames, into: detector, allowNod: true, allowShake: false)
        XCTAssertEqual(events, [.nod])
    }

    func testSingleNodAndSpacedExerciseRepsDoNotTriggerDoubleNod() {
        let detector = HeadGestureDetector()
        let single = HeadphoneMotionEngine.buildMockFrames(for: .nod, startTs: 10.0)
        XCTAssertTrue(
            feedFrames(single, into: detector, allowNod: true, allowShake: false).isEmpty,
            "An accidental single nod during a set must NOT trigger confirmation"
        )

        // Two single nods spaced 1.5s apart (like two strength reps) exceed doubleNodMaxInterval (0.95s)
        detector.reset()
        let rep1 = HeadphoneMotionEngine.buildMockFrames(for: .nod, startTs: 20.0)
        let rep2 = HeadphoneMotionEngine.buildMockFrames(for: .nod, startTs: 21.5)
        XCTAssertTrue(
            feedFrames(rep1 + rep2, into: detector, allowNod: true, allowShake: false).isEmpty,
            "Spaced exercise reps (> 0.95s apart) must NOT trigger double nod"
        )
    }

    func testNaturalAirPods4DoubleNodPeak145RadPerSecAt50HzTriggersOnce() {
        let detector = HeadGestureDetector()
        let dt = 1.0 / 50.0
        var ts = 20.0
        var frames: [IMUSample] = []

        for _ in 0..<8 { frames.append(makeSample(ts: ts)); ts += dt }
        // Two natural AirPods 4 downward nods (~ -1.45 rad/s) then return up (~ +1.15 rad/s)
        for pulse in 0..<2 {
            for i in 0..<6 {
                let v = sin(Double(i + 1) / 7.0 * .pi) * -1.45
                frames.append(makeSample(ts: ts, rx: v, ry: v * 0.15, rz: v * 0.2))
                ts += dt
            }
            for i in 0..<6 {
                let v = sin(Double(i + 1) / 7.0 * .pi) * 1.15
                frames.append(makeSample(ts: ts, rx: v, ry: v * 0.15, rz: v * 0.2))
                ts += dt
            }
            if pulse == 0 {
                for _ in 0..<5 { frames.append(makeSample(ts: ts)); ts += dt }
            }
        }
        for _ in 0..<15 { frames.append(makeSample(ts: ts)); ts += dt }

        let events = feedFrames(frames, into: detector, allowNod: true, allowShake: false)
        XCTAssertEqual(events, [.nod])
    }

    func testBidirectionalDoubleNodWorksConsumesExactlyTwoPulses() {
        let detector = HeadGestureDetector()
        let dt = 1.0 / 50.0
        var ts = 30.0
        var frames: [IMUSample] = []

        // Up-first then down double nod, plus an immediate 3rd pulse -> still only 1 event
        for pulse in 0..<3 {
            for i in 0..<6 {
                frames.append(makeSample(ts: ts, rx: sin(Double(i + 1) / 7.0 * .pi) * 1.6))
                ts += dt
            }
            for i in 0..<6 {
                frames.append(makeSample(ts: ts, rx: sin(Double(i + 1) / 7.0 * .pi) * -1.4))
                ts += dt
            }
            if pulse < 2 {
                for _ in 0..<5 { frames.append(makeSample(ts: ts)); ts += dt }
            }
        }
        let events = feedFrames(frames, into: detector, allowNod: true, allowShake: false)
        XCTAssertEqual(events, [.nod], "Bidirectional double nod should fire once")
    }

    func testConsecutiveDoubleNodsWithoutCooldownBothFire() {
        let detector = HeadGestureDetector()
        let dn1 = HeadphoneMotionEngine.buildMockFrames(for: .doubleNod, startTs: 80.0)
        let dn2 = HeadphoneMotionEngine.buildMockFrames(for: .doubleNod, startTs: 80.8)
        let events = feedFrames(Array(dn1.prefix(40)) + dn2, into: detector, allowNod: true, allowShake: false)
        XCTAssertEqual(events, [.nod, .nod], "Two distinct double nods spaced 0.8s apart must both fire")
    }

    func testContinuousShakeSkipsOnceUntilYawSettles() {
        let detector = HeadGestureDetector()
        var skips = 0
        for frame in 0..<121 {
            let moving = frame < 60 || frame >= 81
            let yaw = moving ? 3 * sin(Double(frame) * .pi / 10) : 0
            let sample = makeSample(ts: Double(frame) / 50, rz: yaw)
            if detector.process(sample: sample, allowNod: true, allowShake: true) == .shake {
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

        XCTAssertTrue(feedFrames(frames, into: detector, allowNod: true, allowShake: false).isEmpty)

        detector.reset()
        XCTAssertEqual(feedFrames(frames, into: detector, allowNod: true, allowShake: true), [.shake])
    }
}
