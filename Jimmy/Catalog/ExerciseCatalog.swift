import Foundation

public protocol ExerciseCatalogProviding: Sendable {
    var allExercises: [ExerciseTemplate] { get }
    var groups: [String] { get }
    func search(query: String, group: String?) -> [ExerciseTemplate]
    func template(byID id: String) -> ExerciseTemplate?
}

public final class BundledExerciseCatalog: ExerciseCatalogProviding, @unchecked Sendable {
    public let allExercises: [ExerciseTemplate]
    public let groups: [String]

    public static let preferredGroupOrder: [String] = [
        "Upper Pull",
        "Upper Push",
        "Lower Body",
        "Core",
        "Cardio",
        "Mobility",
        "Full Body"
    ]

    public init(bundle: Bundle = .main, resourceName: String = "exercises") {
        let loaded = Self.loadFromBundle(bundle: bundle, resourceName: resourceName)
        self.allExercises = loaded
        let present = Set(loaded.map(\.group))
        self.groups = Self.preferredGroupOrder.filter { present.contains($0) }
            + present.subtracting(Self.preferredGroupOrder).sorted()
    }

    public init(exercises: [ExerciseTemplate]) {
        self.allExercises = exercises
        let present = Set(exercises.map(\.group))
        self.groups = Self.preferredGroupOrder.filter { present.contains($0) }
            + present.subtracting(Self.preferredGroupOrder).sorted()
    }

    public func search(query: String, group: String? = nil) -> [ExerciseTemplate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)

        return allExercises.filter { item in
            if let group, !group.isEmpty, item.group != group {
                return false
            }
            guard !tokens.isEmpty else { return true }
            let haystack = "\(item.name) \(item.group) \(item.equipment) \(item.imuLabel)".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    public func template(byID id: String) -> ExerciseTemplate? {
        allExercises.first { $0.id == id }
    }

    public static func normalizeIMULabel(_ raw: String) -> String {
        let lowered = raw.lowercased()
        var result = ""
        var prevUnderscore = false
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                prevUnderscore = false
            } else if !prevUnderscore && !result.isEmpty {
                result.append("_")
                prevUnderscore = true
            }
        }
        while result.last == "_" {
            result.removeLast()
        }
        return result.isEmpty ? "custom_exercise" : result
    }

    private static func loadFromBundle(bundle: Bundle, resourceName: String) -> [ExerciseTemplate] {
        let candidateURLs: [URL?] = [
            bundle.url(forResource: resourceName, withExtension: "json"),
            bundle.url(forResource: resourceName, withExtension: "json", subdirectory: "Resources")
        ]
        for case let url? in candidateURLs {
            if let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode([ExerciseTemplate].self, from: data),
               !decoded.isEmpty {
                return decoded
            }
        }
        return fallbackTemplates
    }

    private static let fallbackTemplates: [ExerciseTemplate] = [
        ExerciseTemplate(
            id: "jimmy_weighted_pull_up",
            name: "Weighted Pull-Up",
            imuLabel: "weighted_pull_up",
            group: "Upper Pull",
            equipment: "weighted",
            defaultKind: .reps,
            defaultTarget: 6,
            defaultRestSeconds: 120,
            symbolName: "figure.strengthtraining.traditional",
            supportsLoad: true
        ),
        ExerciseTemplate(
            id: "jimmy_pull_up",
            name: "Pull-Up (Bodyweight)",
            imuLabel: "pull_up",
            group: "Upper Pull",
            equipment: "body only",
            defaultKind: .reps,
            defaultTarget: 8,
            defaultRestSeconds: 90,
            symbolName: "figure.strengthtraining.traditional",
            supportsLoad: true
        ),
        ExerciseTemplate(
            id: "jimmy_push_up",
            name: "Push-Up",
            imuLabel: "push_up",
            group: "Upper Push",
            equipment: "body only",
            defaultKind: .reps,
            defaultTarget: 15,
            defaultRestSeconds: 60,
            symbolName: "figure.strengthtraining.functional",
            supportsLoad: true
        ),
        ExerciseTemplate(
            id: "jimmy_bodyweight_squat",
            name: "Bodyweight Squat",
            imuLabel: "squat",
            group: "Lower Body",
            equipment: "body only",
            defaultKind: .reps,
            defaultTarget: 15,
            defaultRestSeconds: 75,
            symbolName: "figure.strengthtraining.functional",
            supportsLoad: true
        ),
        ExerciseTemplate(
            id: "jimmy_jump_rope_single",
            name: "Jump Rope (Single-Under)",
            imuLabel: "jump_rope_single",
            group: "Cardio",
            equipment: "other",
            defaultKind: .timed,
            defaultTarget: 90,
            defaultRestSeconds: 60,
            symbolName: "figure.jumprope",
            supportsLoad: false
        )
    ]
}
