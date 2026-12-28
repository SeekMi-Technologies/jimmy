import AppIntents
import Foundation

@MainActor
public enum JimmyCommandRouter {
    public static var onAdvance: (() -> String)?
    public static var onAddRestSeconds: ((Int) -> String)?
    public static var onSkipExercise: (() -> String)?
}

public struct AdvanceWorkoutIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "推进训练状态"
    public static let description = IntentDescription("开始当前组、完成本组，或从暂停状态恢复。")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = JimmyCommandRouter.onAdvance?() ?? "请先打开 Jimmy 开始训练"
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

public struct AddRestTimeIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "多歇一分钟"
    public static let description = IntentDescription("为当前组间歇或超休增加休息时间。")

    @Parameter(title: "分钟数", default: 1)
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
        let reply = JimmyCommandRouter.onAddRestSeconds?(seconds) ?? "当前不在休息阶段"
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

public struct SkipExerciseIntent: LiveActivityIntent {
    public static let title: LocalizedStringResource = "跳过当前动作"
    public static let description = IntentDescription("跳过当前动作的剩余组数，进入下一个动作。")

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let reply = JimmyCommandRouter.onSkipExercise?() ?? "当前没有进行中的训练"
        return .result(dialog: IntentDialog(stringLiteral: reply))
    }
}

public struct JimmyAppShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddRestTimeIntent(),
            phrases: [
                "用 \(.applicationName) 多歇一分钟",
                "\(.applicationName) 多歇一分钟",
                "Add rest in \(.applicationName)"
            ],
            shortTitle: "多歇一分钟",
            systemImageName: "timer"
        )
        AppShortcut(
            intent: SkipExerciseIntent(),
            phrases: [
                "用 \(.applicationName) 跳过当前动作",
                "\(.applicationName) 跳过",
                "Skip exercise in \(.applicationName)"
            ],
            shortTitle: "跳过动作",
            systemImageName: "forward.end"
        )
        AppShortcut(
            intent: AdvanceWorkoutIntent(),
            phrases: [
                "用 \(.applicationName) 推进状态",
                "\(.applicationName) 下一步",
                "Next set in \(.applicationName)"
            ],
            shortTitle: "推进训练",
            systemImageName: "play.fill"
        )
    }
}
