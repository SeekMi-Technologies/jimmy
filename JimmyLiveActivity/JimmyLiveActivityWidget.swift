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
                        Text("\(context.state.setBadge) · \(phaseLabel(for: context.state))")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accentColor(for: context.state))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        NativeLiveClockText(state: context.state)
                            .font(.system(.title2, design: .rounded).monospacedDigit().bold())
                            .foregroundStyle(accentColor(for: context.state))
                            .multilineTextAlignment(.trailing)
                        if context.state.isExtraRest {
                            Text("EXTRA REST")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(.orange)
                        } else if context.state.phase == .active, !context.state.targetBadge.isEmpty {
                            Text(context.state.targetBadge)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        if context.state.isCountdown,
                           let start = context.state.timerStartDate,
                           let end = context.state.timerEndDate,
                           end > start {
                            ProgressView(timerInterval: start...end, countsDown: true) {
                                EmptyView()
                            } currentValueLabel: {
                                EmptyView()
                            }
                            .tint(accentColor(for: context.state))
                            .progressViewStyle(.linear)
                        }

                        HStack {
                            if let reason = context.state.pauseReason {
                                Label(reason.displayTitle, systemImage: "pause.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else if context.state.phase == .ready {
                                Label("Double-Nod to Start · Shake to Skip", systemImage: "airpods.gen4")
                                    .font(.caption2)
                                    .foregroundStyle(accentColor(for: context.state))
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
                                    .background(accentColor(for: context.state))
                                    .foregroundStyle(.black)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(accentColor(for: context.state))
                        .frame(width: 6, height: 6)
                    Text(context.state.setBadge)
                        .font(.system(.caption2, design: .rounded).monospacedDigit().bold())
                        .foregroundStyle(.white)
                }
            } compactTrailing: {
                NativeLiveClockText(state: context.state)
                    .font(.system(.caption2, design: .rounded).monospacedDigit().bold())
                    .foregroundStyle(accentColor(for: context.state))
                    .frame(minWidth: 36, maxWidth: 56, alignment: .trailing)
            } minimal: {
                Image(systemName: "figure.strengthtraining.traditional")
                    .foregroundStyle(accentColor(for: context.state))
            }
        }
    }

    private func phaseLabel(for state: JimmyActivityAttributes.ContentState) -> String {
        if state.isExtraRest { return "Extra Rest" }
        return state.phase.displayTitle
    }

    private func accentColor(for state: JimmyActivityAttributes.ContentState) -> Color {
        if state.isExtraRest { return .orange }
        switch state.phase {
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
        VStack(alignment: .leading, spacing: 10) {
            // Row 1: Full-width exercise title + single-line set capsule (no truncation/squishing)
            HStack(alignment: .center, spacing: 8) {
                Text(state.exerciseName)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 6)

                Text(state.setBadge)
                    .font(.system(.caption, design: .rounded).monospacedDigit().bold())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(.white.opacity(0.16), in: Capsule())
                    .foregroundStyle(.white)
            }

            // Row 2: Phase/gesture subtitle + large Apple-native clock + primary action button
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(phaseHeaderText)
                        .font(.system(.caption, design: .rounded).weight(.bold))
                        .foregroundStyle(timerColor)
                    Text(subtitleText)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                NativeLiveClockText(state: state)
                    .font(.system(.title, design: .rounded).monospacedDigit().bold())
                    .foregroundStyle(timerColor)
                    .multilineTextAlignment(.trailing)

                Button(intent: AdvanceWorkoutIntent()) {
                    Text(state.primaryActionLabel)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(timerColor, in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
            }

            // Row 3 (countdown phases only): Apple-native SpringBoard ProgressView
            if state.isCountdown,
               let start = state.timerStartDate,
               let end = state.timerEndDate,
               end > start {
                ProgressView(timerInterval: start...end, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(timerColor)
                .progressViewStyle(.linear)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    private var phaseHeaderText: String {
        if let reason = state.pauseReason {
            return "PAUSED · \(reason.displayTitle.uppercased())"
        }
        if state.isExtraRest {
            return "EXTRA REST"
        }
        switch state.phase {
        case .ready: return "READY"
        case .active: return "ACTIVE"
        case .rest: return "REST"
        case .paused: return "PAUSED"
        case .completed: return "COMPLETE"
        case .idle: return "IDLE"
        }
    }

    private var subtitleText: String {
        if state.pauseReason != nil {
            return "Double-Nod to resume"
        }
        switch state.phase {
        case .ready:
            return "Double-Nod to start · Shake to skip"
        case .active:
            return state.targetBadge.isEmpty ? "Double-Nod when done" : "\(state.targetBadge) · Double-Nod when done"
        case .rest:
            return "Shake within 8s to undo"
        default:
            return state.phase.displayTitle
        }
    }

    private var timerColor: Color {
        if state.isExtraRest { return .orange }
        switch state.phase {
        case .active: return .green
        case .rest: return .cyan
        case .ready: return .yellow
        case .paused: return .orange
        case .completed, .idle: return .white
        }
    }
}

/// Standalone Apple-native SpringBoard timer (never wrapped in string interpolation)
/// so Dynamic Island & Lock Screen render 60fps rolling rounded monospaced digits natively.
private struct NativeLiveClockText: View {
    let state: JimmyActivityAttributes.ContentState

    var body: some View {
        if let start = state.timerStartDate, let end = state.timerEndDate, end > start {
            Text(timerInterval: start...end, countsDown: state.isCountdown, showsHours: false)
                .contentTransition(.numericText(countsDown: state.isCountdown))
        } else {
            Text(state.timerDisplay)
        }
    }
}
