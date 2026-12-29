import Foundation
import Observation

public struct LogEntry: Identifiable, Sendable {
    public let id = UUID()
    public let time: Date
    public let message: String

    public var formattedTime: String {
        Self.formatter.string(from: time)
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.S"
        return f
    }()
}

@MainActor
@Observable
public final class WorkoutCoordinator {
    public static let shared = WorkoutCoordinator()

    public let stateMachine = WorkoutStateMachine()
    public let audioEngine = AudioKeepAliveEngine()
    public let motionEngine = HeadphoneMotionEngine()
    public let gestureDetector = HeadGestureDetector()
    public let imuRecorder = IMURecorder()
    public let liveActivity = LiveActivityManager()

    public private(set) var snapshot: WorkoutStateSnapshot
    public private(set) var latestSample: IMUSample?
    public private(set) var isRecordingIMU: Bool = false
    public private(set) var recordedSampleCount: Int = 0
    public private(set) var lastExportedFiles: IMURecordingFiles?
    public private(set) var logs: [LogEntry] = []

    public var duckReleaseMode: DuckReleaseMode {
        get { audioEngine.duckReleaseMode }
        set {
            audioEngine.duckReleaseMode = newValue
            appendLog("Duck release mode -> \(newValue.rawValue)")
        }
    }

    /// Minimum active-set duration (in IMU stream seconds) before Double-Nod completion is accepted,
    /// preventing residual head motion right after starting a set from finishing it prematurely.
    public var activeSetDoubleNodGuardSeconds: Double = 3.5

    private var tickTask: Task<Void, Never>?
    private var completionTeardownTask: Task<Void, Never>?
    private var lastLiveActivityUpdate: Date = .distantPast
    private var lastResumePromptAt: Date = .distantPast
    private var activeSetStartedAt: Date?
    private var activeSetStartSampleTs: Double?
    private var needsActiveSetGuard: Bool = false

    public init() {
        self.snapshot = stateMachine.snapshot(now: Date())
        wireCallbacks()
        registerCommandRouter()
    }

    public func registerCommandRouter() {
        JimmyCommandRouter.onAdvance = { [weak self] in
            guard let self else { return "Jimmy 未就绪" }
            return self.handlePrimaryAdvance(source: "Siri / LiveActivity")
        }
        JimmyCommandRouter.onAddRestSeconds = { [weak self] seconds in
            guard let self else { return "Jimmy 未就绪" }
            return self.handleAddRestTime(seconds: seconds, source: "Siri")
        }
        JimmyCommandRouter.onSkipExercise = { [weak self] in
            guard let self else { return "Jimmy 未就绪" }
            return self.handleSkipExercise(source: "Siri")
        }
    }

    public func startDemoWorkout(blocks: [ExerciseBlock] = DemoWorkout.stage1Sample) {
        completionTeardownTask?.cancel()
        completionTeardownTask = nil
        if isRecordingIMU {
            stopIMURecording()
        }
        audioEngine.startKeepAlive()
        motionEngine.start()
        startIMURecordingIfNeeded()

        let events = stateMachine.startWorkout(blocks: blocks, now: Date())
        handleEvents(events)
        refreshSnapshot()
        liveActivity.start(with: makeContentState(), title: "Jimmy Stage 1")
        startTickLoop()
    }

    public func stopWorkout() {
        completionTeardownTask?.cancel()
        completionTeardownTask = nil
        tearDownBackgroundCapture()
        _ = stateMachine.startWorkout(blocks: [], now: Date())
        refreshSnapshot()
        appendLog("Workout stopped")
    }

    private func tearDownBackgroundCapture() {
        tickTask?.cancel()
        tickTask = nil
        liveActivity.endAll()
        stopIMURecording()
        motionEngine.stop()
        audioEngine.stopKeepAlive()
    }

    @discardableResult
    public func handlePrimaryAdvance(source: String = "UI") -> String {
        let now = Date()
        switch snapshot.phase {
        case .idle, .completed:
            startDemoWorkout()
            return "已开始 Jimmy 训练"
        case .ready, .rest:
            let events = stateMachine.triggerStart(now: now)
            handleEvents(events)
            refreshSnapshot(forceLiveActivity: true)
            appendLog("[\(source)] Triggered Start")
            return "开始\(snapshot.currentStep?.exerciseName ?? "训练")"
        case .active:
            let events = stateMachine.completeActiveSet(now: now)
            handleEvents(events)
            refreshSnapshot(forceLiveActivity: true)
            appendLog("[\(source)] Completed Set")
            return "本组完成"
        case .paused:
            let events = stateMachine.resume(now: now)
            handleEvents(events)
            refreshSnapshot(forceLiveActivity: true)
            appendLog("[\(source)] Resumed")
            return "已恢复训练"
        }
    }

