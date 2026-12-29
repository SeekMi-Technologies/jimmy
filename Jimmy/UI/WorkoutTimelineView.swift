import SwiftUI
import UniformTypeIdentifiers

extension WorkoutTimeline: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
            .suggestedFileName { timeline in "jimmy_timeline_\(Int(timeline.startEpoch)).json" }
    }
}

struct WorkoutTimelineView: View {
    let name: String
    let timeline: WorkoutTimeline
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(name) {
                    LabeledContent("Started", value: timeline.startedAt.formatted(date: .abbreviated, time: .standard))
                    LabeledContent("Work", value: duration(total(.work)))
                    LabeledContent("Rest", value: duration(total(.rest) + total(.extraRest)))
                    if total(.extraRest) > 0 {
                        LabeledContent("Included extra rest", value: duration(total(.extraRest)))
                            .foregroundStyle(.secondary)
                    }
                    if total(.ready) > 0 {
                        LabeledContent("Ready", value: duration(total(.ready)))
                    }
                    if total(.paused) > 0 {
                        LabeledContent("Paused", value: duration(total(.paused)))
                    }
                }
                Section("Timeline") {
                    ForEach(timeline.entries.indices, id: \.self) { index in
                        row(timeline.entries[index])
                    }
                }
            }
            .navigationTitle("Workout Timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: timeline, preview: SharePreview("\(name) timeline")) {
                        Label("Export timeline JSON", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
    }

    private func total(_ kind: WorkoutTimeline.Kind) -> TimeInterval {
        timeline.entries.filter { $0.kind == kind }.reduce(0) { $0 + $1.duration }
    }

    private func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return seconds.formatted(.number.precision(.fractionLength(0...1))) + "s" }
        return Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }

    private func row(_ entry: WorkoutTimeline.Entry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(Duration.seconds(entry.startOffset).formatted(.time(pattern: .minuteSecond)))
                .foregroundStyle(.secondary)
                .font(.caption.monospacedDigit())
            VStack(alignment: .leading, spacing: 4) {
                Text(title(entry)).font(.subheadline.weight(.semibold))
                if entry.kind == .work {
                    Text("\(entry.step.setBadge) · Target \(entry.step.targetBadge)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if entry.outcome == .skipped {
                    Text("Skipped · \(entry.step.exerciseName) · \(entry.step.setBadge)").font(.caption)
                } else if entry.outcome == .stopped {
                    Text("Workout ended manually").font(.caption)
                }
            }
            Spacer()
            Text(duration(entry.duration)).font(.subheadline.monospacedDigit())
        }
        .padding(.vertical, 3)
    }

    private func title(_ entry: WorkoutTimeline.Entry) -> String {
        switch entry.kind {
        case .work: return entry.step.exerciseName
        case .rest: return "Rest"
        case .extraRest: return "Extra Rest"
        case .ready: return "Ready · " + entry.step.exerciseName
        case .paused: return "Paused"
        }
    }
}
