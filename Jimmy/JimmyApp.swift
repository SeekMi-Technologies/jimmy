import SwiftUI

@main
struct JimmyApp: App {
    @State private var coordinator = WorkoutCoordinator.shared

    var body: some Scene {
        WindowGroup {
            RootTabView(coordinator: coordinator)
        }
    }
}
