import AVFAudio

/// Plays spoken cues, ducking other audio only while one plays.
/// On a real iPhone, live speech started from the Lock Screen never finished, so every cue is
/// rendered at Start and played back as a recording. iOS also refused to activate the audio session
/// from the background, so it stays active from Start, with nothing playing between cues.
@MainActor
final class CueSpeaker: NSObject, AVAudioPlayerDelegate {
    var onNote: ((String) -> Void)?
    private var players: [String: AVAudioPlayer] = [:]
    private var current: AVAudioPlayer?

    func prepare(_ cues: [String]) async {
        for cue in Set(cues) where players[cue] == nil {
            do {
                let player = try AVAudioPlayer(data: await Self.render(cue))
                player.delegate = self
                players[cue] = player
            } catch {
                note("prepare \"\(cue)\"", error)
            }
        }
        onNote?("prepared \(players.count) cues")
    }

    /// Safe to call again: a call or another app may have deactivated the session.
    func activate() {
        setDucking(false)
        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            note("activate audio", error)
        }
    }

    func deactivate() {
        stop()
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            note("deactivate audio", error)
        }
    }

    func speak(_ cue: String) {
        stop()
        guard let player = players[cue] else {
            onNote?("no recording for \"\(cue)\"")
            return
        }
        setDucking(true)
        player.currentTime = 0
        guard player.play() else {
            onNote?("play \"\(cue)\" FAILED")
            setDucking(false)
            return
        }
        current = player
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName).joined(separator: ", ")
        onNote?("playing \"\(cue)\" on \(route)")
        Task {
            try? await Task.sleep(for: .seconds(player.duration + 2))
            guard current === player else { return }
            let played = player.currentTime.formatted(.number.precision(.fractionLength(1)))
            let total = player.duration.formatted(.number.precision(.fractionLength(1)))
            onNote?("cue did NOT finish, played \(played) of \(total)s")
            stop()
        }
    }

    func stop() {
        guard let current else { return }
        self.current = nil
        current.stop()
        setDucking(false)
    }

    private func setDucking(_ on: Bool) {
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback, options: on ? [.mixWithOthers, .duckOthers] : .mixWithOthers)
        } catch {
            note(on ? "duck music" : "restore music", error)
        }
    }

    private func note(_ step: String, _ error: Error) {
        onNote?("\(step) FAILED: \(error.localizedDescription) (\((error as NSError).code))")
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current, ObjectIdentifier(current) == id else { return }
            self.current = nil
            setDucking(false)
            onNote?(flag ? "cue finished" : "cue finished with an error")
        }
    }

    // The synthesizer calls back off the main thread, so this must not be main-actor isolated.
    private nonisolated static func render(_ text: String) async throws -> Data {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        let buffers = AsyncThrowingStream<Void, Error> { continuation in
            var file: AVAudioFile?
            synthesizer.write(utterance) { buffer in
                guard let buffer = buffer as? AVAudioPCMBuffer, buffer.frameLength > 0 else {
                    file = nil
                    continuation.finish()
                    return
                }
                do {
                    if file == nil {
                        file = try AVAudioFile(
                            forWriting: url, settings: buffer.format.settings,
                            commonFormat: buffer.format.commonFormat, interleaved: buffer.format.isInterleaved)
                    }
                    try file?.write(from: buffer)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
        for try await _ in buffers {}
        withExtendedLifetime(synthesizer) {}
        return try Data(contentsOf: url)
    }
}
