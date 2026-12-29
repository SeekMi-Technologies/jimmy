import AVFoundation
import Foundation

public enum DuckReleaseMode: String, CaseIterable, Sendable {
    case inPlaceCategoryReset = "In-Place Category Reset"
    case deactivateAndReactivate = "Deactivate + Notify Others"
}

public enum ChimeKind: String, Sendable {
    case confirm
    case setDone
    case undo
    case countdownTick
}

@MainActor
public final class AudioKeepAliveEngine: NSObject {
    public var onInterruptionBegan: (() -> Void)?
    public var onInterruptionEnded: ((Bool) -> Void)?
    public var onHeadphonesDisconnected: (() -> Void)?
    public var onHeadphonesConnected: ((String) -> Void)?
    public var onLog: ((String) -> Void)?

    public private(set) var isKeepAliveRunning: Bool = false
    public private(set) var currentRouteDescription: String = "Unknown"
    public var duckReleaseMode: DuckReleaseMode = .inPlaceCategoryReset

    private let engine = AVAudioEngine()
    private let chimePlayer = AVAudioPlayerNode()
    private var silentSourceNode: AVAudioSourceNode?
    private let synthesizer = AVSpeechSynthesizer()
    private var isEngineConfigured = false
    private var chimes: [ChimeKind: AVAudioPCMBuffer] = [:]
    private var isDucking = false
    private var duckReleaseTask: Task<Void, Never>?

    public override init() {
        super.init()
        synthesizer.delegate = self
        registerNotifications()
        refreshRouteDescription()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public func startKeepAlive() {
        do {
            try configureBaseAudioSession(duckOthers: false)
            try configureEngineIfNeeded()
            if chimes.isEmpty {
                for kind in [ChimeKind.confirm, .setDone, .undo, .countdownTick] {
                    chimes[kind] = makeChimeBuffer(kind: kind)
                }
            }
            if !engine.isRunning {
                try engine.start()
            }
            isKeepAliveRunning = true
            refreshRouteDescription()
            onLog?("Audio keep-alive started (.playback + .mixWithOthers, silent PCM)")
        } catch {
            isKeepAliveRunning = false
            onLog?("Audio keep-alive start failed: \(error.localizedDescription)")
        }
    }

    public func stopKeepAlive() {
        duckReleaseTask?.cancel()
        duckReleaseTask = nil
        chimePlayer.stop()
        engine.stop()
        isKeepAliveRunning = false
        isDucking = false
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            onLog?("Audio session deactivate note: \(error.localizedDescription)")
        }
        onLog?("Audio keep-alive stopped")
    }

    /// Plays a 0.2-0.3s synthesized chime mixed cleanly over music without ducking.
    public func playChime(_ kind: ChimeKind) {
        if !isKeepAliveRunning || !engine.isRunning {
            startKeepAlive()
        }
        guard engine.isRunning, let buffer = chimes[kind] else { return }
        if !chimePlayer.isPlaying {
            chimePlayer.play()
        }
        chimePlayer.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
    }

