import Foundation

public enum ExerciseKind: String, Codable, Sendable, CaseIterable {
    case timed
    case reps

    public var displayTitle: String {
        switch self {
        case .reps: return "Reps"
        case .timed: return "Timed"
        }
    }
}

public struct ExerciseTemplate: Identifiable, Codable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let imuLabel: String
    public let group: String
    public let equipment: String
    public let defaultKind: ExerciseKind
    public let defaultTarget: Int
    public let defaultRestSeconds: Int
    public let symbolName: String
    public let supportsLoad: Bool

    public init(
        id: String,
        name: String,
        imuLabel: String,
        group: String,
        equipment: String = "body only",
        defaultKind: ExerciseKind = .reps,
        defaultTarget: Int = 10,
        defaultRestSeconds: Int = 90,
        symbolName: String = "figure.strengthtraining.traditional",
        supportsLoad: Bool = true
    ) {
        self.id = id
        self.name = name
        self.imuLabel = imuLabel
        self.group = group
        self.equipment = equipment
        self.defaultKind = defaultKind
        self.defaultTarget = max(1, defaultTarget)
        self.defaultRestSeconds = max(0, defaultRestSeconds)
        self.symbolName = symbolName
        self.supportsLoad = supportsLoad
    }

    public func makeBlock(
        sets: Int = 3,
        loadKg: Double? = nil
    ) -> ExerciseBlock {
        ExerciseBlock(
            exerciseName: name,
            imuLabel: imuLabel,
            sets: sets,
            kind: defaultKind,
            targetDuration: defaultKind == .timed ? defaultTarget : nil,
            targetReps: defaultKind == .reps ? defaultTarget : nil,
            loadKg: loadKg,
            restSeconds: defaultRestSeconds,
            symbolName: symbolName
        )
    }
}

public struct ExerciseBlock: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var exerciseName: String
    public var imuLabel: String
    public var sets: Int
    public var kind: ExerciseKind
    public var targetDuration: Int?
    public var targetReps: Int?
    public var loadKg: Double?
    public var restSeconds: Int
    public var transitionRestSeconds: Int
    public var symbolName: String

    public init(
        id: UUID = UUID(),
        exerciseName: String,
        imuLabel: String,
        sets: Int,
        kind: ExerciseKind,
        targetDuration: Int? = nil,
        targetReps: Int? = nil,
        loadKg: Double? = nil,
        restSeconds: Int,
        transitionRestSeconds: Int? = nil,
        symbolName: String = "figure.strengthtraining.traditional"
    ) {
        self.id = id
        self.exerciseName = exerciseName
        self.imuLabel = imuLabel
        self.sets = max(1, sets)
        self.kind = kind
        self.targetDuration = targetDuration
        self.targetReps = targetReps
        self.loadKg = loadKg.flatMap { $0 > 0 ? $0 : nil }
        self.restSeconds = max(0, restSeconds)
        self.transitionRestSeconds = max(0, transitionRestSeconds ?? restSeconds)
        self.symbolName = symbolName
    }

    public var summaryText: String {
        let target: String
        switch kind {
        case .reps:
            target = "\(targetReps ?? 10) reps"
        case .timed:
            target = "\(targetDuration ?? 60)s"
        }
        let loadPart: String
        if let loadKg, loadKg > 0 {
            let formatted = loadKg.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f", loadKg)
                : String(format: "%.1f", loadKg)
            loadPart = " · +\(formatted) kg"
        } else {
            loadPart = ""
        }
        return "\(sets) × \(target)\(loadPart) · Rest \(restSeconds)s"
    }

    public static func expand(_ blocks: [ExerciseBlock]) -> [WorkoutStep] {
        var steps: [WorkoutStep] = []
        for (blockIdx, block) in blocks.enumerated() {
            let isLastBlock = blockIdx == blocks.count - 1
            for setNumber in 1...block.sets {
                let isLastSetOfBlock = setNumber == block.sets
                let stepRest: Int
                if isLastBlock && isLastSetOfBlock {
                    stepRest = 0
                } else if isLastSetOfBlock {
                    stepRest = block.transitionRestSeconds
                } else {
                    stepRest = block.restSeconds
                }
                steps.append(
                    WorkoutStep(
                        blockID: block.id,
                        exerciseName: block.exerciseName,
                        imuLabel: block.imuLabel,
                        setIndex: setNumber,
                        totalSets: block.sets,
                        kind: block.kind,
                        targetDuration: block.targetDuration,
                        targetReps: block.targetReps,
                        loadKg: block.loadKg,
                        restSeconds: stepRest,
                        symbolName: block.symbolName
                    )
                )
            }
        }
        return steps
    }
}

