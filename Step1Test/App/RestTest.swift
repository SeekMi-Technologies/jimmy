// Activity isn't Sendable in this SDK.
@preconcurrency import ActivityKit
import Foundation
import Observation
import UIKit
import UserNotifications

@MainActor @Observable
final class RestTest: NSObject, UNUserNotificationCenterDelegate {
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
    var sound = SoundOption.notification

    @ObservationIgnored private var lastDone: Date?
    @ObservationIgnored private let tone = RestTonePlayer()
    private static let notificationID = "rest-over"
    private static let saveKey = "rest-test"

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.saveKey),
           let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            lastDone = saved.lastDone
            state = saved.state
            log = saved.log
            restSeconds = saved.restSeconds
            sound = saved.state?.sound ?? .notification
        }
        UNUserNotificationCenter.current().delegate = self
        tone.onFinish = { [weak self] ok in self?.note("end sound played by app, ok=\(ok)") }
        DoneRouter.onDone = { [weak self] id in await self?.done(id, from: "card") }
    }

    func start() async {
        if sound == .notification {
            let center = UNUserNotificationCenter.current()
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            let settings = await center.notificationSettings()
            if settings.authorizationStatus != .authorized || settings.soundSetting != .enabled {
                note("WARNING: notification sound is off in Settings")
            }
        }
        for card in Card.activities { await card.end(nil, dismissalPolicy: .immediate) }
        let state = State(setsDone: 0, restEnd: nil, nextSetID: UUID(), sound: sound)
        do {
            _ = try Card.request(
                attributes: RestActivityAttributes(), content: .init(state: state, staleDate: nil))
            lastDone = nil
            self.state = state
            note("started: \(sound.rawValue), rest \(restSeconds)s")
        } catch {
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
        state = next
        note("set \(next.setsDone) done from \(source)")

        // Before audio starts: the card update is what question A tests.
        await updateCard(next, end: end)
        guard state == next else { return }
        await scheduleSound(at: end)
    }

    func end() async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
        tone.stop()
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

    private func scheduleSound(at end: Date) async {
        let rest = max(1, end.timeIntervalSinceNow)
        switch sound {
        case .notification:
            let content = UNMutableNotificationContent()
            content.title = "Rest over"
            content.sound = .default
            // The same identifier replaces the previous rest's reminder.
            let request = UNNotificationRequest(
                identifier: Self.notificationID, content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: rest, repeats: false))
            do {
                try await UNUserNotificationCenter.current().add(request)
                note("notification scheduled")
            } catch {
                note("notification FAILED: \(error.localizedDescription)")
            }
        case .appAudio:
            do {
                try tone.start(after: rest)
                note("app audio started")
            } catch {
                note("app audio FAILED: \(error.localizedDescription)")
            }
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

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
