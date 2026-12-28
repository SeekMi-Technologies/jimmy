import Foundation
import Observation

@MainActor
@Observable
public final class WorkoutCoordinator {
    public static let shared = WorkoutCoordinator()

    public let catalog: ExerciseCatalogProviding
    public let planStore: WorkoutPlanStoring
    public let historyStore: WorkoutHistoryStoring
    public let calibrationStore: GestureCalibrationStoring

    public let stateMachine = WorkoutStateMachine()
    public let audioEngine = AudioKeepAliveEngine()
    public let voiceEngine: CoachVoiceProviding
    public let motionEngine = HeadphoneMotionEngine()
    public let gestureDetector = HeadGestureDetector()
    public let imuRecorder: IMURecorder
    public let liveActivity: any LiveActivityClient

    private struct LiveActivitySyncKey: Equatable {
        let phase: WorkoutPhase
        let stepID: UUID?
        let isExtraRest: Bool
        let pauseReason: PauseReason?
    }
    private var lastLiveActivitySyncKey: LiveActivitySyncKey?

    public private(set) var plans: [WorkoutPlan] = []
    public private(set) var history: [WorkoutSessionSummary] = []
    public private(set) var calibrationProfile: GestureCalibrationProfile = .defaultAirPods4
    public var onCalibrationSample: ((IMUSample) -> Void)?

    public private(set) var activePlanName: String = ""
    public private(set) var snapshot: WorkoutStateSnapshot
    public private(set) var latestSample: IMUSample?
    public private(set) var isRecordingIMU: Bool = false
    public private(set) var recordedSampleCount: Int = 0
    public private(set) var lastExportedFiles: IMURecordingFiles?
    public private(set) var eventLogs: [String] = []

    public var duckReleaseMode: DuckReleaseMode = .inPlaceCategoryReset {
        didSet {
            audioEngine.duckReleaseMode = duckReleaseMode
            appendLog("Duck release mode -> \(duckReleaseMode.rawValue)")
        }
    }

    /// Minimum active-set duration before an isolated single-nod can complete the set,
    /// preventing residual head motion immediately after starting a set from finishing it prematurely.
    public var activeSetNodGuardSeconds: Double = 1.5

    private var tickTask: Task<Void, Never>?
    private var completionTeardownTask: Task<Void, Never>?
    private var lastLiveActivityUpdate: Date = .distantPast
    private var lastResumePromptAt: Date = .distantPast
    private var activeSetStartedAt: Date?
    private var activeSetStartSampleTs: Double?
    private var needsActiveSetGuard: Bool = false

    private var currentSessionStartedAt: Date?
    private var currentSessionExerciseNames: [String] = []
    private var completedSetsCount: Int = 0
    private var hasPersistedCurrentSession: Bool = false

    public init(
        catalog: ExerciseCatalogProviding = BundledExerciseCatalog(),
        planStore: WorkoutPlanStoring = JSONWorkoutPlanStore(),
        historyStore: WorkoutHistoryStoring = JSONWorkoutHistoryStore(),
        calibrationStore: GestureCalibrationStoring = JSONGestureCalibrationStore(),
        imuRecorder: IMURecorder = IMURecorder(),
        liveActivity: any LiveActivityClient = LiveActivityManager(),
        voiceEngine: CoachVoiceProviding? = nil
    ) {
        self.catalog = catalog
        self.planStore = planStore
        self.historyStore = historyStore
        self.calibrationStore = calibrationStore
        self.imuRecorder = imuRecorder
        self.liveActivity = liveActivity
        self.voiceEngine = voiceEngine ?? SystemCoachVoiceEngine(audioEngine: self.audioEngine)
        self.snapshot = stateMachine.snapshot(now: Date())
        wireCallbacks()
        registerCommandRouter()
        reloadPersistedData()
    }

    public func reloadPersistedData() {
        do {
            plans = try planStore.loadPlans()
        } catch {
            appendLog("Failed to load plans: \(error.localizedDescription)")
        }
        do {
            history = try historyStore.loadSessions()
        } catch {
            appendLog("Failed to load history: \(error.localizedDescription)")
        }
        do {
            if let saved = try calibrationStore.loadProfile() {
                calibrationProfile = saved
                gestureDetector.profile = saved
            } else {
                calibrationProfile = .defaultAirPods4
                gestureDetector.profile = .defaultAirPods4
            }
        } catch {
            appendLog("Failed to load calibration: \(error.localizedDescription)")
        }
    }

