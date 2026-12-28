import XCTest
@testable import Jimmy

final class HeadGestureDetectorTests: XCTestCase {
    func testSingleNodOnlyTriggersInsideResponseWindow() {
        let detector = HeadGestureDetector()
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .singleNod, startTs: 1.0)

        // Outside response window -> must NOT fire
        var firedOutside: [HeadGestureEvent] = []
        for frame in frames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: false,
                isActiveSet: false,
                isUndoWindowOpen: false
            ) {
                firedOutside.append(event)
            }
        }
        XCTAssertTrue(firedOutside.isEmpty)

        // Inside response window -> fires singleNod once
        detector.reset()
        var firedInside: [HeadGestureEvent] = []
        for frame in frames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: true,
                isActiveSet: false,
                isUndoWindowOpen: false
            ) {
                firedInside.append(event)
            }
        }
        XCTAssertEqual(firedInside, [.singleNod])
    }

    func testDoubleNodTriggersDuringActiveSet() {
        let detector = HeadGestureDetector()
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .doubleNod, startTs: 1.0)

        var events: [HeadGestureEvent] = []
        for frame in frames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: false,
                isActiveSet: true,
                isUndoWindowOpen: false
            ) {
                events.append(event)
            }
        }
        XCTAssertEqual(events, [.doubleNod])
    }

    func testShakeTriggersInUndoWindowOrResponseWindow() {
        let detector = HeadGestureDetector()
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .shake, startTs: 1.0)

        var events: [HeadGestureEvent] = []
        for frame in frames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: false,
                isActiveSet: false,
                isUndoWindowOpen: true
            ) {
                events.append(event)
            }
        }
        XCTAssertEqual(events, [.shake])

        // Real AirPods 4 profile: vigorous left-right shake on rz (±7.0 rad/s) with natural rx coupling (±2.0 rad/s)
        // must fire .shake in undo window and NOT trigger a nod pulse in active set.
        detector.reset()
        let dt = 1.0 / 50.0
        var vigorousShakeFrames: [IMUSample] = []
        for i in 0..<24 {
            let phase = i < 8 ? -1.0 : (i < 16 ? 1.0 : 0.0)
            vigorousShakeFrames.append(
                IMUSample(
                    ts: 2.0 + Double(i) * dt,
                    pitch: 0, roll: 0, yaw: 0,
                    rx: phase * 2.0, ry: 0.6, rz: phase * 7.0,
                    gx: 0, gy: -1, gz: 0,
                    ax: 0, ay: 0, az: 0,
                    label: "rest"
                )
            )
        }
        var undoEvents: [HeadGestureEvent] = []
        for frame in vigorousShakeFrames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: false,
                isActiveSet: false,
                isUndoWindowOpen: true
            ) {
                undoEvents.append(event)
            }
        }
        XCTAssertEqual(undoEvents, [.shake])

        detector.reset()
        var falseNodEvents: [HeadGestureEvent] = []
        for frame in vigorousShakeFrames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: true,
                isActiveSet: false,
                isUndoWindowOpen: false
            ) {
                falseNodEvents.append(event)
            }
        }
        XCTAssertFalse(falseNodEvents.contains(.singleNod))
    }

    func testContinuousMusicVibeDoesNotTriggerOutsideWindowAndSuppressesAfterRepeatedPulses() {
        let detector = HeadGestureDetector()
        let frames = HeadphoneMotionEngine.buildMockFrames(for: .musicVibe, startTs: 1.0)

        // During rest/listening outside response window -> zero false positives
        var restEvents: [HeadGestureEvent] = []
        for frame in frames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: false,
                isActiveSet: false,
                isUndoWindowOpen: false
            ) {
                restEvents.append(event)
            }
        }
        XCTAssertTrue(restEvents.isEmpty)

        // During an active set -> continuous rhythmic bobbing must NOT complete the set
        detector.reset()
        var activeEvents: [HeadGestureEvent] = []
        for frame in frames {
            if let event = detector.process(
                sample: frame,
                isResponseWindowOpen: false,
                isActiveSet: true,
                isUndoWindowOpen: false
            ) {
                activeEvents.append(event)
            }
        }
        XCTAssertTrue(activeEvents.isEmpty)

        // Steady 90 BPM head-bobbing (every 0.667s) while response window opens -> must NOT start set
        detector.reset()
        let dt = 1.0 / 60.0
        var t = 1.0
        var windowEvents: [HeadGestureEvent] = []
        for beat in 0..<6 {
            let beatStart = t
            let isWindowOpen = beat >= 4
            for step in 0..<40 { // 40 frames @ 60Hz = 0.667s (90 BPM), DOWN (-rx) then UP (+rx)
                let rotX: Double = step < 6 ? -2.4 : (step < 12 ? 1.4 : 0.0)
                let sample = IMUSample(
                    ts: beatStart + Double(step) * dt,
                    pitch: 0, roll: 0, yaw: 0,
                    rx: rotX, ry: 0, rz: 0,
                    gx: 0, gy: 0, gz: -1,
                    ax: 0, ay: 0, az: 0,
                    label: "rest"
                )
                if let event = detector.process(
                    sample: sample,
                    isResponseWindowOpen: isWindowOpen,
                    isActiveSet: false,
                    isUndoWindowOpen: false
                ) {
                    windowEvents.append(event)
                }
            }
            t += 40.0 * dt
        }
        XCTAssertTrue(windowEvents.isEmpty)
    }
}
