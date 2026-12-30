// Activity isn't Sendable in this SDK.
@preconcurrency import ActivityKit
import Foundation
import Observation
import UIKit

@MainActor @Observable
final class RestTest {
    typealias Card = Activity<RestActivityAttributes>
    typealias State = RestActivityAttributes.ContentState

    private struct Saved: Codable {
        var state: State?
        var restSeconds = 30
        var lastDone: Date?
        var log: [String] = []
    }

    private(set) var state: State? { didSet { save() } }
    private(set) var log: [String] = [] { didSet { save() } }
    var restSeconds = 30 { didSet { save() } }

    @ObservationIgnored private var lastDone: Date?
    @ObservationIgnored private var restTimer: Task<Void, Never>?
    @ObservationIgnored private let workout = WorkoutKeepAlive()
    @ObservationIgnored private let speaker = CueSpeaker()
    private static let saveKey = "rest-test"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.saveKey),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            lastDone = saved.lastDone
            state = saved.state
            log = saved.log
            restSeconds = saved.restSeconds
        }
        workout.onNote = { [weak self] in self?.note($0) }
        speaker.onNote = { [weak self] in self?.note($0) }
        DoneRouter.onDone = { [weak self] id in await self?.done(id, from: "card") }
        if state != nil { note("WARNING: app was relaunched mid-test, workout session lost") }
    }

    func start() async {
        do {
            try await workout.start()
        } catch {
            note("workout session FAILED: \(error.localizedDescription)")
            return
        }
        for card in Card.activities { await card.end(nil, dismissalPolicy: .immediate) }
        let state = State(setsDone: 0, restEnd: nil, nextSetID: UUID(), nextSet: TestPlan.label(at: 0))
        do {
            _ = try Card.request(
                attributes: RestActivityAttributes(), content: .init(state: state, staleDate: nil))
            lastDone = nil
            self.state = state
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
            note("started build \(build), rest \(restSeconds)s")
            speaker.activate()
            await speaker.prepare(TestPlan.cues)
            speaker.speak(TestPlan.cue(at: 0))
        } catch {
            workout.end()
            note("card start FAILED: \(error.localizedDescription)")
        }
    }

    func done(_ id: UUID, from source: String) async {
        guard var next = state, next.nextSetID == id else {
            note("ignored repeated tap from \(source)")
            return
        }
        let now = Date()
        if let lastDone, now.timeIntervalSince(lastDone) < 3 {
            note("ignored tap within 3s from \(source)")
            return
        }
        lastDone = now
        let end = now.addingTimeInterval(TimeInterval(restSeconds))
        next.setsDone += 1
        next.restEnd = end
        next.nextSetID = UUID()
        next.nextSet = TestPlan.label(at: next.setsDone)
        state = next
        note("set \(next.setsDone) done from \(source)")

        speaker.stop()
        speaker.activate()
        startRest(until: end, thenSpeak: TestPlan.cue(at: next.setsDone))
        await updateCard(next, end: end)
    }

    func end() async {
        restTimer?.cancel()
        speaker.deactivate()
        workout.end()
        state = nil
        for card in Card.activities { await card.end(nil, dismissalPolicy: .immediate) }
        note("ended")
    }

    func clearLog() { log = [] }

    private func updateCard(_ state: State, end: Date) async {
        guard let card = Card.activities.first else {
            note("card missing")
            return
        }
        await card.update(.init(state: state, staleDate: end))
        // update() returns nothing when iOS rejects it, so read the content back.
        try? await Task.sleep(for: .milliseconds(500))
        let shown = Card.activities.first { $0.id == card.id }?.content.state.setsDone
        note(shown == state.setsDone
            ? "card reads back set \(state.setsDone)"
            : "card NOT updated, reads back \(shown.map(String.init) ?? "nothing")")
    }

    private func startRest(until end: Date, thenSpeak cue: String) {
        if !workout.isRunning { note("WARNING: workout session is not running") }
        restTimer?.cancel()
        restTimer = Task {
            try? await Task.sleep(for: .seconds(end.timeIntervalSinceNow), tolerance: .zero, clock: .continuous)
            guard !Task.isCancelled else { return }
            let late = Date().timeIntervalSince(end).formatted(.number.precision(.fractionLength(1)))
            note("rest over, timer \(late)s late")
            speaker.speak(cue)
        }
    }

    private func note(_ text: String) {
        let app = UIApplication.shared
        let place = app.applicationState != .background ? "open" : app.isProtectedDataAvailable ? "background" : "locked"
        let time = Date().formatted(.dateTime.hour().minute().second())
        log.append("\(time) [\(place)] \(text)")
    }

    private func save() {
        let saved = Saved(state: state, restSeconds: restSeconds, lastDone: lastDone, log: log)
        UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.saveKey)
    }
}
