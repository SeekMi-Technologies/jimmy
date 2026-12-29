import SwiftUI

struct ActiveWorkoutView: View {
    @Bindable var coordinator: WorkoutCoordinator
    let onDismiss: () -> Void

    @State private var showEndConfirm = false
    @State private var showDebugSheet = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let state = coordinator.presentation
        let version = coordinator.version
        NavigationStack {
            VStack(spacing: 20) {
                Spacer()
                if state.phase == .completed {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(.green)
                    Text(state.title).font(.largeTitle.bold())
                } else {
                    Text(state.phase.displayTitle.uppercased())
                        .font(.headline)
                        .tracking(2)
                        .foregroundStyle(scheme == .dark ? state.color : .primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(state.color.opacity(0.16), in: Capsule())
                    Text(state.title)
                        .font(.largeTitle.bold())
                        .minimumScaleFactor(0.65)
                    Text(state.detail)
                        .font(.title3.monospacedDigit())
                        .foregroundStyle(.secondary)
                    WorkoutMetric(state: state)
                        .font(.system(size: 86, weight: .bold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.45)
                        .frame(maxWidth: 350)
                    if let reason = state.pauseReason {
                        Text(reason.displayTitle).foregroundStyle(.secondary)
                    }
                    switch coordinator.workoutSessionStatus {
                    case .starting:
                        Text("Starting Apple Health workout…")
                            .font(.footnote)
                    case .unavailable(let reason):
                        Text("Lock Screen updates may stop. \(reason)")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    default: EmptyView()
                    }
                    WorkoutProgress(state: state)
                    if !state.isCountdown || state.phase != .active {
                        if coordinator.motionSource == .right {
                            Text("Lightly double-tap the right stem")
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if coordinator.motionSource == .left {
                            Text("Left AirPod active · Use the button below")
                                .font(.footnote).foregroundStyle(.orange)
                        }
                    }
                }
                Spacer()
                if let action = state.phase.primaryAction {
                    Button {
                        coordinator.perform(action, expectedVersion: version)
                    } label: {
                        Text(action.title)
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .id(version)

                    HStack(spacing: 20) {
                        if state.canAddRest {
                            Button(WorkoutAction.addMinute.title) {
                                coordinator.perform(.addMinute, expectedVersion: version)
                            }
                        }
                        if state.phase.canSkipSet {
                            Button(WorkoutAction.skipSet.title) {
                                coordinator.perform(.skipSet, expectedVersion: version)
                            }
                        }
                        if coordinator.snapshot.canUndoCompletion {
                            Button("Undo") {
                                coordinator.perform(.undo, expectedVersion: version)
                            }
                        }
                    }
                    .frame(minHeight: 44)
                } else {
                    Button("Done") {
                        coordinator.stopWorkout()
                        onDismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.extraLarge)
                }
            }
            .multilineTextAlignment(.center)
            .padding(24)
            .navigationTitle(coordinator.activePlanName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if state.phase.primaryAction != nil {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("End", role: .destructive) { showEndConfirm = true }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Debug", systemImage: "slider.horizontal.3") { showDebugSheet = true }
                    }
                }
            }
            .confirmationDialog("End Workout?", isPresented: $showEndConfirm, titleVisibility: .visible) {
                Button("End & Save IMU Data", role: .destructive) {
                    coordinator.stopWorkout()
                    onDismiss()
                }
            }
            .sheet(isPresented: $showDebugSheet) {
                DebugSheetView(coordinator: coordinator)
            }
        }
    }
}
