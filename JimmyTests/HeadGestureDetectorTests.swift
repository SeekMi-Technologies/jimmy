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
    }
}