    public func saveCalibrationProfile(_ profile: GestureCalibrationProfile) {
        calibrationProfile = profile
        gestureDetector.profile = profile
        do {
            try calibrationStore.save(profile)
            appendLog(
                String(
                    format: "Saved gesture calibration (nod >= %.2f, shake >= %.2f rad/s)",
                    profile.nodPeakThreshold,
                    profile.shakePeakThreshold
                )
            )
        } catch {
            appendLog("Failed to save calibration: \(error.localizedDescription)")
        }
    }

    public func resetCalibrationProfile() {
        calibrationProfile = .defaultAirPods4
        gestureDetector.profile = .defaultAirPods4
        do {
            try calibrationStore.clear()
            appendLog("Reset gesture calibration to AirPods 4 baseline")
        } catch {
            appendLog("Failed to reset calibration: \(error.localizedDescription)")
        }
    }

    public func startCalibrationStreaming() {
        if !motionEngine.isStreaming {
            motionEngine.start()
        }
    }

    public func stopCalibrationStreaming() {
        onCalibrationSample = nil
        if stateMachine.phase == .idle {
            motionEngine.stop()
            audioEngine.stopKeepAlive()
        } else if stateMachine.phase == .completed {
            motionEngine.stop()
            if completionTeardownTask == nil {
                audioEngine.stopKeepAlive()
            }
        }
    }

    public func savePlan(_ plan: WorkoutPlan) {
        var updated = plan
        updated.updatedAt = Date()
        do {
            try planStore.save(updated)
            plans = try planStore.loadPlans()
        } catch {
            appendLog("Failed to save plan: \(error.localizedDescription)")
        }
    }

    /// Creates 4 focused single-exercise plans tailored for gym testing and IMU data collection.
    public func loadStarterGymTestPlans() {
        struct StarterTemplate {
            let name: String
            let query: String
            let sets: Int
            let kind: ExerciseKind
            let duration: Int
            let reps: Int
            let rest: Int
            let fallbackName: String
            let fallbackLabel: String
            let fallbackSymbol: String
        }

        let templates: [StarterTemplate] = [
            StarterTemplate(name: "Jump Rope (Single)", query: "jump rope (single", sets: 4, kind: .timed, duration: 45, reps: 0, rest: 60, fallbackName: "Jump Rope (Single-Under)", fallbackLabel: "jump_rope_single", fallbackSymbol: "figure.jumprope"),
            StarterTemplate(name: "Push-Up 20x4", query: "push-up", sets: 4, kind: .reps, duration: 0, reps: 20, rest: 90, fallbackName: "Push-Up", fallbackLabel: "push_up", fallbackSymbol: "figure.strengthtraining.functional"),
            StarterTemplate(name: "Pull-Up 6x4", query: "pull-up", sets: 4, kind: .reps, duration: 0, reps: 6, rest: 120, fallbackName: "Pull-Up", fallbackLabel: "pull_up", fallbackSymbol: "figure.strengthtraining.traditional"),
            StarterTemplate(name: "Squat 12x4", query: "bodyweight squat", sets: 4, kind: .reps, duration: 0, reps: 12, rest: 90, fallbackName: "Bodyweight Squat", fallbackLabel: "squat", fallbackSymbol: "figure.strengthtraining.traditional")
        ]

        let existingNames = Set(plans.map(\.name))
        var singleBlocks: [ExerciseBlock] = []
        for t in templates {
            let match = catalog.allExercises.first(where: { $0.imuLabel == t.fallbackLabel })
                ?? catalog.search(query: t.query, group: nil).first
            let block = ExerciseBlock(
                exerciseName: match?.name ?? t.fallbackName,
                imuLabel: match?.imuLabel ?? t.fallbackLabel,
                sets: t.sets,
                kind: t.kind,
                targetDuration: t.duration,
                targetReps: t.reps,
                restSeconds: t.rest,
                symbolName: match?.symbolName ?? t.fallbackSymbol
            )
            singleBlocks.append(block)
            if !existingNames.contains(t.name) {
                savePlan(WorkoutPlan(name: t.name, blocks: [block]))
            }
        }

        // 5th plan: Full Gym Integration combining all 4 exercises in sequence (free transition between exercises).
        let integrationName = "Full Gym Integration"
        if !existingNames.contains(integrationName), singleBlocks.count == 4 {
            let integrationBlocks = [
                ExerciseBlock(exerciseName: singleBlocks[0].exerciseName, imuLabel: singleBlocks[0].imuLabel, sets: 2, kind: .timed, targetDuration: 45, restSeconds: 60, symbolName: singleBlocks[0].symbolName),
                ExerciseBlock(exerciseName: singleBlocks[2].exerciseName, imuLabel: singleBlocks[2].imuLabel, sets: 3, kind: .reps, targetReps: 6, restSeconds: 120, symbolName: singleBlocks[2].symbolName),
                ExerciseBlock(exerciseName: singleBlocks[1].exerciseName, imuLabel: singleBlocks[1].imuLabel, sets: 3, kind: .reps, targetReps: 20, restSeconds: 90, symbolName: singleBlocks[1].symbolName),
                ExerciseBlock(exerciseName: singleBlocks[3].exerciseName, imuLabel: singleBlocks[3].imuLabel, sets: 3, kind: .reps, targetReps: 12, restSeconds: 90, symbolName: singleBlocks[3].symbolName)
            ]
            savePlan(WorkoutPlan(name: integrationName, blocks: integrationBlocks))
        }
    }

