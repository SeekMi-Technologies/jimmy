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
                .activityBackgroundTint(.black.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.exerciseName)
                            .font(.headline)
                            .lineLimit(1)
                        Text("\(context.state.setBadge) · \(context.state.phase.displayTitle)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveTimerText(state: context.state)
                        .font(.title3.monospacedDigit().bold())
                        .foregroundStyle(accentColor(for: context.state.phase))
                        .multilineTextAlignment(.trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        if let reason = context.state.pauseReason {
                            Label(reason.displayTitle, systemImage: "pause.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        } else if context.state.phase == .ready {
                            Label("Double-Nod to Start · Shake to Skip", systemImage: "airpods.gen4")
                                .font(.caption2)
                                .foregroundStyle(.green)
                        } else if context.state.phase == .active {
                            Label("Double-Nod when done", systemImage: "airpods.gen4")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Jimmy")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if context.state.phase == .rest || context.state.phase == .ready {
                            Button(intent: AddRestTimeIntent(minutes: 1)) {
                                Text("+1m")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.white.opacity(0.18))
                                    .foregroundStyle(.white)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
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
                LiveTimerText(state: context.state)
                    .font(.caption2.monospacedDigit().bold())
                    .frame(maxWidth: 52, alignment: .trailing)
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
                        .lineLimit(1)
                    Text(state.setBadge)
                        .font(.caption2.monospacedDigit().bold())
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

            LiveTimerText(state: state)
                .font(.title3.monospacedDigit().bold())
                .foregroundStyle(timerColor)
                .multilineTextAlignment(.trailing)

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
            return "Paused · \(reason.displayTitle)"
        }
        switch state.phase {
        case .ready:
            return "Ready · Double-Nod to start"
        case .active:
            return state.targetBadge.isEmpty ? "Active · Double-Nod when done" : "Active · \(state.targetBadge)"
        case .rest:
            return "Rest"
        default:
            return state.phase.displayTitle
        }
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

/// Renders native SpringBoard-driven live timers (60fps smooth, zero polling lag)
/// for rest/timed countdowns and extra-rest count-ups.
private struct LiveTimerText: View {
    let state: JimmyActivityAttributes.ContentState

    var body: some View {
        if state.phase == .ready, let start = state.timerStartDate, let end = state.timerEndDate, end > start {
            Text("+\(Text(timerInterval: start...end, countsDown: false))")
        } else if let start = state.timerStartDate, let end = state.timerEndDate, end > start {
            Text(timerInterval: start...end, countsDown: true)
        } else {
            Text(state.timerDisplay)
        }
    }
}
