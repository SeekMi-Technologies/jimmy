import SwiftUI

struct WorkoutHistoryView: View {
    @Bindable var coordinator: WorkoutCoordinator
    let onOpenDebug: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                if coordinator.history.isEmpty {
                    ContentUnavailableView {
                        Label("No Workouts Yet", systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text("Your saved workouts will appear here.")
                    }
                } else {
                    List {
                        ForEach(coordinator.history) { session in
                            HistoryRowView(
                                session: session,
                                csvURL: coordinator.resolveIMUFileURL(fileName: session.csvFileName),
                                jsonlURL: coordinator.resolveIMUFileURL(fileName: session.jsonlFileName),
                                retryHealthSave: { coordinator.saveToHealth(session.id) }
                            )
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                coordinator.deleteHistorySession(id: coordinator.history[idx].id)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("History")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenDebug) {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Debug Settings")
                }
            }
        }
    }
}

private struct HistoryRowView: View {
    let session: WorkoutSessionSummary
    let csvURL: URL?
    let jsonlURL: URL?
    let retryHealthSave: () -> Void
    @State private var showTimeline = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(session.planName)
                    .font(.headline)
                Spacer()
                Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Text("\(session.completedSets)/\(session.totalSets) sets · \(formatDuration(session.durationSeconds))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)

            if !session.exercises.isEmpty {
                Text(session.exercises.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            if let timeline = session.timeline {
                Button {
                    showTimeline = true
                } label: {
                    Label("Timeline", systemImage: "list.bullet.rectangle")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderless)
                .sheet(isPresented: $showTimeline) {
                    WorkoutTimelineView(name: session.planName, timeline: timeline)
                }
            }

            if let status = session.healthStatus {
                HStack {
                    switch status {
                    case .pending: Text("Saving to Apple Health…")
                    case .saved: Label("Saved to Apple Health", systemImage: "checkmark.circle")
                    case .failed, .unavailable:
                        Text(status == .failed ? "Apple Health save failed" : "Allow Workouts in Health to save")
                        Button("Retry", action: retryHealthSave).buttonStyle(.bordered)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if csvURL != nil || jsonlURL != nil {
                HStack(spacing: 10) {
                    if let csvURL {
                        ShareLink(item: csvURL) {
                            Label("Export CSV", systemImage: "square.and.arrow.up")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                    }
                    if let jsonlURL {
                        ShareLink(item: jsonlURL) {
                            Label("Export JSONL", systemImage: "doc.text")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }

    private func formatDuration(_ seconds: Int) -> String {
        let mins = seconds / 60
        let secs = seconds % 60
        if mins == 0 { return "\(secs)s" }
        return "\(mins)m \(secs)s"
    }
}

struct DebugSheetView: View {
    @Bindable var coordinator: WorkoutCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Audio & Ducking") {
                    LabeledContent("Keep-Alive", value: coordinator.audioEngine.isKeepAliveRunning ? "Running" : "Stopped")
                    LabeledContent("Route", value: coordinator.audioEngine.currentRouteDescription)
                    Picker("Duck Release", selection: $coordinator.duckReleaseMode) {
                        ForEach(DuckReleaseMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    Button("Test Voice Cue (Ducking)") {
                        coordinator.testDuckingAnnouncement()
                    }
                }

                Section("AirPods IMU & Simulator Mock") {
                    LabeledContent("Streaming", value: coordinator.motionEngine.isStreaming ? "Active" : "Inactive")
                    LabeledContent("Measured Rate", value: String(format: "%.1f Hz", coordinator.motionEngine.measuredHz))
                    LabeledContent("IMU Samples", value: "\(coordinator.recordedSampleCount)")

                    HStack(spacing: 8) {
                        ForEach(MockGestureScript.allCases, id: \.self) { script in
                            Button(script.rawValue) {
                                coordinator.runMockGesture(script)
                            }
                            .font(.caption.bold())
                            .buttonStyle(.bordered)
                            .disabled(coordinator.motionEngine.isStreaming)
                        }
                    }
                }

                Section("Event Log") {
                    if coordinator.eventLogs.isEmpty {
                        Text("No events yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ShareLink(item: coordinator.eventLogs.reversed().joined(separator: "\n")) {
                            Label("Share Event Log", systemImage: "square.and.arrow.up")
                        }
                        ForEach(coordinator.eventLogs.prefix(30), id: \.self) { line in
                            Text(line)
                                .font(.system(.caption2, design: .monospaced))
                        }
                    }
                }
            }
            .navigationTitle("Debug & Hardware")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
