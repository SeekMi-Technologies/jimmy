import AVFAudio

/// Speaks one cue. The audio session is active only while speaking, which ducks other audio.
@MainActor
final class CueSpeaker: NSObject, AVSpeechSynthesizerDelegate {
    var onNote: ((String) -> Void)?
    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    private var started = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: [.mixWithOthers, .duckOthers])
            try session.setActive(true)
        } catch {
            onNote?("audio session FAILED: \(error.localizedDescription)")
            return
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        current = utterance
        started = false
        synthesizer.speak(utterance)
        Task {
            try? await Task.sleep(for: .seconds(3))
            guard current === utterance, !started else { return }
            onNote?("speech did NOT start")
            stop()
        }
    }

    func stop() {
        guard current != nil else { return }
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
        release()
    }

    private func release() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            onNote?("audio release FAILED: \(error.localizedDescription)")
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current, ObjectIdentifier(current) == id else { return }
            started = true
            let route = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName).joined(separator: ", ")
            onNote?("speaking \"\(current.speechString)\" on \(route)")
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let current, ObjectIdentifier(current) == id else { return }
            self.current = nil
            release()
            onNote?("speech finished")
        }
    }
}
