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

    func testIsolatedSingleNodFiresWhenAllowedAndStaysSilentWhenDisallowed() {
        let detector = HeadGestureDetector()
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .nod, startTs: 10.0)

        XCTAssertTrue(
            feedFrames(frames, into: detector, allowNod: false, allowShake: false).isEmpty,
            "Nod must never fire when allowNod is false (e.g. during rest countdown)"
        )

        detector.reset()
        let events = feedFrames(frames, into: detector, allowNod: true, allowShake: false)
        XCTAssertEqual(events, [.nod])
    }

    func testNaturalAirPods4SingleNodPeak145RadPerSecAt50HzTriggersIsolatedNod() {
        let detector = HeadGestureDetector()
        let dt = 1.0 / 50.0
        var ts = 20.0
        var frames: [IMUSample] = []

        for _ in 0..<10 { frames.append(makeSample(ts: ts)); ts += dt }
        // Natural AirPods 4 downward nod (~ -1.45 rad/s) then return up (~ +1.15 rad/s)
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
        // 0.6s trailing stillness
        for _ in 0..<30 { frames.append(makeSample(ts: ts)); ts += dt }

        let events = feedFrames(frames, into: detector, allowNod: true, allowShake: false)
        XCTAssertEqual(events, [.nod])
    }

    func testContinuousMusicVibeHeadBobbingIsRejected() {
        let detector = HeadGestureDetector()
        let vibeFrames = HeadphoneMotionEngine.buildMockFrames(for: .musicVibe, startTs: 30.0)
        let events = feedFrames(vibeFrames, into: detector, allowNod: true, allowShake: true)
        XCTAssertTrue(events.isEmpty, "Rhythmic 130 BPM music-vibe bobbing must not trigger nod")

        // Also verify slower 90 BPM rhythmic bobbing (every 0.66s) is rejected
        detector.reset()
        let dt = 1.0 / 50.0
        var ts = 60.0
        var slowVibe: [IMUSample] = []
        for _ in 0..<6 {
            for i in 0..<6 {
                slowVibe.append(makeSample(ts: ts, rx: sin(Double(i + 1) / 7.0 * .pi) * -2.0))
                ts += dt
            }
            for i in 0..<6 {
                slowVibe.append(makeSample(ts: ts, rx: sin(Double(i + 1) / 7.0 * .pi) * 1.8))
                ts += dt
            }
            // 0.42s gap (shorter than 0.45s confirmation silence)
            for _ in 0..<21 {
                slowVibe.append(makeSample(ts: ts))
                ts += dt
            }
        }
        XCTAssertTrue(
            feedFrames(slowVibe, into: detector, allowNod: true, allowShake: false).isEmpty,
            "90 BPM rhythmic bobbing must not trigger isolated single-nod"
        )
    }

    func testMultiAxisSwayDuringConfirmationCancelsPendingNod() {
        let detector = HeadGestureDetector()
        let dt = 1.0 / 50.0
        var ts = 80.0
        var frames: [IMUSample] = []

        // Crisp downward + upward nod
        for i in 0..<6 {
            frames.append(makeSample(ts: ts, rx: sin(Double(i + 1) / 7.0 * .pi) * -2.2))
            ts += dt
        }
        for i in 0..<6 {
            frames.append(makeSample(ts: ts, rx: sin(Double(i + 1) / 7.0 * .pi) * 2.0))
            ts += dt
        }
        // 0.22s settle, then strong lateral rz sway (> 1.8 rad/s) while dancing/moving
        for _ in 0..<11 { frames.append(makeSample(ts: ts)); ts += dt }
        frames.append(makeSample(ts: ts, rz: 2.5)); ts += dt
        for _ in 0..<25 { frames.append(makeSample(ts: ts)); ts += dt }

        let events = feedFrames(frames, into: detector, allowNod: true, allowShake: false)
        XCTAssertTrue(events.isEmpty, "Continued multi-axis sway after nod must cancel confirmation")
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