/// Plans follow a calendar day wherever the user trains. Session timestamps stay absolute.
struct ScheduledDay: Codable, Equatable, Sendable {
    private let components: DateComponents

    init(_ date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) {
        components = calendar.dateComponents([.year, .month, .day], from: date)
    }

    func date(in calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        calendar.date(from: components)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let components = try? container.decode(DateComponents.self) {
            self.components = components
        } else {
            // Early journal builds saved local midnight as an absolute date.
            let legacy = try container.decode(Date.self)
            self.components = ScheduledDay(legacy).components
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(components)
    }
}

public struct WorkoutPlan: Identifiable, Codable, Sendable, Equatable {
    private var scheduledFor: ScheduledDay?
    public var scheduledDate: Date? {
        get { scheduledFor?.date() }
        set { scheduledFor = newValue.map { ScheduledDay($0) } }
    }
    public let id: UUID
    public var name: String
    public var blocks: [ExerciseBlock]
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        blocks: [ExerciseBlock],
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.blocks = blocks
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var totalSets: Int {
        blocks.reduce(0) { $0 + $1.sets }
    }

    public var estimatedMinutes: Int {
        let totalSeconds = blocks.reduce(0) { acc, block in
            let activePerSet = block.kind == .timed ? (block.targetDuration ?? 60) : 40
            let restTotal = max(0, block.sets - 1) * block.restSeconds + block.transitionRestSeconds
            return acc + block.sets * activePerSet + restTotal
        }
        return max(1, Int((Double(totalSeconds) / 60.0).rounded()))
    }
}

public struct WorkoutStep: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let blockID: UUID
    public let exerciseName: String
    public let imuLabel: String
    public let setIndex: Int
    public let totalSets: Int
    public let kind: ExerciseKind
    public let targetDuration: Int?
    public let targetReps: Int?
    public let loadKg: Double?
    public let restSeconds: Int
    public let symbolName: String

    public init(
        id: UUID = UUID(),
        blockID: UUID = UUID(),
        exerciseName: String,
        imuLabel: String,
        setIndex: Int,
        totalSets: Int,
        kind: ExerciseKind,
        targetDuration: Int? = nil,
        targetReps: Int? = nil,
        loadKg: Double? = nil,
        restSeconds: Int,
        symbolName: String = "figure.strengthtraining.traditional"
    ) {
        self.id = id
        self.blockID = blockID
        self.exerciseName = exerciseName
        self.imuLabel = imuLabel
        self.setIndex = setIndex
        self.totalSets = totalSets
        self.kind = kind
        self.targetDuration = targetDuration
        self.targetReps = targetReps
        self.loadKg = loadKg
        self.restSeconds = restSeconds
        self.symbolName = symbolName
    }

    public var setBadge: String {
        "Set \(setIndex)/\(totalSets)"
    }

    public var targetBadge: String {
        var parts: [String] = []
        switch kind {
        case .reps:
            if let reps = targetReps {
                parts.append("\(reps) reps")
            }
        case .timed:
            if let dur = targetDuration {
                parts.append("\(dur)s")
            }
        }
        if let loadKg, loadKg > 0 {
            let formatted = loadKg.truncatingRemainder(dividingBy: 1) == 0
                ? String(format: "%.0f", loadKg)
                : String(format: "%.1f", loadKg)
            parts.append("+\(formatted) kg")
        }
        return parts.joined(separator: " · ")
    }
}

