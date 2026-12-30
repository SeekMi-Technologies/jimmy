import ActivityKit
import AppIntents
import Foundation

enum SoundOption: String, Codable, CaseIterable {
    case notification = "Notification"
    case appAudio = "App audio"
}

struct RestActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var setsDone: Int
        /// nil until the first set is done.
        var restEnd: Date?
        /// Identifies the next set, so one button counts at most once.
        var nextSetID: UUID
        var sound: SoundOption
    }
}

@MainActor
enum DoneRouter {
    static var onDone: ((UUID) async -> Void)?
}

struct DoneIntent: LiveActivityIntent {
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

/// Separate from DoneIntent so the notification test never runs with audio privileges.
struct DoneWithAudioIntent: LiveActivityIntent, AudioPlaybackIntent {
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
