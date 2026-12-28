import ActivityKit
import Foundation

@MainActor
public final class LiveActivityManager {
    public var onLog: ((String) -> Void)?
    public private(set) var isActive: Bool = false

    private var currentActivity: Activity<JimmyActivityAttributes>?

    public init() {}

    public func start(with state: JimmyActivityAttributes.ContentState, title: String = "Jimmy 训练") {
        let auth = ActivityAuthorizationInfo()
        guard auth.areActivitiesEnabled else {
            onLog?("Live Activities disabled on device (areActivitiesEnabled = false)")
            return
        }

        let staleActivityIDs = Set(Activity<JimmyActivityAttributes>.activities.map(\.id))

        do {
            let attributes = JimmyActivityAttributes(workoutTitle: title)
            let content = ActivityContent(state: state, staleDate: nil)
            let activity = try Activity<JimmyActivityAttributes>.request(
                attributes: attributes,
                content: content,
                pushType: nil
            )
            currentActivity = activity
            isActive = true
            onLog?("Live Activity started (id: \(activity.id))")
            if !staleActivityIDs.isEmpty {
                Task.detached {
                    for existing in Activity<JimmyActivityAttributes>.activities where staleActivityIDs.contains(existing.id) {
                        await existing.end(nil, dismissalPolicy: .immediate)
                    }
                }
            }
        } catch {
            isActive = false
            onLog?("Live Activity start failed: \(error.localizedDescription)")
        }
    }

    public func update(with state: JimmyActivityAttributes.ContentState) {
        guard let id = currentActivity?.id else { return }
        let content = ActivityContent(state: state, staleDate: nil)
        Task.detached {
            for activity in Activity<JimmyActivityAttributes>.activities where activity.id == id {
                await activity.update(content)
            }
        }
    }

    public func endAll() {
        currentActivity = nil
        isActive = false
        Task.detached {
            for activity in Activity<JimmyActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
