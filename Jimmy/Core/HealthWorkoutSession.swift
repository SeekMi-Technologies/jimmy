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
    func save(id: UUID, timeline: WorkoutTimeline) async throws -> HealthSaveStatus
    func verify(id: UUID, timeline: WorkoutTimeline) async throws -> HealthSaveStatus
}

/// One iPhone session spans READY, all sets, and all inter-set breaks.
/// The saved workout starts at the first actual set, after the session starts.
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
                    try await requestWorkoutAccess()
                } catch {
                    if wantsSession { onStatus?(.unavailable(error.localizedDescription)) }
                }
            }
        case .sharingAuthorized:
            begin()
        default:
            onStatus?(.unavailable("Allow Workouts in Health"))
        }
    }

    private func requestWorkoutAccess() async throws {
        defer { requestingAccess = false }
        try await store.requestAuthorization(toShare: [workout], read: [])
        // A new workout can start while History is showing the permission sheet.
        guard wantsSession, session == nil, !ending else { return }
        if store.authorizationStatus(for: workout) == .sharingAuthorized {
            begin()
        } else {
            onStatus?(.unavailable("Allow Workouts in Health"))
        }
    }

    private func configuration() -> HKWorkoutConfiguration {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .crossTraining
        configuration.locationType = .indoor
        return configuration
    }

    private func begin() {
        do {
            let current = try HKWorkoutSession(healthStore: store, configuration: configuration())
            session = current
            current.delegate = self
            current.startActivity(with: Date())
        } catch {
            onStatus?(.unavailable(error.localizedDescription))
        }
    }

    func save(id: UUID, timeline: WorkoutTimeline) async throws -> HealthSaveStatus {
        guard HKHealthStore.isHealthDataAvailable() else { return .unavailable }
        if store.authorizationStatus(for: workout) == .notDetermined,
           UIApplication.shared.applicationState == .active, !requestingAccess {
            requestingAccess = true
            try await requestWorkoutAccess()
        }
        guard store.authorizationStatus(for: workout) == .sharingAuthorized else {
            return .unavailable
        }
        // A separate builder lets us replay the final, undo-corrected timeline
        // after a restart without reopening the live session or collecting sensors.
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration(), device: .local())
        do {
            try await builder.beginCollection(at: timeline.startedAt)
            try await builder.addMetadata([
                HKMetadataKeySyncIdentifier: id.uuidString,
                HKMetadataKeySyncVersion: 1,
                HKMetadataKeyIndoorWorkout: true,
                HKMetadataKeyWorkoutBrandName: "Jimmy"
            ])
            try await builder.addWorkoutEvents(Self.events(for: timeline))
            try await builder.endCollection(at: timeline.endedAt)
            // HealthKit may accept a write without returning a readable sample while locked.
            guard let result = try await builder.finishWorkout() else { return .unverified }
            return Self.matches(result, timeline: timeline) ? .verified : .unverified
        } catch {
            builder.discardWorkout()
            throw error
        }
    }

    private static func matches(_ workout: HKWorkout, timeline: WorkoutTimeline) -> Bool {
        let paused = timeline.entries.filter { $0.kind == .paused }.reduce(0) { $0 + $1.duration }
        return abs(workout.startDate.timeIntervalSince(timeline.startedAt)) < 1
            && abs(workout.endDate.timeIntervalSince(timeline.endedAt)) < 1
            && abs(workout.duration - (timeline.duration - paused)) < 1
    }

    func verify(id: UUID, timeline: WorkoutTimeline) async throws -> HealthSaveStatus {
        guard UIApplication.shared.isProtectedDataAvailable else { return .unverified }
        guard store.authorizationStatus(for: workout) == .sharingAuthorized else { return .unverified }
        // Only inspect this app's own write. A missing sample never triggers an automatic re-insert.
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, allowedValues: [id.uuidString])
        ])
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [], limit: 1)
        guard let sample = try await query.result(for: store).first else { return .missing }
        return Self.matches(sample, timeline: timeline) ? .verified : .unverified
    }

    static func events(for timeline: WorkoutTimeline) -> [HKWorkoutEvent] {
        var events: [HKWorkoutEvent] = []
        for entry in timeline.entries where entry.duration > 0 {
            let start = timeline.startedAt.addingTimeInterval(entry.startOffset)
            let end = timeline.startedAt.addingTimeInterval(entry.endOffset)
            if entry.kind == .paused {
                events.append(HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: start, duration: 0), metadata: nil))
                events.append(HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: end, duration: 0), metadata: nil))
                continue
            }
            var metadata: [String: Any] = [
                "com.seekmi.jimmy.phase": entry.kind.rawValue,
                "com.seekmi.jimmy.exercise": entry.step.exerciseName,
                "com.seekmi.jimmy.set": entry.step.setIndex,
                "com.seekmi.jimmy.stepID": entry.step.id.uuidString
            ]
            metadata["com.seekmi.jimmy.outcome"] = entry.outcome?.rawValue
            if entry.kind == .work {
                switch entry.step.kind {
                case .reps:
                    metadata["com.seekmi.jimmy.targetReps"] = entry.step.targetReps
                case .timed:
                    metadata["com.seekmi.jimmy.targetSeconds"] = entry.step.targetDuration
                }
            }
            events.append(HKWorkoutEvent(type: .segment, dateInterval: DateInterval(start: start, end: end), metadata: metadata))
        }
        return events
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