    @discardableResult
    public func handleAddRestTime(seconds: Int = 60, source: String = "UI") -> String {
        let events = stateMachine.addRestTime(seconds: seconds, now: Date())
        guard !events.isEmpty else {
            appendLog("[\(source)] AddRestTime ignored in phase \(snapshot.phase.rawValue)")
            return "当前不在休息或准备阶段"
        }
        handleEvents(events)
        refreshSnapshot(forceLiveActivity: true)
        return "已多歇 \(seconds / 60) 分钟"
    }

    @discardableResult
    public func handleSkipExercise(source: String = "UI") -> String {
        let events = stateMachine.skipCurrentExercise(now: Date())
        guard !events.isEmpty else { return "当前没有可跳过的动作" }
        handleEvents(events)
        refreshSnapshot(forceLiveActivity: true)
        appendLog("[\(source)] Skipped exercise")
        return "已跳过，进入\(snapshot.currentStep?.exerciseName ?? "结束")"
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
        appendLog("[\(source)] Paused (\(reason.displayTitle))")
    }

    public func testDuckSpeak(_ phrase: String) {
        if !audioEngine.isKeepAliveRunning {
            audioEngine.startKeepAlive()
        }
        audioEngine.speakCue(phrase)
    }

    public func testChime(_ kind: ChimeKind) {
        audioEngine.playChime(kind)
        appendLog("Played chime: \(kind.rawValue)")
    }

    public func openTestResponseWindow() {
        _ = stateMachine.openResponseWindow(now: Date())
        audioEngine.speakCue("准备好了吗")
        refreshSnapshot(forceLiveActivity: true)
        appendLog("Opened 7s gesture response window")
    }

    public func runMockGesture(_ script: MockGestureScript) {
        if !isRecordingIMU {
            startIMURecordingIfNeeded()
        }
        motionEngine.runMockScript(script)
    }

    public func startIMURecordingIfNeeded() {
        guard !isRecordingIMU else { return }
        do {
            let urls = try imuRecorder.startSession(tag: "stage1")
            isRecordingIMU = true
            recordedSampleCount = 0
            appendLog("IMU recording started -> \(urls.csvURL.lastPathComponent)")
        } catch {
            appendLog("IMU recording start failed: \(error.localizedDescription)")
        }
    }

    public func stopIMURecording() {
        guard isRecordingIMU else { return }
        isRecordingIMU = false
        if let files = imuRecorder.stopSession() {
            lastExportedFiles = files
            recordedSampleCount = files.sampleCount
            if let err = files.writeErrorMessage {
                appendLog("IMU saved with write error (\(err)): \(files.sampleCount) written, \(files.droppedSampleCount) dropped")
            } else {
                appendLog("IMU saved: \(files.sampleCount) samples (\(files.csvURL.lastPathComponent))")
            }
        }
    }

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
            self?.snapshot.activeIMULabel ?? "idle"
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

