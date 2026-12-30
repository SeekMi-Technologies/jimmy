import HealthKit

/// Runs a workout session so iOS keeps the app running while locked.
/// Without a workout builder nothing is saved to Apple Health.
@MainActor
final class WorkoutKeepAlive: NSObject, HKWorkoutSessionDelegate {
    var onNote: ((String) -> Void)?
    var isRunning: Bool { session?.state == .running }
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?

    func start() async throws {
        end()
        try await store.requestAuthorization(toShare: [.workoutType()], read: [])
        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            throw HKError(.errorAuthorizationDenied)
        }
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor
        let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
        session.delegate = self
        self.session = session
        session.startActivity(with: Date())
    }

    func end() {
        session?.end()
        session = nil
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        let name = switch toState {
        case .notStarted: "not started"
        case .prepared: "prepared"
        case .running: "running"
        case .paused: "paused"
        case .stopped: "stopped"
        case .ended: "ended"
        @unknown default: "unknown"
        }
        Task { @MainActor in self.onNote?("workout session \(name)") }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.onNote?("workout session FAILED: \(message)") }
    }
}
