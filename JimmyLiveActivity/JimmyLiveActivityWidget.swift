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
            WorkoutBanner(state: context.state)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .activityBackgroundTint(.black.opacity(0.9))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    WorkoutBanner(state: state)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Image(systemName: state.symbol)
                    if state.phase != .completed {
                        Text(state.shortSet ?? state.setBadge)
                    }
                }
                .font(.caption.bold())
                .foregroundStyle(state.color)
            } compactTrailing: {
                WorkoutMetric(state: state)
                    .font(.system(.caption, design: .rounded).monospacedDigit().bold())
                    .frame(width: 54, alignment: .trailing)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(state.color)
            } minimal: {
                Image(systemName: state.symbol).foregroundStyle(state.color)
            }
        }
    }
}

private struct WorkoutBanner: View {
    let state: JimmyActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(state.title)
                .font(.headline)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .fixedSize(horizontal: false, vertical: true)
            if let action = state.phase.primaryAction {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.phase.displayTitle.uppercased())
                            .foregroundStyle(state.color)
                            .font(.caption.bold())
                        Text(state.detail)
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    WorkoutMetric(state: state)
                        .font(.system(.title, design: .rounded).bold().monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 116, alignment: .trailing)
                }
                WorkoutProgress(state: state)
                if let version = state.version {
                    HStack(spacing: 10) {
                        if state.canAddRest {
                            Button(intent: WorkoutCardIntent(.addMinute, version: version)) {
                                Text(WorkoutAction.addMinute.title)
                                    .frame(minWidth: 64)
                            }
                            .buttonStyle(.bordered)
                        }
                        Button(intent: WorkoutCardIntent(action, version: version)) {
                            Text(action == .complete && state.targetReps != nil ? "Done · " + state.targetBadge : action.title)
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(state.color)
                    }
                    .font(.subheadline.bold())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

private extension JimmyActivityAttributes.ContentState {
    var symbol: String {
        switch phase {
        case .active: "figure.strengthtraining.traditional"
        case .rest: "timer"
        case .ready: "play.fill"
        case .paused: "pause.fill"
        case .completed: "checkmark"
        case .idle: "circle"
        }
    }
}
