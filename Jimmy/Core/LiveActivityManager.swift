import ActivityKit
import Foundation

@MainActor
public protocol LiveActivityClient: AnyObject {
    var onLog: ((String) -> Void)? { get set }
    var isActive: Bool { get }
    func start(with state: JimmyActivityAttributes.ContentState, title: String)
    func update(with state: JimmyActivityAttributes.ContentState)
    func endAll()
}

@MainActor
public final class LiveActivityManager: LiveActivityClient {
    public var onLog: ((String) -> Void)?
    public private(set) var isActive: Bool = false

    private var currentActivityID: String?
    private var currentTitle: String = "Jimmy Workout"
    private var updateChain: Task<Void, Never>?

    public init() {}

    public func start(with state: JimmyActivityAttributes.ContentState, title: String = "Jimmy Workout") {
        currentTitle = title
        let auth = ActivityAuthorizationInfo()
        guard auth.areActivitiesEnabled else {
            onLog?("Live Activities disabled on device (areActivitiesEnabled = false)")
            return
        }

        let staleIDs = Set(Activity<JimmyActivityAttributes>.activities.map(\.id))

        do {
            let attributes = JimmyActivityAttributes(workoutTitle: title)
            let content = ActivityContent(state: state, staleDate: nil)
            let activity = try Activity<JimmyActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            let newID = activity.id
            currentActivityID = newID
            isActive = true
            onLog?("Live Activity started (id: \(newID), phase: \(state.phase.rawValue))")

            if !staleIDs.isEmpty {
                enqueue {
                    await Self.endActivities(matching: staleIDs.subtracting([newID]))
                }
            }
        } catch {
            isActive = false
            onLog?("Live Activity start failed: \(error.localizedDescription)")
        }
    }

    public func update(with state: JimmyActivityAttributes.ContentState) {
        // Recover automatically if the activity was dismissed/ended while workout is still running.
        if let id = currentActivityID {
            let live = Activity<JimmyActivityAttributes>.activities.first(where: { $0.id == id })
            if live == nil || live?.activityState != .active {
                onLog?("Live Activity inactive/missing; restarting for phase \(state.phase.rawValue)")
                currentActivityID = nil
                isActive = false
            }
        }

        guard let id = currentActivityID else {
            if state.phase != .idle && state.phase != .completed {
                start(with: state, title: currentTitle)
            }
            return
        }

        let content = ActivityContent(state: state, staleDate: nil)
        let phaseLabel = state.phase.rawValue
        let setBadge = state.setBadge
        enqueue { [weak self] in
            let updated = await Self.updateActivity(id: id, content: content)
            await MainActor.run {
                self?.onLog?(updated
                    ? "Live Activity updated -> \(phaseLabel) (\(setBadge))"
                    : "Live Activity update skipped (id not found)")
            }
        }
    }

    public func endAll() {
        currentActivityID = nil
        isActive = false
        enqueue {
            await Self.endAllActivities()
        }
    }

    /// Serializes all ActivityKit async calls in strict FIFO order so rapid state transitions
    /// (e.g. READY -> ACTIVE -> REST -> UNDO) can never arrive out of order.
    private func enqueue(_ work: @escaping @Sendable () async -> Void) {
        let previous = updateChain
        updateChain = Task {
            await previous?.value
            await work()
        }
    }

    private nonisolated static func updateActivity(
        id: String,
        content: ActivityContent<JimmyActivityAttributes.ContentState>
    ) async -> Bool {
        for activity in Activity<JimmyActivityAttributes>.activities where activity.id == id {
            await activity.update(content)
            return true
        }
        return false
    }

    private nonisolated static func endActivities(matching ids: Set<String>) async {
        for activity in Activity<JimmyActivityAttributes>.activities where ids.contains(activity.id) {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private nonisolated static func endAllActivities() async {
        for activity in Activity<JimmyActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
