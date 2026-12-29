import Foundation
import Observation

@MainActor
@Observable
public final class WorkoutCoordinator {
    public static let shared = WorkoutCoordinator(
        workoutSession: ProcessInfo.processInfo.arguments.contains("--uitesting-reset") ? nil : HealthWorkoutSession()
    )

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
    private let workoutSession: (any WorkoutSessionControlling)?
    public private(set) var workoutSessionStatus: WorkoutSessionStatus = .idle

    public private(set) var version = UUID()
    private var inputBoundary: TimeInterval = 0
    private var restPrompted = false
    var acceptsNod: Bool { restPrompted && (snapshot.phase == .ready || snapshot.phase == .rest) }
    private(set) var shakeUntil: TimeInterval?

    public private(set) var plans: [WorkoutPlan] = []
    public private(set) var history: [WorkoutSessionSummary] = []
    public private(set) var calibrationProfile: GestureCalibrationProfile = .defaultAirPods4
    public private(set) var motionSource: IMUSample.SensorLocation = .unknown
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

    private var tickTask: Task<Void, Never>?
    private var completionTeardownTask: Task<Void, Never>?
    private var lastResumePromptAt: Date = .distantPast

    private var currentSessionStartedAt: Date?
    private var timeline: WorkoutTimeline?
    private var healthWrites: Set<UUID> = []
    private(set) var setLogs: [UUID: SetLog] = [:]
    private var skippedSteps = Set<UUID>()
    private(set) var lastCompletedStep: WorkoutStep?
    var saveError: String?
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
        workoutSession: (any WorkoutSessionControlling)? = nil,
        voiceEngine: CoachVoiceProviding? = nil
    ) {
        self.catalog = catalog
        self.planStore = planStore
        self.historyStore = historyStore
        self.calibrationStore = calibrationStore
        self.imuRecorder = imuRecorder
        self.liveActivity = liveActivity
        self.workoutSession = workoutSession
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

    public func saveCalibrationProfile(_ profile: GestureCalibrationProfile) throws {
        try calibrationStore.save(profile)
        calibrationProfile = profile
        gestureDetector.profile = profile
        appendLog("Saved right AirPod tap calibration")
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
        motionSource = .unknown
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
            saveError = "Could not save plan. " + error.localizedDescription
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
        JimmyCommandRouter.onCardAction = { [weak self] action, version in
            guard let self else { return }
            if action == self.snapshot.phase.primaryAction || action == .addMinute {
                self.perform(action, expectedVersion: version, source: "LiveActivity")
            } else if self.snapshot.phase.primaryAction != nil {
                self.reconcileOnForeground()
            }
            await self.liveActivity.flush()
        }
        JimmyCommandRouter.onAdvance = { [weak self] in
            guard let self else { return "Jimmy is not ready." }
            return self.handlePrimaryAdvance(source: "Siri", startSource: .liveActivityIntent)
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

    public func startWorkout(plan: WorkoutPlan, source: WorkoutStartSource = .app) {
        startWorkout(name: plan.name.isEmpty ? "Workout" : plan.name, blocks: plan.blocks, source: source)
    }

    public func startWorkout(name: String, blocks: [ExerciseBlock], source: WorkoutStartSource = .app) {
        guard !blocks.isEmpty else { return }
        completionTeardownTask?.cancel()
        completionTeardownTask = nil
        if currentSessionStartedAt != nil && !hasPersistedCurrentSession {
            stopWorkout()
        } else if isRecordingIMU {
            _ = stopIMURecording()
        }

        onCalibrationSample = nil
        motionSource = .unknown
        activePlanName = name
        currentSessionStartedAt = Date()
        setLogs = [:]
        skippedSteps = []
        lastCompletedStep = nil
        timeline = nil
        currentSessionExerciseNames = blocks.map(\.exerciseName)
        completedSetsCount = 0
        hasPersistedCurrentSession = false

        gestureDetector.reset()
        latestSample = nil
        workoutSession?.start()
        audioEngine.startKeepAlive()
        motionEngine.start()
        startIMURecordingIfNeeded()

        let now = Date()
        let events = stateMachine.startWorkout(blocks: blocks, now: now)
        publish(events, now: now, startSource: source)
    }

    public func stopWorkout(saveHistory: Bool = true, syncHealth: Bool = true) {
        let now = Date()
        if saveHistory { advanceTime(now: now) }
        completionTeardownTask?.cancel()
        completionTeardownTask = nil
        let files = tearDownBackgroundCapture()
        if saveHistory {
            timeline?.close(snapshot, at: now, outcome: .stopped)
            persistCurrentSessionIfNeeded(files: files, syncHealth: syncHealth)
        }
        _ = stateMachine.startWorkout(blocks: [], now: Date())
        currentSessionStartedAt = nil
        restPrompted = false
        shakeUntil = nil
        activePlanName = ""
        snapshot = stateMachine.snapshot()
        version = UUID()
        appendLog("Workout stopped")
    }

    @discardableResult
    private func tearDownBackgroundCapture() -> IMURecordingFiles? {
        tickTask?.cancel()
        tickTask = nil
        liveActivity.endAll()
        workoutSession?.end()
        let files = stopIMURecording()
        motionEngine.stop()
        audioEngine.stopKeepAlive()
        return files
    }

    @discardableResult
    public func handlePrimaryAdvance(source: String = "UI", startSource: WorkoutStartSource = .app) -> String {
        if let action = snapshot.phase.primaryAction {
            return perform(action, expectedVersion: version, source: source)
        }
        let today = plans.first { $0.scheduledDate.map(Calendar.current.isDateInToday) == true }
        guard let plan = today ?? plans.first(where: { $0.scheduledDate == nil }),
              !plan.blocks.isEmpty else { return "Choose a workout plan for today." }
        startWorkout(plan: plan, source: startSource)
        return "Started \(plan.name)"
    }

    @discardableResult
    public func perform(
        _ action: WorkoutAction, expectedVersion: UUID, source: String = "UI",
        now: Date = Date()
    ) -> String {
        advanceTime(now: now)
        guard expectedVersion == version else {
            appendLog("[\(source)] Ignored stale \(action.rawValue)")
            if snapshot.phase.primaryAction != nil {
                liveActivity.update(with: presentation)
            }
            return "Workout already changed."
        }

        let events: [StateMachineEvent]
        let reply: String
        switch action {
        case .start, .endRest:
            guard action == snapshot.phase.primaryAction else { return "Workout already changed." }
            events = stateMachine.triggerStart(now: now)
            reply = action == .start ? "Started set" : "Ready for the next set"
        case .complete:
            events = stateMachine.completeActiveSet(now: now)
            reply = "Set complete"
        case .resume:
            events = stateMachine.resume(now: now)
            reply = "Resumed workout"
        case .addMinute:
            return handleAddRestTime(seconds: 60, source: source, now: now)
        case .skipSet:
            events = stateMachine.skipCurrentSet(now: now)
            reply = "Skipped set"
        case .skipExercise:
            events = stateMachine.skipCurrentExercise(now: now)
            reply = "Skipped exercise"
        case .undo:
            events = stateMachine.undoRecentCompletion(now: now)
            reply = "Restored previous set"
        }
        guard !events.isEmpty else { return "Action unavailable." }
        publish(events, now: now)
        appendLog("[\(source)] \(action.rawValue) → \(snapshot.phase.rawValue)")
        return reply
    }

    @discardableResult
    public func handleAddRestTime(seconds: Int = 60, source: String = "UI", now: Date = Date()) -> String {
        advanceTime(now: now)
        let events = stateMachine.addRestTime(seconds: seconds, now: now)
        guard !events.isEmpty else { return "Not resting right now." }
        publish(events, now: now)
        appendLog("[\(source)] Added \(seconds)s")
        return "Added \(seconds) seconds of rest"
    }

    @discardableResult
    public func handleSkipExercise(source: String = "UI") -> String {
        perform(.skipExercise, expectedVersion: version, source: source)
    }

    public func handlePause(reason: PauseReason, source: String = "UI") {
        let now = Date()
        advanceTime(now: now)
        let events = stateMachine.pause(reason: reason, now: now)
        guard !events.isEmpty else { return }
        publish(events, now: now)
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
        liveActivity.onLog = { [weak self] message in self?.appendLog(message) }
        workoutSession?.onStatus = { [weak self] status in
            guard let self else { return }
            workoutSessionStatus = status
            appendLog("HealthKit workout \(status)")
            // The first gesture can precede HealthKit's asynchronous running callback.
            if status == .running, snapshot.phase.primaryAction != nil {
                liveActivity.reconcile(with: presentation)
            }
        }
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
                self.motionSource = .unknown
                self.gestureDetector.reset()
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
        voiceEngine.speak(CoachCueFormatter.resumePrompt())
    }

    func handleIncomingIMUSample(_ sample: IMUSample) {
        if isRecordingIMU {
            imuRecorder.append(sample)
            recordedSampleCount += 1
        }
        let source = sample.sensorLocation ?? .unknown
        if motionSource != source { motionSource = source }
        if let onCalibrationSample {
            latestSample = sample
            onCalibrationSample(sample)
            return
        }

        // CoreMotion timestamps use system uptime. A queued sample can arrive
        // after a button or timer has already moved us to another set.
        guard sample.ts >= inputBoundary else { return }
        latestSample = sample
        let now = Date()
        if let deadline = snapshot.deadline, now >= deadline {
            advanceTime(now: now)
            return
        }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard acceptsNod, uptime - sample.ts < 0.5 else { return }
        let allowShake = shakeUntil.map { max(sample.ts, uptime) <= $0 } ?? false
        switch gestureDetector.restAnswer(sample, allowShake: allowShake) {
        case .start:
            if snapshot.phase == .rest {
                // Finish the extension and start atomically, without a second prompt.
                stateMachine.triggerStart(now: now)
            }
            publish(stateMachine.triggerStart(now: now), now: now)
        case .extend:
            handleAddRestTime(seconds: 30, source: "Shake", now: now)
        case nil: break
        }
    }

    public func reconcileOnForeground() {
        advanceTime(now: Date())
        if snapshot.phase.primaryAction != nil {
            workoutSession?.reconcile()
            liveActivity.reconcile(with: presentation)
        }
        for session in history {
            switch session.healthStatus {
            case .pending: saveToHealth(session.id)
            case .saved, .unverified: saveToHealth(session.id, verifyOnly: true)
            default: break
            }
        }
    }

    private func advanceTime(now: Date) {
        guard let wake = stateMachine.nextWake, now >= wake else { return }
        let events = stateMachine.tick(now: now)
        if events == [.restWarning15s] {
            scheduleWake()
            if (snapshot.deadline?.timeIntervalSince(now) ?? 0) > 14 {
                playCues(events)
            }
        } else if !events.isEmpty {
            publish(events, now: now)
        }
    }

    private func scheduleWake() {
        tickTask?.cancel()
        tickTask = nil
        guard let wake = stateMachine.nextWake else { return }
        tickTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, wake.timeIntervalSinceNow)))
            } catch { return }
            guard let self, !Task.isCancelled else { return }
            if Date() < wake {
                self.scheduleWake()
            } else {
                self.advanceTime(now: Date())
            }
        }
    }

    private func publish(_ events: [StateMachineEvent], now: Date, startSource: WorkoutStartSource? = nil) {
        let previous = snapshot
        snapshot = stateMachine.snapshot(now: now)
        version = UUID()
        inputBoundary = ProcessInfo.processInfo.systemUptime
        switch events.first {
        case .paused, .resumed, .restExtended:
            break // Preserve the prompt across pauses and extensions, never a partial gesture.
        default:
            restPrompted = false
        }
        shakeUntil = nil
        gestureDetector.reset()
        if let startSource {
            liveActivity.start(with: presentation, title: activePlanName, source: startSource)
        } else {
            liveActivity.update(with: presentation)
        }
        scheduleWake()
        if timeline == nil, case .setStarted = events.first {
            timeline = WorkoutTimeline(start: now, uptime: inputBoundary)
        } else {
            timeline?.transition(from: previous, to: snapshot, events: events, steps: stateMachine.steps, now: now)
        }
        appendLog("\(version.uuidString.prefix(8)) \(snapshot.phase.rawValue) \(snapshot.currentStep?.setBadge ?? "-")")
        for event in events {
            switch event {
            case .setCompleted(let step, _):
                completedSetsCount += 1
                lastCompletedStep = step
                setLogs[step.id] = SetLog(step: step)
            case .exerciseSkipped:
                let end = snapshot.phase == .completed ? snapshot.totalSteps : snapshot.stepIndex
                skippedSteps.formUnion(stateMachine.steps[previous.stepIndex..<end].map(\.id))
            case .completionUndone(let step):
                completedSetsCount = max(0, completedSetsCount - 1)
                lastCompletedStep = nil
                setLogs.removeValue(forKey: step.id)
            case .paused: workoutSession?.setPaused(true)
            case .resumed: workoutSession?.setPaused(false)
            case .workoutCompleted: scheduleCompletionTeardown()
            default: break
            }
        }
        playCues(events)
    }

    private func playCues(_ events: [StateMachineEvent]) {
        Task { @MainActor [weak self, version] in
            guard let self, self.version == version else { return }
            self.handleCues(events)
        }
    }

    private func handleCues(_ events: [StateMachineEvent]) {
        for event in events {
            switch event {
            case .workoutStarted(let step):
                voiceEngine.speak(CoachCueFormatter.workoutStarted(step: step))
            case .setStarted:
                audioEngine.playChime(.confirm)
            case .setCompleted(_, let rest):
                audioEngine.playChime(.setDone)
                if rest > 0 && snapshot.phase == .rest {
                    voiceEngine.speak(CoachCueFormatter.restStarted(seconds: snapshot.remainingSeconds))
                }
            case .completionUndone(let step):
                audioEngine.playChime(.undo)
                appendLog("Restored \(step.exerciseName) \(step.setBadge)")
            case .restWarning15s:
                if events.count == 1 { voiceEngine.speak(CoachCueFormatter.restWarning15s()) }
            case .restFinished(let nextStep):
                if snapshot.isExtraRestActive {
                    voiceEngine.speak("\(nextStep.exerciseName), ready?")
                    inputBoundary = ProcessInfo.processInfo.systemUptime
                    restPrompted = true
                    shakeUntil = inputBoundary + 6
                } else {
                    voiceEngine.speak(nextStep.exerciseName)
                }
            case .restExtended(let added, _):
                if !acceptsNod { voiceEngine.speak(CoachCueFormatter.restExtended(addedSeconds: added)) }
            case .exerciseSkipped(_, let nextStep):
                if let nextStep {
                    voiceEngine.speak(CoachCueFormatter.exerciseSkipped(nextStep: nextStep))
                }
            case .paused(let reason):
                appendLog("Paused due to \(reason.displayTitle)")
            case .resumed(let restoredPhase):
                audioEngine.playChime(.confirm)
                appendLog("Resumed -> \(restoredPhase.displayTitle)")
            case .workoutCompleted:
                voiceEngine.speak(CoachCueFormatter.workoutCompleted())
            }
        }
    }

    private func scheduleCompletionTeardown() {
        tickTask?.cancel()
        motionEngine.stop()
        let files = stopIMURecording()
        persistCurrentSessionIfNeeded(files: files)
        // Let the final voice cue play. Saving and stopping motion happen immediately.
        completionTeardownTask?.cancel()
        completionTeardownTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard let self, self.snapshot.phase == .completed else { return }
            // Keep workout runtime through the final background ActivityKit request.
            await self.liveActivity.endAll()?.value
            guard !Task.isCancelled else { return }
            self.audioEngine.stopKeepAlive()
            self.workoutSession?.end()
            self.completionTeardownTask = nil
        }
    }

    private func persistCurrentSessionIfNeeded(files: IMURecordingFiles?, syncHealth: Bool = true) {
        guard !hasPersistedCurrentSession, let startedAt = currentSessionStartedAt else { return }
        hasPersistedCurrentSession = true

        let shouldSaveToHealth = syncHealth && workoutSession != nil && timeline?.hasWork == true
        var summary = WorkoutSessionSummary(
            planName: activePlanName.isEmpty ? "Workout" : activePlanName,
            startedAt: timeline?.startedAt ?? startedAt,
            endedAt: timeline?.endedAt ?? Date(),
            completedSets: completedSetsCount,
            totalSets: stateMachine.steps.count,
            exercises: currentSessionExerciseNames,
            imuSampleCount: files?.sampleCount ?? recordedSampleCount,
            droppedSampleCount: files?.droppedSampleCount ?? 0,
            csvFileName: files?.csvURL.lastPathComponent,
            jsonlFileName: files?.jsonlURL.lastPathComponent,
            timeline: timeline,
            healthStatus: shouldSaveToHealth ? .pending : (syncHealth ? nil : .localOnly)
        )
        summary.plannedSteps = stateMachine.steps
        summary.setLogs = setLogs
        summary.skippedSteps = skippedSteps
        do {
            try historyStore.append(summary)
        } catch {
            saveError = "Could not save workout history. " + error.localizedDescription
        }
        history.insert(summary, at: 0)
        if shouldSaveToHealth { saveToHealth(summary.id) }
    }

    func correctSet(_ log: SetLog, step: WorkoutStep, sessionID: UUID? = nil) {
        guard log.loadKg.isFinite, log.loadKg >= 0, (log.reps ?? 0) >= 0 else { return }
        // The last timed set can finish while the previous set's editor is open.
        let persistedID = sessionID ?? (hasPersistedCurrentSession ? history.first?.id : nil)
        if let persistedID {
            guard let index = history.firstIndex(where: { $0.id == persistedID }),
                  history[index].recordedSteps.contains(where: { $0.id == step.id }) else { return }
            var updated = history[index]
            if updated.setLogs == nil { updated.setLogs = [:] }
            updated.setLogs?[step.id] = log
            do {
                try historyStore.append(updated)
                history[index] = updated
            } catch { saveError = error.localizedDescription }
        } else if setLogs[step.id] != nil {
            setLogs[step.id] = log
        }
    }

    func saveToHealth(_ id: UUID, verifyOnly: Bool = false) {
        guard let workoutSession, let row = history.firstIndex(where: { $0.id == id }),
              let timeline = history[row].timeline,
              timeline.hasWork,
              verifyOnly || ![.saved, .verified, .unverified].contains(history[row].healthStatus),
              healthWrites.insert(id).inserted else { return }
        // A read-only check must never leave a pending write in a concurrently edited record.
        if !verifyOnly { history[row].healthStatus = .pending }
        Task {
            defer { healthWrites.remove(id) }
            let status: HealthSaveStatus
            do {
                if verifyOnly {
                    status = try await workoutSession.verify(id: id, timeline: timeline)
                } else {
                    status = try await workoutSession.save(id: id, timeline: timeline)
                }
                appendLog("HealthKit save \(id.uuidString.prefix(8)) \(status)")
            } catch {
                status = verifyOnly ? .unverified : .failed
                appendLog("HealthKit save failed: \(error.localizedDescription)")
            }
            // A second workout may have started or this row may have been deleted.
            guard let index = history.firstIndex(where: { $0.id == id }) else { return }
            history[index].healthStatus = status
            do {
                try historyStore.append(history[index])
            } catch {
                appendLog("Failed to save Health status: \(error.localizedDescription)")
            }
        }
    }

    public var presentation: JimmyActivityAttributes.ContentState {
        let step = snapshot.currentStep
        let extra = snapshot.isExtraRestActive
        let paused = snapshot.phase == .paused
        let showClock = snapshot.deadline != nil || extra
        let extraEnd = snapshot.phaseStartedAt.addingTimeInterval(8 * 3600)
        let frozen = extra ? snapshot.extraRestSeconds : snapshot.remainingSeconds
        return JimmyActivityAttributes.ContentState(
            exerciseName: step?.exerciseName ?? "Jimmy",
            setBadge: step?.setBadge ?? "",
            targetBadge: step?.targetBadge ?? "",
            phase: snapshot.phase,
            timerStartDate: showClock ? snapshot.phaseStartedAt : nil,
            timerEndDate: paused ? nil : (extra ? extraEnd : snapshot.deadline),
            pauseReason: snapshot.pauseReason,
            frozenSeconds: paused && (extra || frozen > 0) ? frozen : nil,
            version: version,
            shortSet: step.map { "\($0.setIndex)/\($0.totalSets)" },
            targetReps: step?.kind == .reps ? (step?.targetReps ?? 10) : nil,
            targetSeconds: step?.kind == .timed ? (step?.targetDuration ?? 60) : nil,
            loadKg: step?.loadKg
        )
    }

    public func appendLog(_ message: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let line = "[\(formatter.string(from: Date()))] \(message)"
        eventLogs.insert(line, at: 0)
        if eventLogs.count > 600 {
            eventLogs.removeLast(eventLogs.count - 600)
        }
    }
}
