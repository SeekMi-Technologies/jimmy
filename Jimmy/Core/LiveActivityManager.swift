// Activity isn't Sendable in this SDK. Own the handle on MainActor and
// serialize its asynchronous update/end calls.
@preconcurrency import ActivityKit
import Foundation
import UIKit

public enum WorkoutStartSource: Sendable {
    case app
    case liveActivityIntent
}

@MainActor
public protocol LiveActivityClient: AnyObject {
    var onLog: ((String) -> Void)? { get set }
    var isActive: Bool { get }
    func start(with state: JimmyActivityAttributes.ContentState, title: String, source: WorkoutStartSource)
    func update(with state: JimmyActivityAttributes.ContentState)
    func reconcile(with state: JimmyActivityAttributes.ContentState)
    func flush() async
    @discardableResult func endAll() -> Task<Void, Never>?
}

@MainActor
public final class LiveActivityManager: LiveActivityClient {
    private typealias Card = Activity<JimmyActivityAttributes>
    private typealias State = JimmyActivityAttributes.ContentState

    public var onLog: ((String) -> Void)?
    public var isActive: Bool { card != nil && !dismissed }

    private var card: Card?
    private var title = ""
    private var pending: State?
    private var latest: State?
    private var verification: Task<Void, Never>?
    private var dismissed = false
    private var delivery: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var observer: Task<Void, Never>?
    private var contentObserver: Task<Void, Never>?

    public init() {}

    public func start(
        with state: JimmyActivityAttributes.ContentState, title: String, source: WorkoutStartSource = .app
    ) {
        // Capture older sessions before requesting this one. A deferred enumeration
        // here can otherwise close a workout that started while end() was suspended.
        let previous = card
        let stale = Card.activities.filter { $0.id != previous?.id }
        endAll()
        for activity in stale {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
        self.title = title
        dismissed = false
        latest = state
        pending = state
        // The intent's background permission applies only during this synchronous start.
        request(state, source: source)
    }

    public func reconcile(with state: JimmyActivityAttributes.ContentState) {
        retry?.cancel()
        retry = nil
        if let id = card?.id, let current = Card.activities.first(where: { $0.id == id }) {
            card = current
        }
        update(with: state)
    }

    public func update(with state: JimmyActivityAttributes.ContentState) {
        guard !dismissed else { return }
        verification?.cancel()
        latest = state
        pending = state
        sendPending()
    }

    public func flush() async {
        while let delivery { await delivery.value }
    }

    private func sendPending(retryingVersion: UUID? = nil) {
        guard delivery == nil, let state = pending, !dismissed else { return }
        guard let card else {
            request(state)
            return
        }

        switch card.activityState {
        case .dismissed, .ended:
            handleTermination(card)
            return
        default:
            break
        }

        delivery = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            // Coalesce transitions queued before ActivityKit got a turn.
            guard let latest = self.pending else {
                self.delivery = nil
                return
            }
            let isRetry = retryingVersion != nil && retryingVersion == latest.version
            self.log(isRetry ? "retrying" : "submitting", latest)
            await card.update(ActivityContent(state: latest, staleDate: nil))
            guard !Task.isCancelled, self.card?.id == card.id else { return }
            self.delivery = nil
            if card.activityState == .ended || card.activityState == .dismissed {
                self.handleTermination(card)
                return
            }
            if self.pending == latest {
                self.pending = nil
                self.verifySubmission(latest, id: card.id, canRetry: !isRetry)
            }
            self.sendPending()
        }
    }

    // Both accepted and rejected updates return Void. Read back even after a retry.
    private func verifySubmission(_ state: State, id: String, canRetry: Bool) {
        verification?.cancel()
        verification = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(canRetry ? 400 : 1000)) } catch { return }
            guard let self, self.card?.id == id, self.latest == state else { return }
            let systemCard = Card.activities.first { $0.id == id }
            if let systemCard {
                let observed = systemCard.content.state
                if observed.version == state.version {
                    self.log("verified", state)
                    return
                }
                self.card = systemCard
                let seen = observed.version?.uuidString.prefix(8) ?? "-"
                self.log("mismatch (read \(seen) \(observed.phase.rawValue))", state)
            } else {
                self.log("missing from list", state)
            }
            // Reconcile the latest value again on HealthKit running or foreground.
            guard canRetry else {
                self.log("unconfirmed after retry", state)
                return
            }
            self.pending = state
            self.sendPending(retryingVersion: state.version)
        }
    }

    private func request(_ state: State, source: WorkoutStartSource = .app) {
        guard state.phase.primaryAction != nil, retry == nil else { return }
        guard source == .liveActivityIntent || UIApplication.shared.applicationState == .active else {
            log("waiting for foreground", state)
            return
        }
        let authorization = ActivityAuthorizationInfo()
        guard authorization.areActivitiesEnabled else {
            log("disabled", state)
            return
        }
        do {
            let activity = try Card.request(
                attributes: JimmyActivityAttributes(workoutTitle: title),
                content: ActivityContent(state: state, staleDate: nil),
                pushType: nil
            )
            card = activity
            pending = nil
            log("started frequentPushesEnabled=\(authorization.frequentPushesEnabled)", state)
            contentObserver = Task { [weak self] in
                for await content in activity.contentUpdates {
                    guard let self, !Task.isCancelled, self.card?.id == activity.id else { return }
                    self.log("observed", content.state)
                }
            }
            observer = Task { [weak self] in
                for await status in activity.activityStateUpdates {
                    guard let self, !Task.isCancelled, self.card?.id == activity.id else { return }
                    if status == .ended || status == .dismissed {
                        self.handleTermination(activity)
                        return
                    }
                }
            }
        } catch {
            onLog?("Live Activity request failed: \(error.localizedDescription)")
            scheduleRetry()
        }
    }

    private func handleTermination(_ activity: Card) {
        contentObserver?.cancel()
        contentObserver = nil
        verification?.cancel()
        delivery?.cancel()
        delivery = nil
        observer?.cancel()
        observer = nil
        card = nil
        dismissed = activity.activityState == .dismissed
        if dismissed {
            pending = nil
            onLog?("Live Activity dismissed")
        } else {
            pending = latest
            onLog?("Live Activity ended by system")
            scheduleRetry()
        }
    }

    private func scheduleRetry() {
        guard retry == nil else { return }
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.retry = nil
            self?.sendPending()
        }
    }

    @discardableResult
    public func endAll() -> Task<Void, Never>? {
        contentObserver?.cancel()
        contentObserver = nil
        verification?.cancel()
        verification = nil
        latest = nil
        observer?.cancel()
        observer = nil
        retry?.cancel()
        retry = nil
        let inFlight = delivery
        delivery?.cancel()
        delivery = nil
        pending = nil
        guard let card else { return nil }
        self.card = nil
        return Task {
            await inFlight?.value
            await card.end(nil, dismissalPolicy: .immediate)
        }
    }

    private func log(_ event: String, _ state: State) {
        let version = state.version?.uuidString.prefix(8) ?? "-"
        let id = card?.id.prefix(8) ?? "-"
        let visibility = UIApplication.shared.applicationState == .active ? "foreground" : "inactive/background"
        onLog?("Live Activity \(event) \(version) \(state.phase.rawValue) \(state.setBadge) id=\(id) \(visibility)")
    }
}
