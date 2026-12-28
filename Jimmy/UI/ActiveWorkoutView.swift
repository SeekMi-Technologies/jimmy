import SwiftUI

struct ActiveWorkoutView: View {
    @Bindable var coordinator: WorkoutCoordinator
    let onDismiss: () -> Void

    @State private var showEndConfirm = false
    @State private var showDebugSheet = false

    private var snap: WorkoutStateSnapshot { coordinator.snapshot }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                topStatusBar

                Spacer()

                centerDisplay

                gestureHintPill

                Spacer()

                bottomControls
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("End") {
                        if snap.phase == .completed || snap.phase == .idle {
                            coordinator.stopWorkout(saveHistory: true)
                            onDismiss()
                        } else {
                            showEndConfirm = true
                        }
                    }
                    .foregroundStyle(.red)
                }
                ToolbarItem(placement: .principal) {
                    Text(coordinator.activePlanName.isEmpty ? "Workout" : coordinator.activePlanName)
                        .font(.subheadline.bold())
                        .lineLimit(1)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showDebugSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Debug")
                }
            }
            .confirmationDialog(
                "End Workout?",
                isPresented: $showEndConfirm,
                titleVisibility: .visible
            ) {
                Button("End & Save IMU Data", role: .destructive) {
                    coordinator.stopWorkout(saveHistory: true)
                    onDismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showDebugSheet) {
                DebugSheetView(coordinator: coordinator)
            }
        }
    }

    private var topStatusBar: some View {
        HStack {
            Text(snap.phase.displayTitle.uppercased())
                .font(.caption.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(phaseColor.opacity(0.18))
                .foregroundStyle(phaseColor)
                .clipShape(Capsule())

            Spacer()

            HStack(spacing: 6) {
                Circle()
                    .fill(coordinator.motionEngine.isStreaming ? Color.green : Color.secondary.opacity(0.4))
                    .frame(width: 8, height: 8)
                Text(
                    coordinator.motionEngine.isStreaming
                        ? String(format: "AirPods %.0f Hz", coordinator.motionEngine.measuredHz)
                        : "No AirPods"
                )
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            if snap.totalSteps > 0 {
                Text("· \(min(snap.stepIndex + 1, snap.totalSteps))/\(snap.totalSteps)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var centerDisplay: some View {
        VStack(spacing: 14) {
            if let step = snap.currentStep, snap.phase != .completed {
                Image(systemName: step.symbolName)
                    .font(.system(size: 40))
                    .foregroundStyle(phaseColor)

                Text(step.exerciseName)
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)

                Text("\(step.setBadge) · \(step.targetBadge)")
                    .font(.title3)
                    .foregroundStyle(.secondary)

                timerBlock(for: step)
                    .padding(.top, 8)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.green)

                Text("Workout Complete")
                    .font(.largeTitle.bold())

                Text("\(coordinator.recordedSampleCount) IMU samples recorded")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func timerBlock(for step: WorkoutStep) -> some View {
        switch snap.phase {
        case .rest:
            VStack(spacing: 4) {
                Text(coordinator.formatClock(snap.remainingSeconds))
                    .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.cyan)
                Text("Rest Countdown")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .active:
            if step.kind == .timed {
                VStack(spacing: 4) {
                    Text(coordinator.formatClock(snap.remainingSeconds))
                        .font(.system(size: 64, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.green)
                    Text("Time Remaining")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 4) {
                    Text(step.targetBadge.isEmpty ? "Active" : step.targetBadge)
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(.green)
                    Text("Elapsed \(coordinator.formatClock(snap.elapsedSeconds))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        case .ready:
            if snap.extraRestSeconds > 0 {
                VStack(spacing: 4) {
                    Text("+\(coordinator.formatClock(snap.extraRestSeconds))")
                        .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.orange)
                    Text("Extra Rest")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        case .paused:
            Label(snap.pauseReason?.displayTitle ?? "Paused", systemImage: "pause.circle.fill")
                .font(.title3.bold())
                .foregroundStyle(.orange)
        case .idle, .completed:
            EmptyView()
        }
    }

    @ViewBuilder
    private var gestureHintPill: some View {
        let hint: String? = {
            if snap.canUndoCompletion {
                return "Shake head within \(snap.undoRemainingSeconds)s to undo"
            }
            switch snap.phase {
            case .ready: return "Double-Nod to Start · Shake to Skip"
            case .active:
                if snap.currentStep?.kind == .timed {
                    return "Timed set · Auto-completes at 00:00"
                }
                return "Double-Nod when set is done"
            case .rest: return "Resting (double-nod disabled until timer ends)"
            case .paused: return "Double-Nod to Resume"
            case .idle, .completed: return nil
            }
        }()

        if let hint {
            Label(hint, systemImage: "airpods.gen4")
                .font(.caption.bold())
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemBackground))
                .foregroundStyle(snap.canUndoCompletion ? .orange : .secondary)
                .clipShape(Capsule())
        }
    }

    private var bottomControls: some View {
        VStack(spacing: 12) {
            Button {
                if snap.phase == .completed {
                    coordinator.stopWorkout(saveHistory: true)
                    onDismiss()
                } else {
                    _ = coordinator.handlePrimaryAdvance(source: "UI")
                }
            } label: {
                Text(primaryButtonTitle)
                    .font(.title3.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
            }
            .buttonStyle(.borderedProminent)
            .tint(phaseColor)

            if snap.phase != .completed || snap.canUndoCompletion {
                HStack(spacing: 10) {
                    if snap.canUndoCompletion {
                        Button {
                            coordinator.handleUndoCompletion(source: "UI")
                        } label: {
                            Label("Undo (\(snap.undoRemainingSeconds)s)", systemImage: "arrow.uturn.backward")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                    }

                    if snap.phase == .rest || (snap.phase == .ready && snap.stepIndex > 0) {
                        Button {
                            _ = coordinator.handleAddRestTime(seconds: 60, source: "UI")
                        } label: {
                            Label("+1 min", systemImage: "plus.circle")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                    }

                    if snap.phase == .ready || snap.phase == .active || snap.phase == .rest {
                        Button {
                            _ = coordinator.handleSkipSet(source: "UI")
                        } label: {
                            Label("Skip Set", systemImage: "forward.end")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var primaryButtonTitle: String {
        switch snap.phase {
        case .ready: return "Start Set"
        case .active: return "Complete Set"
        case .rest: return "End Rest Early"
        case .paused: return "Resume"
        case .completed: return "Done"
        case .idle: return "Start"
        }
    }

    private var phaseColor: Color {
        switch snap.phase {
        case .active: return .green
        case .rest: return .cyan
        case .ready: return .blue
        case .paused: return .orange
        case .completed: return .green
        case .idle: return .secondary
        }
    }
}
