import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct JimmyLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        JimmyLiveActivityWidget()
    }
}

struct JimmyLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: JimmyActivityAttributes.self) { context in
            LockScreenBannerView(state: context.state)
                .activityBackgroundTint(.black.opacity(0.85))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.exerciseName)
                            .font(.headline)
                            .lineLimit(1)
                        Text("第 \(context.state.setBadge) 组 · \(context.state.phase.displayTitle)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.timerDisplay)
                        .font(.title2.monospacedDigit().bold())
                        .foregroundStyle(accentColor(for: context.state.phase))
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        if let reason = context.state.pauseReason {
                            Label(reason.displayTitle, systemImage: "pause.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if context.state.isResponseWindowOpen {
                            Label("点头开始 / 摇头跳过", systemImage: "airpods.gen4")
                                .font(.caption)
                                .foregroundStyle(.green)
                        } else {
                            Text("Jimmy 后台运行中")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(intent: AdvanceWorkoutIntent()) {
                            Text(context.state.primaryActionLabel)
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(accentColor(for: context.state.phase))
                                .foregroundStyle(.black)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            } compactLeading: {
                Text(context.state.setBadge)
                    .font(.caption2.monospacedDigit().bold())
                    .foregroundStyle(accentColor(for: context.state.phase))
            } compactTrailing: {
                Text(context.state.timerDisplay)
                    .font(.caption2.monospacedDigit().bold())
            } minimal: {
                Image(systemName: "figure.strengthtraining.traditional")
                    .foregroundStyle(accentColor(for: context.state.phase))
            }
        }
    }

    private func accentColor(for phase: WorkoutPhase) -> Color {
        switch phase {
        case .active: return .green
        case .rest: return .cyan
        case .ready: return .yellow
        case .paused: return .orange
        case .completed, .idle: return .white
        }
    }
}

private struct LockScreenBannerView: View {
    let state: JimmyActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(state.exerciseName)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(state.setBadge)
                        .font(.caption.monospacedDigit().bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.18))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                }
                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }

            Spacer()

            Text(state.timerDisplay)
                .font(.title2.monospacedDigit().bold())
                .foregroundStyle(timerColor)

            Button(intent: AdvanceWorkoutIntent()) {
                Text(state.primaryActionLabel)
                    .font(.caption.bold())
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(timerColor)
                    .foregroundStyle(.black)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var subtitleText: String {
        if let reason = state.pauseReason {
            return "已暂停 · \(reason.displayTitle)"
        }
        if state.isResponseWindowOpen {
            return "\(state.phase.displayTitle) · 点头确认 / 摇头跳过"
        }
        return state.phase.displayTitle
    }

    private var timerColor: Color {
        switch state.phase {
        case .active: return .green
        case .rest: return .cyan
        case .ready: return .yellow
        case .paused: return .orange
        case .completed, .idle: return .white
        }
    }
}
