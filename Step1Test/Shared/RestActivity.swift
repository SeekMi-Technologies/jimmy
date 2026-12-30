import ActivityKit
import AppIntents
import Foundation

struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var setsDone: Int
        /// nil until the first set is done.
        var restEnd: Date?
        /// Identifies the next set, so one button counts at most once.
        var nextSetID: UUID
        var nextSet: String
    }
}

@MainActor
enum DoneRouter {
    static var onDone: ((UUID) async -> Void)?
}

/// AudioPlaybackIntent lets the tap reactivate the audio session while the app is in the background.
struct DoneIntent: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Done"
    static let isDiscoverable = false

    @Parameter(title: "Set") var setID: String

    init() {}
    init(setID: UUID) { self.setID = setID.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let id = UUID(uuidString: setID) { await DoneRouter.onDone?(id) }
        return .result()
    }
}
