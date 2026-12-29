import HealthKit
import UIKit

public enum WorkoutSessionStatus: Equatable {
    case idle, starting, running, paused
    case unavailable(String)
}

@MainActor
public protocol WorkoutSessionControlling: AnyObject {
    var onStatus: ((WorkoutSessionStatus) -> Void)? { get set }
    func start()
    func setPaused(_ paused: Bool)
    func reconcile()
    func end()
}

/// One iPhone session spans READY, all sets, and all inter-set breaks.
/// HealthKit owns the workout runtime. Jimmy keeps its own local history.
@MainActor
final class HealthWorkoutSession: NSObject, WorkoutSessionControlling, HKWorkoutSessionDelegate {
    var onStatus: ((WorkoutSessionStatus) -> Void)?
    private let store = HKHealthStore()
    private let workout = HKObjectType.workoutType()
    private var session: HKWorkoutSession?
    private var wantsSession = false
    private var wantsPause = false
    private var ending = false
    private var requestingAccess = false

    func start() {
        if wantsSession { end() }
        wantsSession = true
        onStatus?(.starting)
        reconcile()
    }

    func reconcile() {
        guard wantsSession, !ending, !requestingAccess, session == nil else { return }
        guard HKHealthStore.isHealthDataAvailable() else {
            onStatus?(.unavailable("HealthKit unavailable"))
            return
        }
        switch store.authorizationStatus(for: workout) {
        case .notDetermined:
            guard UIApplication.shared.applicationState == .active else {
                onStatus?(.unavailable("Open Jimmy to allow Workouts"))
                return
            }
            requestingAccess = true
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await store.requestAuthorization(toShare: [workout], read: [])
                    requestingAccess = false
                    guard wantsSession else { return }
                    if store.authorizationStatus(for: workout) == .sharingAuthorized {
                        begin()
                    } else {
                        onStatus?(.unavailable("Allow Workouts in Health"))
                    }
                } catch {
                    requestingAccess = false
                    if wantsSession { onStatus?(.unavailable(error.localizedDescription)) }
                }
            }
        case .sharingAuthorized:
            begin()
        default:
            onStatus?(.unavailable("Allow Workouts in Health"))
        }
    }

    private func begin() {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .crossTraining
        configuration.locationType = .indoor
        do {
            let current = try HKWorkoutSession(healthStore: store, configuration: configuration)
            session = current
            current.delegate = self
            current.startActivity(with: Date())
        } catch {
            onStatus?(.unavailable(error.localizedDescription))
        }
    }

    func setPaused(_ paused: Bool) {
        wantsPause = paused
        guard let session, !ending else { return }
        if paused && session.state == .running { session.pause() }
        if !paused && session.state == .paused { session.resume() }
    }

    func end() {
        wantsSession = false
        wantsPause = false
        onStatus?(.idle)
        guard let session, !ending else { return }
        ending = true
        session.end()
    }

    private func didFinish(_ current: HKWorkoutSession, reason: String) {
        guard current === session else { return }
        current.delegate = nil
        session = nil
        let restarting = ending && wantsSession
        ending = false
        if restarting {
            reconcile()
        } else if wantsSession {
            onStatus?(.unavailable(reason))
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState, date: Date
    ) {
        Task { @MainActor [weak self] in
            guard let self, workoutSession === session else { return }
            switch toState {
            case .ended:
                didFinish(workoutSession, reason: "Workout session ended")
            case .stopped:
                workoutSession.end()
            case .running, .paused:
                if ending {
                    workoutSession.end()
                } else if (toState == .paused) != wantsPause {
                    // A pause or resume can arrive while startActivity is still pending.
                    setPaused(wantsPause)
                } else {
                    onStatus?(toState == .running ? .running : .paused)
                }
            default: break
            }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.didFinish(workoutSession, reason: message)
        }
    }
}
