import SwiftUI

struct TrainingCalendar: View {
    @Binding var day: Date
    @Binding var expanded: Bool
    let history: [WorkoutSessionSummary]
    let scheduled: [Date]
    @Environment(\.calendar) private var calendar

    private var days: [Date] {
        guard let interval = calendar.dateInterval(of: expanded ? .month : .weekOfYear, for: day),
              let start = calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start else { return [] }
        let count = calendar.dateComponents([.day], from: start, to: interval.end).day ?? 7
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private func move(_ offset: Int) {
        day = calendar.date(byAdding: expanded ? .month : .weekOfYear, value: offset, to: day) ?? day
    }

    var body: some View {
        let trainingDays = Set(history.filter(\.isTraining).map { calendar.startOfDay(for: $0.startedAt) })
        let planDays = Set(scheduled.map { calendar.startOfDay(for: $0) })
        let dates = days
        VStack(spacing: 8) {
            HStack {
                Button { move(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 44)
                }.accessibilityLabel(expanded ? "Previous month" : "Previous week")
                Spacer()
                Button { expanded.toggle() } label: {
                    HStack(spacing: 8) {
                        Text(day.formatted(.dateTime.month(.wide).year())).font(.headline)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                    }.frame(minHeight: 44)
                }.accessibilityIdentifier("Calendar")
                Spacer()
                Button { move(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 44)
                }.accessibilityLabel(expanded ? "Next month" : "Next week")
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 44), spacing: 0), count: 7), spacing: 0) {
                ForEach(dates.prefix(7), id: \.self) { date in
                    Text(date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                ForEach(dates, id: \.self) { date in
                    if !expanded || calendar.isDate(date, equalTo: day, toGranularity: .month) {
                        let selected = calendar.isDate(date, inSameDayAs: day)
                        let trained = trainingDays.contains(date)
                        Button { day = date } label: {
                            Text(date.formatted(.dateTime.day()))
                                .font(.body.monospacedDigit().weight(selected ? .bold : .regular))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .overlay(alignment: .bottom) {
                                    if trained || planDays.contains(date) {
                                        Circle().strokeBorder(lineWidth: trained ? 3 : 1)
                                            .frame(width: 6, height: 6).padding(.bottom, 3)
                                    }
                                }
                                .background(selected ? Color.pine : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .foregroundStyle(selected ? Color.white : Color.primary)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                        .accessibilityValue(trained ? "Trained" : planDays.contains(date) ? "Planned" : "")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    } else {
                        Color.clear.frame(height: 44)
                    }
                }
            }
            if expanded {
                let count = trainingDays.filter { calendar.isDate($0, equalTo: day, toGranularity: .month) }.count
                Text("\(count) training days this month").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

struct WorkoutHistoryView: View {
    let coordinator: WorkoutCoordinator
    let sessions: [WorkoutSessionSummary]
    let repeatPlan: (WorkoutPlan) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let count = sessions.count
            Text("\(count) \(count == 1 ? "session" : "sessions") · \(sessions.reduce(0) { $0 + $1.completedSets }) sets completed")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(sessions) { session in
                HistoryRowView(coordinator: coordinator, session: session, repeatPlan: repeatPlan)
            }
        }
    }
}

private struct HistoryRowView: View {
    let coordinator: WorkoutCoordinator
    let session: WorkoutSessionSummary
    let repeatPlan: (WorkoutPlan) -> Void
    @State private var expanded = false
    @State private var showTimeline = false
    @State private var confirmDelete = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button { expanded.toggle() } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(session.planName).font(.headline)
                        Text("\(session.startedAt.formatted(date: .omitted, time: .shortened)) · \(session.completedSets)/\(session.totalSets) sets · \(clock(session.durationSeconds))")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .frame(minHeight: 48).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("Session")
            if expanded {
                SetResults(coordinator: coordinator, session: session)
                health
                HStack {
                    if let plan = session.repeatPlan {
                        Button("Repeat Today") { repeatPlan(plan) }.frame(minHeight: 44)
                    }
                    Spacer()
                    Menu {
                        if session.timeline != nil {
                            Button("Timeline") { showTimeline = true }
                        }
                        if let csv = coordinator.resolveIMUFileURL(fileName: session.csvFileName) {
                            ShareLink("Export CSV", item: csv)
                        }
                        if let json = coordinator.resolveIMUFileURL(fileName: session.jsonlFileName) {
                            ShareLink("Export JSONL", item: json)
                        }
                        Button("Delete Local Record", role: .destructive) { confirmDelete = true }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }.accessibilityLabel("Session options")
                }
            }
        }
        .sheet(isPresented: $showTimeline) {
            if let timeline = session.timeline { WorkoutTimelineView(name: session.planName, timeline: timeline) }
        }
        .confirmationDialog("Delete local record?", isPresented: $confirmDelete) {
            Button("Delete Local Record", role: .destructive) { coordinator.deleteHistorySession(id: session.id) }
        }
    }

    private func clock(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
    }

    @ViewBuilder private var health: some View {
        HStack {
            switch session.healthStatus {
            case .pending: Text("Checking Apple Health…")
            case .verified, .unverified, .saved:
                Text(session.healthStatus == .verified ? "Health · Verified" : "Health · Unverified")
                Spacer()
                Button("Check") { coordinator.saveToHealth(session.id, verifyOnly: true) }
            case .missing:
                Text("Absent from Health")
                Spacer()
                Button("Save again") { coordinator.saveToHealth(session.id) }
            case .failed, .unavailable:
                Text(session.healthStatus == .failed ? "Health save failed" : "Allow Workouts in Health")
                Spacer()
                Button("Retry") { coordinator.saveToHealth(session.id) }
            case nil, .localOnly:
                Text("Local only")
                if session.timeline?.hasWork == true {
                    Spacer()
                    Button("Save to Health") { coordinator.saveToHealth(session.id) }
                }
            }
        }
        .font(.subheadline).frame(minHeight: 44)
    }
}

struct SetResults: View {
    let coordinator: WorkoutCoordinator
    let session: WorkoutSessionSummary
    @State private var editing: WorkoutStep?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.plannedSteps == nil {
                Text(session.exercises.joined(separator: " · ")).foregroundStyle(.secondary)
            }
            ForEach(session.results) { result in
                if result.step.setIndex == 1 || session.plannedSteps == nil {
                    Text(result.step.exerciseName).font(.headline).padding(.top, 8)
                }
                HStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Set \(result.step.setIndex) · Target \(result.step.targetBadge)").font(.subheadline)
                        Text(result.timing).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if result.canEdit {
                        Button(result.label) { editing = result.step }
                            .frame(minWidth: 44, minHeight: 48)
                            .accessibilityIdentifier("Correct set \(result.step.setIndex)")
                    } else {
                        Text(result.label).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
            }
        }
        .sheet(item: $editing) { step in
            SetEditor(step: step, log: session.setLogs?[step.id]) { log in
                coordinator.correctSet(log, step: step, sessionID: session.id)
            }
        }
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
