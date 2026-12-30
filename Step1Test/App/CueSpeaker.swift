import AVFAudio

/// Plays spoken cues, ducking other audio only while one plays.
/// On a real iPhone, iOS refuses to start any sound from the Lock Screen, even during a workout
/// session. So one engine runs silently from Start to End, and cues are recordings mixed into it.
@MainActor
final class CueSpeaker: NSObject {
    var onNote: ((String) -> Void)?
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var recordings: [String: AVAudioPCMBuffer] = [:]
    private var current: UUID?
    private var active = false

    override init() {
        super.init()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        let silence = Self.makeSilence(format)
        engine.attach(silence)
        engine.attach(player)
        engine.connect(silence, to: engine.mainMixerNode, format: format)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(engineChanged), name: .AVAudioEngineConfigurationChange, object: engine)
        center.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
    }

    func prepare(_ cues: [String]) async {
        for cue in Set(cues) where recordings[cue] == nil {
            do {
                recordings[cue] = try await Self.render(cue)
            } catch {
                note("prepare \"\(cue)\"", error)
            }
        }
        if let format = recordings.values.first?.format {
            engine.connect(player, to: engine.mainMixerNode, format: format)
        }
        onNote?("prepared \(recordings.count) cues")
    }

    /// Safe to call again: a call, another app or an audio route change may have stopped the engine.
    func activate() {
        active = true
        setDucking(false)
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            guard !engine.isRunning else { return }
            try engine.start()
            onNote?("audio engine running")
        } catch {
            note("start audio engine", error)
        }
    }

    func deactivate() {
        active = false
        stop()
        engine.stop()
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            note("deactivate audio", error)
        }
    }

    func speak(_ cue: String) {
        stop()
        guard let recording = recordings[cue] else {
            onNote?("no recording for \"\(cue)\"")
            return
        }
        if !engine.isRunning {
            onNote?("WARNING: audio engine was stopped")
            activate()
        }
        guard engine.isRunning else { return }
        setDucking(true)
        let id = UUID()
        current = id
        schedule(recording, id: id)
        player.play()
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName).joined(separator: ", ")
        onNote?("playing \"\(cue)\" on \(route)")
        let duration = Double(recording.frameLength) / recording.format.sampleRate
        Task {
            try? await Task.sleep(for: .seconds(duration + 2))
            guard current == id else { return }
            onNote?("cue did NOT finish, engine \(engine.isRunning ? "running" : "stopped")")
            stop()
        }
    }

    func stop() {
        guard current != nil else { return }
        current = nil
        player.stop()
        setDucking(false)
    }

    private func schedule(_ recording: AVAudioPCMBuffer, id: UUID) {
        let finished: @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void = { [weak self] _ in
            Task { @MainActor in self?.finished(id) }
        }
        player.scheduleBuffer(
            recording, at: nil, options: [], completionCallbackType: .dataPlayedBack, completionHandler: finished)
    }

    private func finished(_ id: UUID) {
        guard current == id else { return }
        current = nil
        setDucking(false)
        onNote?("cue finished")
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

    // Both notifications can arrive off the main thread.
    @objc private nonisolated func engineChanged(_: Notification) {
        Task { @MainActor in self.recover(from: "audio route change") }
    }

    @objc private nonisolated func interrupted(_ notification: Notification) {
        let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let ended = type == AVAudioSession.InterruptionType.ended.rawValue
        Task { @MainActor in
            if ended { self.recover(from: "interruption") } else if self.active { self.onNote?("audio interrupted") }
        }
    }

    private func recover(from cause: String) {
        guard active, !engine.isRunning else { return }
        onNote?("audio engine stopped by \(cause)")
        activate()
    }

    // Built outside the main actor: the render block runs on the audio thread and would crash there.
    private nonisolated static func makeSilence(_ format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, _, buffers in
            for buffer in UnsafeMutableAudioBufferListPointer(buffers) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            return noErr
        }
    }

    // The synthesizer calls back off the main thread, so this must not be main-actor isolated.
    private nonisolated static func render(_ text: String) async throws -> sending AVAudioPCMBuffer {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let synthesizer = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        let written = AsyncThrowingStream<Void, Error> { continuation in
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
        for try await _ in written {}
        withExtendedLifetime(synthesizer) {}
        let file = try AVAudioFile(forReading: url)
        guard let recording = AVAudioPCMBuffer(
            pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: recording)
        return recording
    }
}
