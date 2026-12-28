import Foundation

public protocol WorkoutPlanStoring: Sendable {
    func loadPlans() throws -> [WorkoutPlan]
    func save(_ plan: WorkoutPlan) throws
    func delete(id: UUID) throws
    func replaceAll(_ plans: [WorkoutPlan]) throws
}

public protocol WorkoutHistoryStoring: Sendable {
    func loadSessions() throws -> [WorkoutSessionSummary]
    func append(_ session: WorkoutSessionSummary) throws
    func delete(id: UUID) throws
}

public protocol GestureCalibrationStoring: Sendable {
    func loadProfile() throws -> GestureCalibrationProfile?
    func save(_ profile: GestureCalibrationProfile) throws
    func clear() throws
}

public final class JSONWorkoutPlanStore: WorkoutPlanStoring, @unchecked Sendable {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.seekmi.jimmy.planStore")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("JimmyData", isDirectory: true)
        self.fileURL = baseDir.appendingPathComponent("plans.json")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func loadPlans() throws -> [WorkoutPlan] {
        try queue.sync {
            try readUnlocked()
        }
    }

    public func save(_ plan: WorkoutPlan) throws {
        try queue.sync {
            var plans = try readUnlocked()
            if let idx = plans.firstIndex(where: { $0.id == plan.id }) {
                plans[idx] = plan
            } else {
                plans.insert(plan, at: 0)
            }
            try writeUnlocked(plans)
        }
    }

    public func delete(id: UUID) throws {
        try queue.sync {
            var plans = try readUnlocked()
            plans.removeAll { $0.id == id }
            try writeUnlocked(plans)
        }
    }

    public func replaceAll(_ plans: [WorkoutPlan]) throws {
        try queue.sync {
            try writeUnlocked(plans)
        }
    }

    private func readUnlocked() throws -> [WorkoutPlan] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try decoder.decode([WorkoutPlan].self, from: data)
    }

    private func writeUnlocked(_ plans: [WorkoutPlan]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try encoder.encode(plans)
        try data.write(to: fileURL, options: [.atomic])
    }
}

public final class JSONWorkoutHistoryStore: WorkoutHistoryStoring, @unchecked Sendable {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.seekmi.jimmy.historyStore")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("JimmyData", isDirectory: true)
        self.fileURL = baseDir.appendingPathComponent("history.json")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func loadSessions() throws -> [WorkoutSessionSummary] {
        try queue.sync {
            try readUnlocked().sorted { $0.startedAt > $1.startedAt }
        }
    }

    public func append(_ session: WorkoutSessionSummary) throws {
        try queue.sync {
            var sessions = try readUnlocked()
            sessions.removeAll { $0.id == session.id }
            sessions.insert(session, at: 0)
            try writeUnlocked(sessions)
        }
    }

    public func delete(id: UUID) throws {
        try queue.sync {
            var sessions = try readUnlocked()
            sessions.removeAll { $0.id == id }
            try writeUnlocked(sessions)
        }
    }

    private func readUnlocked() throws -> [WorkoutSessionSummary] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data = try Data(contentsOf: fileURL)
        return try decoder.decode([WorkoutSessionSummary].self, from: data)
    }

    private func writeUnlocked(_ sessions: [WorkoutSessionSummary]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try encoder.encode(sessions)
        try data.write(to: fileURL, options: [.atomic])
    }
}

public final class JSONGestureCalibrationStore: GestureCalibrationStoring, @unchecked Sendable {
    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.seekmi.jimmy.calibrationStore")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(directory: URL? = nil) {
        let baseDir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("JimmyData", isDirectory: true)
        self.fileURL = baseDir.appendingPathComponent("calibration.json")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public func loadProfile() throws -> GestureCalibrationProfile? {
        try queue.sync {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                return nil
            }
            let data = try Data(contentsOf: fileURL)
            return try decoder.decode(GestureCalibrationProfile.self, from: data)
        }
    }

    public func save(_ profile: GestureCalibrationProfile) throws {
        try queue.sync {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try encoder.encode(profile)
            try data.write(to: fileURL, options: [.atomic])
        }
    }

    public func clear() throws {
        try queue.sync {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
            }
        }
    }
}
