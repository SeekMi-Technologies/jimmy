import AVFAudio

struct PlaybackRefused: LocalizedError {
    var errorDescription: String? { "iOS refused to start playback" }
}

/// Plays silence for the rest period, then two beeps, mixed with other audio.
/// The silence keeps the app running until the beeps are due.
@MainActor
final class RestTonePlayer: NSObject, AVAudioPlayerDelegate {
    var onFinish: ((Bool) -> Void)?
    private var player: AVAudioPlayer?

    func start(after rest: TimeInterval) throws {
        player?.stop()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, options: .mixWithOthers)
        try session.setActive(true)
        let player = try AVAudioPlayer(data: Self.wav(silence: rest))
        player.delegate = self
        self.player = player
        guard player.play() else { throw PlaybackRefused() }
    }

    func stop() {
        player?.stop()
        player = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            guard let current = self.player, ObjectIdentifier(current) == finished else { return }
            self.stop()
            self.onFinish?(flag)
        }
    }

    private static func wav(silence: TimeInterval) -> Data {
        let rate = 16_000
        var samples = [Int16](repeating: 0, count: Int(silence * Double(rate)))
        for beep in 0..<2 {
            samples += (0..<rate / 2).map { i in
                let t = Double(i) / Double(rate)
                let on = t < 0.35
                let fade = min(1, t / 0.01, max(0, (0.35 - t) / 0.01))
                return on ? Int16(sin(2 * .pi * (beep == 0 ? 880 : 1175) * t) * fade * 26_000) : 0
            }
        }
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let bytes = UInt32(samples.count * 2)
        data += Data("RIFF".utf8); put(36 + bytes)
        data += Data("WAVEfmt ".utf8); put(UInt32(16))
        put(UInt16(1)); put(UInt16(1))
        put(UInt32(rate)); put(UInt32(rate * 2))
        put(UInt16(2)); put(UInt16(16))
        data += Data("data".utf8); put(bytes)
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
