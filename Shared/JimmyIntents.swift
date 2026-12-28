import AppIntents
import Foundation

@MainActor
public enum JimmyCommandRouter {
    public static var onCardAction: ((WorkoutAction, UUID) async -> Void)?
    public static var onAdvance: (() -> String)?
    public static var onAddRestSeconds: ((Int) -> String)?
    public static var onSkipExercise: (() -> String)?
}

/// Widget actions must never fall back to Siri's context-sensitive advance.
public struct WorkoutCardIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Workout Control"
    public static let isDiscoverable = false

    @Parameter(title: "Action") public var action: String
    @Parameter(title: "Version") public var version: String

    public init() {}

    public init(_ action: WorkoutAction, version: UUID) {
        self.action = action.rawValue
        self.version = version.uuidString
    }

    @MainActor
    public func perform() async throws -> some IntentResult {
        if let command = WorkoutAction(rawValue: action), let id = UUID(uuidString: version) {
            await JimmyCommandRouter.onCardAction?(command, id)
        }
        return .result()
    }
}

public struct AdvanceWorkoutIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Advance Workout"
    public static let description = IntentDescription("Start the current set, complete an active set, or resume from pause.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = JimmyCommandRouter.onAdvance?() ?? "Open Jimmy to start a workout."
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

public struct AddRestTimeIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Add Rest Time"
    public static let description = IntentDescription("Add extra rest minutes during rest or extra time.")

    @Parameter(title: "Minutes", default: 1)
    public var minutes: Int

    public init() {
        self.minutes = 1
    }

    public init(minutes: Int) {
        self.minutes = minutes
    }

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let seconds = max(1, minutes) * 60
        let reply = JimmyCommandRouter.onAddRestSeconds?(seconds) ?? "Not resting right now."
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

public struct SkipExerciseIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "Skip Exercise"
    public static let description = IntentDescription("Skip remaining sets of the current exercise.")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = JimmyCommandRouter.onSkipExercise?() ?? "No active workout."
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

public struct JimmyAppShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddRestTimeIntent(),
            phrases: [
                "Add rest in \(.applicationName)",
                "Add one minute in \(.applicationName)",
                "Rest longer in \(.applicationName)"
            ],
            shortTitle: "Add Rest",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: SkipExerciseIntent(),
            phrases: [
                "Skip exercise in \(.applicationName)",
                "Next exercise in \(.applicationName)"
            ],
            shortTitle: "Skip Exercise",
            systemImageName: "forward.end"
        )
        AppShortcut(
            intent: AdvanceWorkoutIntent(),
            phrases: [
                "Next set in \(.applicationName)",
                "Complete set in \(.applicationName)",
                "Start set in \(.applicationName)"
            ],
            shortTitle: "Advance Workout",
            systemImageName: "play.fill"
        )
    }
}