    public func deletePlan(id: UUID) {
        do {
            try planStore.delete(id: id)
            plans = try planStore.loadPlans()
        } catch {
            appendLog("Failed to delete plan: \(error.localizedDescription)")
        }
    }

    public func deleteHistorySession(id: UUID) {
        do {
            try historyStore.delete(id: id)
            history = try historyStore.loadSessions()
        } catch {
            appendLog("Failed to delete history: \(error.localizedDescription)")
        }
    }

    public func resolveIMUFileURL(fileName: String?) -> URL? {
        guard let fileName, !fileName.isEmpty else { return nil }
        let url = imuRecorder.directory.appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func registerCommandRouter() {
        JimmyCommandRouter.onAdvance = { [weak self] in
            guard let self else { return "Jimmy is not ready." }
            return self.handlePrimaryAdvance(source: "Siri / LiveActivity")
        }
        JimmyCommandRouter.onAddRestSeconds = { [weak self] seconds in
            guard let self else { return "Jimmy is not ready." }
            return self.handleAddRestTime(seconds: seconds, source: "Siri")
        }
        JimmyCommandRouter.onSkipExercise = { [weak self] in
            guard let self else { return "Jimmy is not ready." }
            return self.handleSkipExercise(source: "Siri")
        }
    }

    public func startWorkout(plan: WorkoutPlan) {
        startWorkout(name: plan.name.isEmpty ? "Workout" : plan.name, blocks: plan.blocks)
    }

    public func startWorkout(name: String, blocks: [ExerciseBlock]) {
        guard !blocks.isEmpty else { return }
        completionTeardownTask?.cancel()
        completionTeardownTask = nil
        let previousFiles = isRecordingIMU ? stopIMURecording() : nil
        if stateMachine.phase == .completed {
            persistCurrentSessionIfNeeded(files: previousFiles)
        }

        activePlanName = name
        currentSessionStartedAt = Date()
        currentSessionExerciseNames = blocks.map(\.exerciseName)
        completedSetsCount = 0
        hasPersistedCurrentSession = false

        gestureDetector.reset()
        audioEngine.startKeepAlive()
        motionEngine.start()
        startIMURecordingIfNeeded()

        let events = stateMachine.startWorkout(blocks: blocks, now: Date())
        handleEvents(events)
        let now = Date()
        snapshot = stateMachine.snapshot(now: now)
        lastLiveActivitySyncKey = makeSyncKey(for: snapshot)
        liveActivity.start(with: makeContentState(now: now), title: name)
        startTickLoop()
    }

    public func stopWorkout(saveHistory: Bool = true) {
        completionTeardownTask?.cancel()
        completionTeardownTask = nil
        let files = tearDownBackgroundCapture()
        if saveHistory {
            persistCurrentSessionIfNeeded(files: files)
        }
        _ = stateMachine.startWorkout(blocks: [], now: Date())
        currentSessionStartedAt = nil
        activePlanName = ""
        refreshSnapshot()
        appendLog("Workout stopped")
    }

    @discardableResult
    private func tearDownBackgroundCapture() -> IMURecordingFiles? {
        tickTask?.cancel()
        tickTask = nil
        liveActivity.endAll()
        let files = stopIMURecording()
        motionEngine.stop()
        audioEngine.stopKeepAlive()
        return files
    }

    @discardableResult
    public func handlePrimaryAdvance(source: String = "UI") -> String {
        let now = Date()
        switch snapshot.phase {
        case .idle, .completed:
            if let firstPlan = plans.first, !firstPlan.blocks.isEmpty {
                startWorkout(plan: firstPlan)
                return "Started \(firstPlan.name)"
            }
            return "Create a workout plan first."
        case .ready:
            let events = stateMachine.triggerStart(now: now)
            handleEvents(events)
            refreshSnapshot(forceLiveActivity: true)
            appendLog("[\(source)] Triggered Start")
            return "Started \(snapshot.currentStep?.exerciseName ?? "set")"
        case .rest:
            let events = stateMachine.triggerStart(now: now)
            handleEvents(events)
            refreshSnapshot(forceLiveActivity: true)
            appendLog("[\(source)] Ended Rest Early -> Ready")
            return "Ready for \(snapshot.currentStep?.exerciseName ?? "set")"
        case .active:
            let events = stateMachine.completeActiveSet(now: now)
            handleEvents(events)
            refreshSnapshot(forceLiveActivity: true)
            appendLog("[\(source)] Completed Set")
            return "Set complete"
        case .paused:
            let events = stateMachine.resume(now: now)
            handleEvents(events)
            refreshSnapshot(forceLiveActivity: true)
            appendLog("[\(source)] Resumed")
            return "Resumed workout"
        }
    }

    @discardableResult
    public func handleAddRestTime(seconds: Int = 60, source: String = "UI") -> String {
        let events = stateMachine.addRestTime(seconds: seconds, now: Date())
        guard !events.isEmpty else {
            appendLog("[\(source)] AddRestTime ignored in phase \(snapshot.phase.rawValue)")
            return "Not resting right now."
        }
        handleEvents(events)
        refreshSnapshot(forceLiveActivity: true)
        return "Added \(seconds) seconds of rest"
    }

    @discardableResult
    public func handleSkipSet(source: String = "UI") -> String {
        let events = stateMachine.skipCurrentSet(now: Date())
        guard !events.isEmpty else { return "No set to skip." }
        handleEvents(events)
        refreshSnapshot(forceLiveActivity: true)
        appendLog("[\(source)] Skipped set")
        return "Skipped set"
    }

    @discardableResult
    public func handleSkipExercise(source: String = "UI") -> String {
        let events = stateMachine.skipCurrentExercise(now: Date())
        guard !events.isEmpty else { return "No exercise to skip." }
        handleEvents(events)
        refreshSnapshot(forceLiveActivity: true)
        return "Skipped exercise"
    }

    public func handleUndoCompletion(source: String = "UI") {
        let events = stateMachine.undoRecentCompletion(now: Date())
        guard !events.isEmpty else { return }
        handleEvents(events)
        refreshSnapshot(forceLiveActivity: true)
        appendLog("[\(source)] Undid set completion")
    }

    public func handlePause(reason: PauseReason, source: String = "UI") {
        let events = stateMachine.pause(reason: reason, now: Date())
        guard !events.isEmpty else { return }
        handleEvents(events)
        refreshSnapshot(forceLiveActivity: true)
        appendLog("[\(source)] Paused (\(reason.rawValue))")
    }

    public func testDuckingAnnouncement() {
        voiceEngine.speak("15 seconds left. Next up, Weighted Pull-Up, set 2.")
    }

    public func runMockGesture(_ script: MockGestureScript) {
        motionEngine.runMockScript(script)
    }

    public func toggleIMURecording() {
        if isRecordingIMU {
            _ = stopIMURecording()
        } else {
            startIMURecordingIfNeeded()
        }
    }

    public func startIMURecordingIfNeeded() {
        guard !isRecordingIMU else { return }
        do {
            let rawTag = BundledExerciseCatalog.normalizeIMULabel(activePlanName.isEmpty ? "workout" : activePlanName)
            let tag = String(rawTag.prefix(40))
            let urls = try imuRecorder.startSession(tag: tag)
            isRecordingIMU = true
            recordedSampleCount = 0
            appendLog("IMU recording started -> \(urls.csvURL.lastPathComponent)")
        } catch {
            appendLog("IMU recorder start failed: \(error.localizedDescription)")
        }
    }

    @discardableResult
    public func stopIMURecording() -> IMURecordingFiles? {
        guard isRecordingIMU else { return nil }
        let files = imuRecorder.stopSession()
        isRecordingIMU = false
        if let files {
            lastExportedFiles = files
            recordedSampleCount = files.sampleCount
            if files.droppedSampleCount > 0 {
                appendLog("IMU recording warning: \(files.droppedSampleCount) samples dropped (\(files.writeErrorMessage ?? "unknown error"))")
            }
            appendLog("IMU recording saved: \(files.sampleCount) samples (\(files.csvURL.lastPathComponent))")
        }
        return files
    }

    // MARK: - Private Wiring

    private func wireCallbacks() {
        audioEngine.onLog = { [weak self] msg in
            self?.appendLog(msg)
        }
        audioEngine.onInterruptionBegan = { [weak self] in
            self?.handlePause(reason: .audioInterruption, source: "AudioInterruption")
        }
        audioEngine.onInterruptionEnded = { [weak self] _ in
            self?.promptResumeIfPaused()
        }
        audioEngine.onHeadphonesDisconnected = { [weak self] in
            self?.handlePause(reason: .headphonesRemoved, source: "RouteChange")
        }
        audioEngine.onHeadphonesConnected = { [weak self] _ in
            self?.promptResumeIfPaused()
        }

        motionEngine.onLog = { [weak self] msg in
            self?.appendLog(msg)
        }
        motionEngine.currentLabelProvider = { [weak self] in
            guard let self else { return ("idle", 0) }
            return (self.snapshot.activeIMULabel, self.snapshot.activeSetIndex)
        }
        motionEngine.onConnectionChanged = { [weak self] connected in
            guard let self else { return }
            if !connected {
                self.handlePause(reason: .headphonesRemoved, source: "AirPodsMotion")
            } else {
                self.promptResumeIfPaused()
            }
        }
        motionEngine.onSample = { [weak self] sample in
            self?.handleIncomingIMUSample(sample)
        }
    }

    private func promptResumeIfPaused(now: Date = Date()) {
        guard stateMachine.phase == .paused else { return }
        guard now.timeIntervalSince(lastResumePromptAt) >= 3.0 else { return }
        lastResumePromptAt = now
        _ = stateMachine.openResponseWindow(now: now)
        voiceEngine.speak(CoachCueFormatter.resumePrompt())
        refreshSnapshot(forceLiveActivity: true)
    }

    func handleIncomingIMUSample(_ sample: IMUSample) {
        latestSample = sample
        if isRecordingIMU {
            imuRecorder.append(sample)
            recordedSampleCount += 1
        }
        if let onCalibrationSample {
            onCalibrationSample(sample)
            return
        }

        let now = Date()
        let snap = stateMachine.snapshot(now: now)
        let allowNod: Bool
        let allowShake: Bool

        switch snap.phase {
        case .ready:
            activeSetStartedAt = nil
            activeSetStartSampleTs = nil
            allowNod = true
            allowShake = true
        case .active:
            allowShake = false
            if snap.currentStep?.kind == .timed {
                // Timed sets auto-complete on countdown; disable nod so head motion cannot cut them short.
                allowNod = false
            } else if needsActiveSetGuard {
                if activeSetStartSampleTs == nil {
                    activeSetStartSampleTs = sample.ts
                }
                let sampleElapsed = activeSetStartSampleTs.map { sample.ts - $0 } ?? 0
                let wallElapsed = activeSetStartedAt.map { now.timeIntervalSince($0) } ?? 0
                if sampleElapsed >= activeSetNodGuardSeconds ||
                    wallElapsed >= activeSetNodGuardSeconds {
                    needsActiveSetGuard = false
                    allowNod = true
                } else {
                    allowNod = false
                }
            } else {
                allowNod = true
            }
        case .rest:
            activeSetStartedAt = nil
            activeSetStartSampleTs = nil
            allowNod = false
            allowShake = snap.canUndoCompletion
        case .paused:
            activeSetStartedAt = nil
            activeSetStartSampleTs = nil
            allowNod = true
            allowShake = false
        case .completed:
            activeSetStartedAt = nil
            activeSetStartSampleTs = nil
            allowNod = false
            allowShake = snap.canUndoCompletion
        case .idle:
            activeSetStartedAt = nil
            activeSetStartSampleTs = nil
            allowNod = false
            allowShake = false
        }

        let gesture = gestureDetector.process(
            sample: sample,
            allowNod: allowNod,
            allowShake: allowShake
        )
        guard let gesture else { return }

        switch gesture {
        case .nod:
            appendLog("Gesture detected: Double Nod")
            switch snap.phase {
            case .ready, .paused, .active:
                _ = handlePrimaryAdvance(source: "DoubleNod")
            default:
                break
            }
        case .shake:
            appendLog("Gesture detected: Shake")
            if snap.canUndoCompletion {
                handleUndoCompletion(source: "ShakeUndo")
            } else if snap.phase == .ready {
                audioEngine.playChime(.confirm)
                _ = handleSkipSet(source: "ShakeSkipSet")
            }
        }
    }

    private func startTickLoop() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { break }
                let events = self.stateMachine.tick(now: Date())
                if !events.isEmpty {
                    self.handleEvents(events)
                }
                self.refreshSnapshot(forceLiveActivity: !events.isEmpty)
            }
        }
    }

    private func handleEvents(_ events: [StateMachineEvent]) {
        for event in events {
            switch event {
            case .workoutStarted(let step):
                voiceEngine.speak(CoachCueFormatter.workoutStarted(step: step))
            case .setStarted:
                gestureDetector.reset()
                activeSetStartedAt = Date()
                activeSetStartSampleTs = latestSample?.ts
                needsActiveSetGuard = true
                audioEngine.playChime(.confirm)
            case .setCompleted(_, let rest):
                gestureDetector.clearPendingNod()
                completedSetsCount += 1
                audioEngine.playChime(.setDone)
                if rest > 0 {
                    voiceEngine.speak(CoachCueFormatter.restStarted(seconds: rest))
                    appendLog("Entered rest: \(rest)s (shake within 8s to undo)")
                }
            case .completionUndone(let step):
                completedSetsCount = max(0, completedSetsCount - 1)
                completionTeardownTask?.cancel()
                completionTeardownTask = nil
                gestureDetector.reset()
                needsActiveSetGuard = false
                audioEngine.playChime(.undo)
                appendLog("Restored \(step.exerciseName) \(step.setBadge)")
            case .restWarning15s:
                voiceEngine.speak(CoachCueFormatter.restWarning15s())
            case .restFinished(let nextStep):
                gestureDetector.clearPendingNod()
                voiceEngine.speak(CoachCueFormatter.nextSetReady(step: nextStep))
            case .restExtended(let added, _):
                voiceEngine.speak(CoachCueFormatter.restExtended(addedSeconds: added))
            case .exerciseSkipped(_, let nextStep):
                gestureDetector.clearPendingNod()
                voiceEngine.speak(CoachCueFormatter.exerciseSkipped(nextStep: nextStep))
            case .paused(let reason):
                appendLog("Paused due to \(reason.displayTitle)")
            case .resumed(let restoredPhase):
                audioEngine.playChime(.confirm)
                appendLog("Resumed -> \(restoredPhase.displayTitle)")
            case .workoutCompleted:
                voiceEngine.speak(CoachCueFormatter.workoutCompleted())
                scheduleCompletionTeardown()
            }
        }
    }

    /// Keeps IMU recording and audio keep-alive active through the 3-second final-set undo window,
    /// then persists the workout summary and releases background resources once the workout remains completed.
    private func scheduleCompletionTeardown() {
        completionTeardownTask?.cancel()
        let delaySeconds = WorkoutStateMachine.undoWindowDuration + 0.5
        completionTeardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard let self, !Task.isCancelled else { return }
            guard self.stateMachine.phase == .completed else { return }
            let files = self.tearDownBackgroundCapture()
            self.persistCurrentSessionIfNeeded(files: files)
            self.appendLog("Workout complete — released audio keep-alive and saved IMU session")
        }
    }

    private func persistCurrentSessionIfNeeded(files: IMURecordingFiles?) {
        guard !hasPersistedCurrentSession, let startedAt = currentSessionStartedAt else { return }
        hasPersistedCurrentSession = true

        let summary = WorkoutSessionSummary(
            planName: activePlanName.isEmpty ? "Workout" : activePlanName,
            startedAt: startedAt,
            endedAt: Date(),
            completedSets: completedSetsCount,
            totalSets: stateMachine.steps.count,
            exercises: currentSessionExerciseNames,
            imuSampleCount: files?.sampleCount ?? recordedSampleCount,
            droppedSampleCount: files?.droppedSampleCount ?? 0,
            csvFileName: files?.csvURL.lastPathComponent,
            jsonlFileName: files?.jsonlURL.lastPathComponent
        )
        do {
            try historyStore.append(summary)
            history = try historyStore.loadSessions()
        } catch {
            appendLog("Failed to save workout history: \(error.localizedDescription)")
        }
    }

    private func makeSyncKey(for snap: WorkoutStateSnapshot) -> LiveActivitySyncKey {
        LiveActivitySyncKey(
            phase: snap.phase,
            stepID: snap.currentStep?.id,
            isExtraRest: snap.isExtraRestActive,
            pauseReason: snap.pauseReason
        )
    }

    private func refreshSnapshot(forceLiveActivity: Bool = false) {
        let now = Date()
        snapshot = stateMachine.snapshot(now: now)
        let key = makeSyncKey(for: snapshot)
        // Guarantee Live Activity stays strictly in lock-step on EVERY state transition
        // (phase, set, extra-rest, or pause reason change), plus explicit forced updates (e.g. +1m rest).
        if forceLiveActivity || key != lastLiveActivitySyncKey {
            lastLiveActivitySyncKey = key
            lastLiveActivityUpdate = now
            liveActivity.update(with: makeContentState(now: now))
        }
    }

    public func makeContentState(now: Date = Date()) -> JimmyActivityAttributes.ContentState {
        let step = snapshot.currentStep
        let showsCountdown = snapshot.phase == .rest
            || (snapshot.phase == .active && step?.kind == .timed)

        let timerStart: Date?
        let timerEnd: Date?
        let isCountdown: Bool
        let isExtraRest = snapshot.phase == .ready && snapshot.isExtraRestActive

        if showsCountdown && snapshot.remainingSeconds > 0 {
            timerStart = now
            timerEnd = now.addingTimeInterval(TimeInterval(snapshot.remainingSeconds))
            isCountdown = true
        } else if snapshot.phase == .active {
            // Rep-based ACTIVE set: native SpringBoard count-up elapsed clock.
            let elapsedStart = now.addingTimeInterval(-TimeInterval(snapshot.elapsedSeconds))
            timerStart = elapsedStart
            timerEnd = elapsedStart.addingTimeInterval(3600)
            isCountdown = false
        } else if isExtraRest {
            let extraStart = now.addingTimeInterval(-TimeInterval(snapshot.extraRestSeconds))
            timerStart = extraStart
            timerEnd = extraStart.addingTimeInterval(3600)
            isCountdown = false
        } else {
            timerStart = nil
            timerEnd = nil
            isCountdown = false
        }

        return JimmyActivityAttributes.ContentState(
            exerciseName: step?.exerciseName ?? "Jimmy",
            setBadge: step?.setBadge ?? "-",
            targetBadge: step?.targetBadge ?? "",
            phase: snapshot.phase,
            countdownSeconds: showsCountdown ? snapshot.remainingSeconds : 0,
            extraRestSeconds: snapshot.extraRestSeconds,
            timerStartDate: timerStart,
            timerEndDate: timerEnd,
            isCountdown: isCountdown,
            isExtraRest: isExtraRest,
            pauseReason: snapshot.pauseReason,
            isResponseWindowOpen: snapshot.phase == .ready || snapshot.phase == .paused
        )
    }

    public func formatClock(_ totalSeconds: Int) -> String {
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.S"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        eventLogs.insert(line, at: 0)
        if eventLogs.count > 120 {
            eventLogs.removeLast(eventLogs.count - 120)
        }
    }
}
