import SwiftUI

@main
struct JimmyApp: App {
    @State private var coordinator: WorkoutCoordinator = {
        let shared = WorkoutCoordinator.shared
        if ProcessInfo.processInfo.arguments.contains("--uitesting-reset") {
            for plan in shared.plans {
                shared.deletePlan(id: plan.id)
            }
            for item in shared.history {
                shared.deleteHistorySession(id: item.id)
            }
            shared.resetCalibrationProfile()
        }
        return shared
    }()

    var body: some Scene {
        WindowGroup {
            RootTabView(coordinator: coordinator)
        }
    }
}