/// Offsets preserve fractional seconds even when history dates use ISO 8601
/// without fractions. CSV and JSONL timestamps use the Core Motion uptime clock.
public struct WorkoutTimeline: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case work, rest, extraRest, ready, paused
    }

    public enum Outcome: String, Codable, Sendable {
        case completed, skipped, stopped
    }

    public struct Entry: Codable, Equatable, Sendable {
        public let kind: Kind
        public let step: WorkoutStep
        public let startOffset: TimeInterval
        public let endOffset: TimeInterval
        public var outcome: Outcome?

        public var duration: TimeInterval { endOffset - startOffset }
    }

    public let startEpoch: TimeInterval
    public let imuStartTimestamp: TimeInterval
    public internal(set) var entries: [Entry] = []

    public var startedAt: Date { Date(timeIntervalSince1970: startEpoch) }
    public var duration: TimeInterval { entries.last?.endOffset ?? 0 }
    public var endedAt: Date { startedAt.addingTimeInterval(duration) }

    init(start: Date, uptime: TimeInterval) {
        startEpoch = start.timeIntervalSince1970
        imuStartTimestamp = uptime
    }
}

public enum HealthSaveStatus: String, Codable, Sendable {
    case pending, saved, failed, unavailable, localOnly, unverified, missing, verified
}

public struct SetLog: Codable, Sendable, Equatable {
    public var reps: Int?
    public var loadKg: Double

    init(step: WorkoutStep) {
        reps = step.kind == .reps ? step.targetReps ?? 10 : nil
        loadKg = step.loadKg ?? 0
    }

    var label: String {
        var parts = [String]()
        if let reps { parts.append("\(reps) reps") }
        if loadKg > 0 { parts.append("+\(loadKg.formatted()) kg") }
        return parts.joined(separator: " · ")
    }
}

public struct WorkoutSessionSummary: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let planName: String
    public let startedAt: Date
    public let endedAt: Date
    public let completedSets: Int
    public let totalSets: Int
    public let exercises: [String]
    public let imuSampleCount: Int
    public let droppedSampleCount: Int
    public let csvFileName: String?
    public let jsonlFileName: String?
    public let timeline: WorkoutTimeline?
    public var healthStatus: HealthSaveStatus?
    public var plannedSteps: [WorkoutStep]?
    public var setLogs: [UUID: SetLog]?
    public var skippedSteps: Set<UUID>?

    public var recordedSteps: [WorkoutStep] {
        if let plannedSteps { return plannedSteps }
        var seen = Set<UUID>()
        return (timeline?.entries ?? []).compactMap { entry in
            seen.insert(entry.step.id).inserted ? entry.step : nil
        }
    }

    public var isTraining: Bool {
        completedSets > 0 || timeline?.entries.contains {
            $0.kind == .work && $0.duration > 0
        } == true
    }

    public init(
        id: UUID = UUID(),
        planName: String,
        startedAt: Date,
        endedAt: Date,
        completedSets: Int,
        totalSets: Int,
        exercises: [String],
        imuSampleCount: Int,
        droppedSampleCount: Int = 0,
        csvFileName: String? = nil,
        jsonlFileName: String? = nil,
        timeline: WorkoutTimeline? = nil,
        healthStatus: HealthSaveStatus? = nil
    ) {
        self.id = id
        self.planName = planName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.completedSets = completedSets
        self.totalSets = totalSets
        self.exercises = exercises
        self.imuSampleCount = imuSampleCount
        self.droppedSampleCount = droppedSampleCount
        self.csvFileName = csvFileName
        self.jsonlFileName = jsonlFileName
        self.timeline = timeline
        self.healthStatus = healthStatus
    }

    public var durationSeconds: Int {
        if let timeline { return Int(timeline.duration) }
        return max(0, Int(endedAt.timeIntervalSince(startedAt)))
    }
}

public enum WorkoutPhase: String, Codable, Sendable, Equatable {
    case idle
    case ready
    case active
    case rest
    case paused
    case completed

    public var displayTitle: String {
        switch self {
        case .idle: return "Idle"
        case .ready: return "Ready"
        case .active: return "Active"
        case .rest: return "Rest"
        case .paused: return "Paused"
        case .completed: return "Completed"
        }
    }
}

public enum PauseReason: String, Codable, Sendable, Equatable {
    case headphonesRemoved
    case audioInterruption
    case manual

    public var displayTitle: String {
        switch self {
        case .headphonesRemoved: return "AirPods Removed"
        case .audioInterruption: return "Audio Interrupted"
        case .manual: return "Paused"
        }
    }
}
