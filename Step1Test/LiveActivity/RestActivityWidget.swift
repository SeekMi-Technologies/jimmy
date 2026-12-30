import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct RestActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            RestCard(state: context.state, isStale: context.isStale)
                .padding(16)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    RestCard(state: context.state, isStale: context.isStale)
                }
            } compactLeading: {
                Text("\(context.state.setsDone)")
            } compactTrailing: {
                if let end = context.state.restEnd {
                    countdown(to: end).monospacedDigit().frame(width: 44)
                }
            } minimal: {
                Text("\(context.state.setsDone)")
            }
        }
    }
}

/// Text(end, style: .timer) shows "<1 minute" on the Lock Screen, so use an interval.
private func countdown(to end: Date) -> Text {
    Text(timerInterval: end.addingTimeInterval(-3600)...end, countsDown: true)
}

private struct RestCard: View {
    let state: RestActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Sets done: \(state.setsDone)").font(.headline)
                if let end = state.restEnd {
                    // Tests whether iOS redraws at staleDate by itself. The Simulator did not.
                    Text(isStale ? "Rest over" : "Rest").font(.subheadline)
                    countdown(to: end).font(.title.monospacedDigit())
                    Text("Over by \(Text(timerInterval: end...end.addingTimeInterval(3600), countsDown: false))")
                        .font(.subheadline.monospacedDigit())
                }
            }
            Spacer()
            switch state.sound {
            case .notification: Button("Done", intent: DoneIntent(setID: state.nextSetID))
            case .appAudio: Button("Done", intent: DoneWithAudioIntent(setID: state.nextSetID))
            }
        }
        .buttonStyle(.borderedProminent)
    }
}
