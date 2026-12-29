import SwiftUI

struct ActiveWorkoutView: View {
    @Bindable var coordinator: WorkoutCoordinator
    let onDismiss: () -> Void
    @State private var showEndConfirm = false
    @State private var editing: WorkoutStep?

    var body: some View {
        let state = coordinator.presentation
        let version = coordinator.version
        NavigationStack {
            VStack(spacing: 16) {
                if state.phase == .completed, let session = coordinator.history.first {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("Workout Complete").font(.system(size: 32, weight: .bold))
                            Text("\(session.completedSets) of \(session.totalSets) sets · \(Duration.seconds(session.durationSeconds).formatted(.time(pattern: .minuteSecond)))")
                                .foregroundStyle(.secondary)
                            SetResults(coordinator: coordinator, session: session)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button("Done") {
                        coordinator.stopWorkout()
                        onDismiss()
                    }.buttonStyle(PrimaryButton())
                } else if let action = state.phase.primaryAction {
                    Spacer(minLength: 0)
                    VStack(spacing: 16) {
                        Text(state.isExtraRest ? "EXTRA REST" : state.phase.displayTitle.uppercased())
                            .font(.subheadline.bold()).tracking(1).foregroundStyle(Color.pine)
                        Text(state.title).font(.system(size: 32, weight: .bold)).minimumScaleFactor(0.65)
                        Text(state.detail).font(.system(size: 18, weight: .medium)).foregroundStyle(.secondary)
                        WorkoutMetric(state: state)
                            .font(.system(size: 80, weight: .semibold).monospacedDigit())
                            .minimumScaleFactor(0.45).frame(maxWidth: 350)
                        if let reason = state.pauseReason {
                            Text(reason.displayTitle)
                        } else if coordinator.acceptsNod {
                            if let end = coordinator.shakeUntil {
                                TimelineView(.periodic(from: .now, by: 1)) { _ in
                                    Text(ProcessInfo.processInfo.systemUptime <= end
                                         ? "Nod to start · Shake for 30s more" : "Nod to start")
                                }
                            } else {
                                Text("Nod to start")
                            }
                        }
                        if case .unavailable(let reason) = coordinator.workoutSessionStatus {
                            Text(reason).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.center)
                    Spacer(minLength: 0)
                    if let step = coordinator.lastCompletedStep, let log = coordinator.setLogs[step.id],
                       state.phase == .rest || state.phase == .ready {
                        Button {
                            editing = step
                        } label: {
                            HStack {
                                Text(log.label.isEmpty ? "Last set · \(step.exerciseName)" : "Last set · \(log.label)")
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("Edit")
                            }.frame(minHeight: 48).contentShape(Rectangle())
                        }.accessibilityIdentifier("Edit last set")
                    }
                    Button(action == .complete && state.targetReps != nil ? "Done · " + state.targetBadge : action.title) {
                        coordinator.perform(action, expectedVersion: version)
                    }
                    .buttonStyle(PrimaryButton())
                    .accessibilityIdentifier(action.title)
                    .id(version)
                    HStack(spacing: 24) {
                        if state.canAddRest {
                            Button { coordinator.perform(.addMinute, expectedVersion: version) } label: {
                                Text("+1 min").frame(minWidth: 48, minHeight: 48)
                            }
                        }
                        if coordinator.snapshot.canUndoCompletion {
                            Button { coordinator.perform(.undo, expectedVersion: version) } label: {
                                Text("Undo").frame(minWidth: 48, minHeight: 48)
                            }
                        }
                        if state.phase.canSkipSet {
                            Button { coordinator.perform(.skipSet, expectedVersion: version) } label: {
                                Text("Skip Set").frame(minWidth: 48, minHeight: 48)
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.paper)
            .navigationTitle(coordinator.activePlanName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if state.phase.primaryAction != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("End") {
                            // Freeze a timed set before offering a choice about Health.
                            coordinator.handlePause(reason: .manual)
                            showEndConfirm = coordinator.snapshot.phase == .paused
                        }
                    }
                    if state.phase != .paused {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Pause") { coordinator.handlePause(reason: .manual) }
                        }
                    }
                }
            }
            .confirmationDialog("End Workout?", isPresented: $showEndConfirm, titleVisibility: .visible) {
                Button("Save Workout to Health") {
                    coordinator.stopWorkout()
                    onDismiss()
                }
                Button("Keep Local Only") {
                    coordinator.stopWorkout(syncHealth: false)
                    onDismiss()
                }
                Button("Stay Paused", role: .cancel) {}
            }
            .sheet(item: $editing) { step in
                SetEditor(step: step, log: coordinator.setLogs[step.id]) { log in
                    coordinator.correctSet(log, step: step)
                }
            }
        }
        .tint(.pine)
    }
}

extension SetLog {
    static func parseWeight(_ text: String) -> Double? {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return 0 }
        if input.first == "+" { input.removeFirst() }
        var normalized = ""
        for character in input {
            if character == "." || character == "," || character == "٫" {
                normalized.append(".")
            } else if let digit = character.wholeNumberValue, (0...9).contains(digit) {
                normalized.append(String(digit))
            } else {
                return nil
            }
        }
        guard let value = Double(normalized), value.isFinite else { return nil }
        return value
    }
}

struct SetEditor: View {
    let step: WorkoutStep
    let onSave: (SetLog) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var reps: Int
    @State private var weight: String

    init(step: WorkoutStep, log: SetLog?, onSave: @escaping (SetLog) -> Void) {
        self.step = step
        self.onSave = onSave
        _reps = State(initialValue: log?.reps ?? 0)
        _weight = State(initialValue: (log?.loadKg ?? 0).formatted(.number.grouping(.never)))
    }

    private var load: Double? {
        SetLog.parseWeight(weight)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("\(step.setBadge) · Target \(step.targetBadge)") {
                    if step.kind == .reps {
                        Stepper("\(reps) reps", value: $reps, in: 0...999)
                    }
                    LabeledContent("Weight (kg)") {
                        TextField("Bodyweight", text: $weight)
                            .multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                    }
                }
            }
            .navigationTitle(step.exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let load else { return }
                        var log = SetLog(step: step)
                        log.loadKg = load
                        if step.kind == .reps { log.reps = reps }
                        onSave(log)
                        dismiss()
                    }.disabled(load == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
