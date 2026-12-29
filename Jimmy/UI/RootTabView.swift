import SwiftUI

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var coordinator: WorkoutCoordinator
    @State private var showDebugSheet = false
    @State private var showCalibrationSheet = false
    @State private var showActiveWorkout = false

    var body: some View {
        TabView {
            PlanListView(
                coordinator: coordinator,
                onStartPlan: { plan in
                    coordinator.startWorkout(plan: plan)
                    showActiveWorkout = true
                },
                onOpenCalibration: { showCalibrationSheet = true },
                onOpenDebug: { showDebugSheet = true }
            )
            .tabItem {
                Label("Plans", systemImage: "list.bullet.clipboard")
            }

            WorkoutHistoryView(
                coordinator: coordinator,
                onOpenDebug: { showDebugSheet = true }
            )
            .tabItem {
                Label("History", systemImage: "clock.arrow.circlepath")
            }
        }
        .fullScreenCover(isPresented: $showActiveWorkout) {
            ActiveWorkoutView(
                coordinator: coordinator,
                onDismiss: { showActiveWorkout = false }
            )
        }
        .sheet(isPresented: $showCalibrationSheet) {
            GestureCalibrationView(coordinator: coordinator)
        }
        .sheet(isPresented: $showDebugSheet) {
            DebugSheetView(coordinator: coordinator)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { coordinator.reconcileOnForeground() }
        }
        .onChange(of: coordinator.snapshot.phase) { _, newPhase in
            if newPhase != .idle && newPhase != .completed && !showActiveWorkout {
                showActiveWorkout = true
            }
        }
    }
}