        liveActivity.onLog = { [weak self] msg in
            self?.appendLog(msg)
        }
    }

    private func promptResumeIfPaused(now: Date = Date()) {
        guard stateMachine.phase == .paused else { return }
        guard now.timeIntervalSince(lastResumePromptAt) >= 3.0 else { return }
        lastResumePromptAt = now
        _ = stateMachine.openResponseWindow(now: now)
        audioEngine.speakCue("继续吗")
        refreshSnapshot(forceLiveActivity: true)
    }

    func handleIncomingIMUSample(_ sample: IMUSample) {
        latestSample = sample
        if isRecordingIMU {
            imuRecorder.append(sample)
            recordedSampleCount += 1
        }

        let now = Date()
        let snap = stateMachine.snapshot(now: now)
        let allowActiveDoubleNod: Bool
        if snap.phase == .active {
            if needsActiveSetGuard {
                if activeSetStartSampleTs == nil {
                    activeSetStartSampleTs = sample.ts
                }
                let sampleElapsed = activeSetStartSampleTs.map { sample.ts - $0 } ?? 0
                let wallElapsed = activeSetStartedAt.map { now.timeIntervalSince($0) } ?? 0
                if sampleElapsed >= activeSetDoubleNodGuardSeconds ||
                    wallElapsed >= activeSetDoubleNodGuardSeconds {
                    needsActiveSetGuard = false
                    allowActiveDoubleNod = true
                } else {
                    allowActiveDoubleNod = false
                }
            } else {
                allowActiveDoubleNod = true
            }
        } else {
            activeSetStartedAt = nil
            activeSetStartSampleTs = nil
            allowActiveDoubleNod = false
        }

        let gesture = gestureDetector.process(
            sample: sample,
            isResponseWindowOpen: snap.isInResponseWindow,
            isActiveSet: allowActiveDoubleNod,
            isUndoWindowOpen: snap.canUndoCompletion
        )
        guard let gesture else { return }

        switch gesture {
        case .singleNod:
            appendLog("Gesture detected: Single Nod")
            audioEngine.playChime(.confirm)
            if snap.phase == .paused {
                _ = handlePrimaryAdvance(source: "SingleNod")
            } else if snap.phase == .ready {
                _ = handlePrimaryAdvance(source: "SingleNod")
            }
        case .doubleNod:
            appendLog("Gesture detected: Double Nod")
            if snap.phase == .active {
                _ = handlePrimaryAdvance(source: "DoubleNod")
            }
        case .shake:
            appendLog("Gesture detected: Shake")
            if snap.canUndoCompletion {
                audioEngine.playChime(.undo)
                handleUndoCompletion(source: "ShakeUndo")
            } else if snap.isInResponseWindow && snap.phase == .ready {
                audioEngine.playChime(.confirm)
                _ = handleSkipExercise(source: "ShakeSkip")
            }
        }
    }

    private func handleEvents(_ events: [StateMachineEvent]) {
        for event in events {
            switch event {
            case .workoutStarted(let step):
                audioEngine.speakCue("\(step.exerciseName)第\(step.setIndex)组")
            case .setStarted:
                gestureDetector.reset()
                activeSetStartedAt = Date()
                activeSetStartSampleTs = latestSample?.ts
                needsActiveSetGuard = true
                audioEngine.playChime(.confirm)
            case .setCompleted(_, let rest):
                audioEngine.playChime(.setDone)
                if rest > 0 {
                    appendLog("Entered rest: \(rest)s (3s shake to undo)")
                }
            case .completionUndone(let step):
                completionTeardownTask?.cancel()
                completionTeardownTask = nil
                gestureDetector.reset()
                needsActiveSetGuard = false
                audioEngine.playChime(.undo)
                appendLog("Restored active set: \(step.exerciseName)")
            case .restWarning15s:
                audioEngine.speakCue("还有15秒")
            case .restFinished(let next):
                audioEngine.speakCue("\(next.exerciseName)第\(next.setIndex)组")
            case .restExtended(let added, let total):
                audioEngine.playChime(.confirm)
                appendLog("Rest extended +\(added)s (remaining \(total)s)")
            case .exerciseSkipped(let skipped, let next):
                if let next {
                    audioEngine.speakCue("跳过\(skipped)，下一项\(next.exerciseName)")
                }
            case .paused(let reason):
                appendLog("State paused: \(reason.displayTitle)")
            case .resumed:
                audioEngine.playChime(.confirm)
            case .workoutCompleted:
                audioEngine.speakCue("训练完成")
                completionTeardownTask?.cancel()
                completionTeardownTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(WorkoutStateMachine.undoWindowDuration + 0.2))
                    guard let self, !Task.isCancelled, self.stateMachine.phase == .completed else { return }
                    self.tearDownBackgroundCapture()
                    self.appendLog("Workout completed: background capture & audio keep-alive stopped")
                }
            }
        }
    }

    private func startTickLoop() {
        tickTask?.cancel()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { break }
                let now = Date()
                let events = self.stateMachine.tick(now: now)
                if !events.isEmpty {
                    self.handleEvents(events)
                }
                self.refreshSnapshot(forceLiveActivity: !events.isEmpty)
            }
        }
    }

    private func refreshSnapshot(forceLiveActivity: Bool = false) {
        let now = Date()
        snapshot = stateMachine.snapshot(now: now)
        if liveActivity.isActive && (forceLiveActivity || now.timeIntervalSince(lastLiveActivityUpdate) >= 1.0) {
            lastLiveActivityUpdate = now
            liveActivity.update(with: makeContentState())
        }
    }

    private func makeContentState() -> JimmyActivityAttributes.ContentState {
        let step = snapshot.currentStep
        return JimmyActivityAttributes.ContentState(
            exerciseName: step?.exerciseName ?? "Jimmy",
            setBadge: step?.setBadge ?? "-/-",
            phase: snapshot.phase,
            countdownSeconds: snapshot.remainingSeconds,
            extraRestSeconds: snapshot.extraRestSeconds,
            pauseReason: snapshot.pauseReason,
            isResponseWindowOpen: snapshot.isInResponseWindow
        )
    }

    private func appendLog(_ message: String) {
        logs.insert(LogEntry(time: Date(), message: message), at: 0)
        if logs.count > 120 {
            logs.removeLast(logs.count - 120)
        }
    }
}
