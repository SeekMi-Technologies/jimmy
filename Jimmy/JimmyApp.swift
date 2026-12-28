import SwiftUI

@main
struct JimmyApp: App {
    @State private var coordinator = WorkoutCoordinator.shared

    var body: some Scene {
        WindowGroup {
            Stage1ConsoleView(coordinator: coordinator)
        }
    }
}
