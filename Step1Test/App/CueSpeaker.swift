import AVFAudio

/// Speaks one cue at a time, ducking other audio only while speaking.
/// On a real iPhone, iOS refused to activate the audio session from the background, so it is
/// activated at Start and stays active, with nothing playing between cues.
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

    func speak(_ text: String) {
        stop()
        setDucking(true)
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
            setDucking(false)
            onNote?("speech finished")
        }
    }
}