    /// Speaks a short cue (<= 6 words) with temporary `.duckOthers`, then releases ducking.
    public func speakCue(_ text: String, language: String = "en-US") {
        duckReleaseTask?.cancel()
        do {
            try configureBaseAudioSession(duckOthers: true)
            isDucking = true
        } catch {
            onLog?("Ducking enable failed: \(error.localizedDescription)")
        }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        utterance.rate = 0.52
        utterance.volume = 0.9
        synthesizer.speak(utterance)
        onLog?("Duck + Speak: \"\(text)\"")

        // Safety fallback in case delegate callback is delayed.
        duckReleaseTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.0))
            guard !Task.isCancelled else { return }
            self?.releaseDuckingIfNeeded()
        }
    }

    public func refreshRouteDescription() {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        if outputs.isEmpty {
            currentRouteDescription = "None"
        } else {
            currentRouteDescription = outputs.map { "\($0.portName) (\($0.portType.rawValue))" }.joined(separator: ", ")
        }
    }

    public var isBluetoothHeadphonesConnected: Bool {
        let btTypes: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { btTypes.contains($0.portType) }
    }

    private func configureBaseAudioSession(duckOthers: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.mixWithOthers]
        if duckOthers {
            options.insert(.duckOthers)
        }
        try session.setCategory(.playback, mode: .default, options: options)
        try session.setActive(true)
    }

    private func releaseDuckingIfNeeded() {
        guard isDucking else { return }
        isDucking = false
        duckReleaseTask?.cancel()
        duckReleaseTask = nil

        let session = AVAudioSession.sharedInstance()
        do {
            switch duckReleaseMode {
            case .inPlaceCategoryReset:
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
            case .deactivateAndReactivate:
                if engine.isRunning {
                    engine.pause()
                }
                do {
                    try session.setActive(false, options: .notifyOthersOnDeactivation)
                } catch {
                    onLog?("Ducking deactivate warning: \(error.localizedDescription)")
                }
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                if isKeepAliveRunning {
                    try session.setActive(true)
                    try engine.start()
                }
            }
            onLog?("Ducking released (\(duckReleaseMode.rawValue))")
        } catch {
            if isKeepAliveRunning {
                isKeepAliveRunning = engine.isRunning
            }
            onLog?("Ducking release error: \(error.localizedDescription)")
        }
    }

    private func configureEngineIfNeeded() throws {
        guard !isEngineConfigured else { return }
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

        let sourceNode = Self.makeSilentSourceNode(format: format)
        silentSourceNode = sourceNode

        engine.attach(sourceNode)
        engine.attach(chimePlayer)
        engine.connect(sourceNode, to: engine.mainMixerNode, format: format)
        engine.connect(chimePlayer, to: engine.mainMixerNode, format: format)
        engine.prepare()
        isEngineConfigured = true
    }

    /// Created in a `nonisolated` context so Swift 6 does not insert a `@MainActor`
    /// queue assertion into the real-time CoreAudio render block.
    nonisolated static func makeSilentSourceNode(format: AVAudioFormat) -> AVAudioSourceNode {
        AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let expectedBytes = Int(frameCount) * MemoryLayout<Float>.size
            for buffer in ablPointer {
                if let data = buffer.mData {
                    let byteCount = buffer.mDataByteSize > 0 ? min(Int(buffer.mDataByteSize), expectedBytes) : expectedBytes
                    memset(data, 0, byteCount)
                }
            }
            return noErr
        }
    }

    private func makeChimeBuffer(kind: ChimeKind) -> AVAudioPCMBuffer? {
        let sampleRate: Double = 44_100
        let duration: Double
        let frequencies: [Double]
        switch kind {
        case .confirm:
            duration = 0.20
            frequencies = [880, 1320]
        case .setDone:
            duration = 0.28
            frequencies = [660, 990, 1320]
        case .undo:
            duration = 0.24
            frequencies = [520, 390]
        case .countdownTick:
            duration = 0.12
            frequencies = [1046]
        }

        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else {
            return nil
        }

        buffer.frameLength = frameCount
        let segmentFrames = max(1, Int(frameCount) / frequencies.count)

        for i in 0..<Int(frameCount) {
            let segIdx = min(frequencies.count - 1, i / segmentFrames)
            let freq = frequencies[segIdx]
            let t = Double(i) / sampleRate
            let localProgress = Double(i % segmentFrames) / Double(segmentFrames)
            let env = sin(min(1.0, localProgress * 8.0) * .pi / 2.0) * exp(-localProgress * 3.5)
            channel[i] = Float(sin(2.0 * .pi * freq * t) * 0.28 * env)
        }
        return buffer
    }

    private func registerNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let typeRaw = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }
            let optionsRaw = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch type {
                case .began:
                    self.onLog?("Audio interruption began")
                    self.onInterruptionBegan?()
                case .ended:
                    self.onLog?("Audio interruption ended (shouldResume=\(shouldResume))")
                    if self.isKeepAliveRunning {
                        try? self.configureBaseAudioSession(duckOthers: false)
                        try? self.engine.start()
                    }
                    self.onInterruptionEnded?(shouldResume)
                @unknown default:
                    break
                }
            }
        }

        nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let reasonRaw = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else {
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshRouteDescription()
                switch reason {
                case .oldDeviceUnavailable:
                    self.onLog?("Audio route lost (headphones removed) -> \(self.currentRouteDescription)")
                    self.onHeadphonesDisconnected?()
                case .newDeviceAvailable:
                    self.onLog?("Audio route connected -> \(self.currentRouteDescription)")
                    if self.isBluetoothHeadphonesConnected {
                        self.onHeadphonesConnected?(self.currentRouteDescription)
                    }
                default:
                    break
                }
            }
        }

        nc.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isKeepAliveRunning else { return }
                self.refreshRouteDescription()
                do {
                    if !self.engine.isRunning {
                        try self.engine.start()
                        self.onLog?("Audio engine restarted after hardware configuration change")
                    }
                } catch {
                    self.isKeepAliveRunning = false
                    self.onLog?("Audio engine restart failed after configuration change: \(error.localizedDescription)")
                }
            }
        }
    }
}

extension AudioKeepAliveEngine: AVSpeechSynthesizerDelegate {
    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.releaseDuckingIfNeeded()
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.releaseDuckingIfNeeded()
        }
    }
}
