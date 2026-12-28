import Foundation

/// Decouples spoken coaching cues from the underlying voice engine.
/// Phase 1 uses `SystemCoachVoiceEngine`; Phase 2 can swap in bundled
/// natural-voice audio clips or user-recorded `.m4a` clips without touching coordinator logic.
@MainActor
public protocol CoachVoiceProviding: AnyObject {
    func speak(_ text: String)
}

@MainActor
public final class SystemCoachVoiceEngine: CoachVoiceProviding {
    private let audioEngine: AudioKeepAliveEngine
    public var language: String

    public init(audioEngine: AudioKeepAliveEngine, language: String = "en-US") {
        self.audioEngine = audioEngine
        self.language = language
    }

    public func speak(_ text: String) {
        audioEngine.speakCue(text, language: language)
    }
}

public enum CoachCueFormatter {
    public static func workoutStarted(step: WorkoutStep) -> String {
        "Starting with \(step.exerciseName), set \(step.setIndex). Ready?"
    }

    public static func nextSetReady(step: WorkoutStep) -> String {
        "Next up, \(step.exerciseName), set \(step.setIndex). Ready?"
    }

    public static func restStarted(seconds: Int) -> String {
        "Set done. Rest \(seconds) seconds."
    }

    public static func restWarning15s() -> String {
        "15 seconds left."
    }

    public static func restExtended(addedSeconds: Int) -> String {
        "Added \(addedSeconds) seconds."
    }

    public static func exerciseSkipped(nextStep: WorkoutStep?) -> String {
        if let nextStep {
            return "Skipped. Next up, \(nextStep.exerciseName). Ready?"
        }
        return "Skipped. Workout complete."
    }

    public static func resumePrompt() -> String {
        "Resume workout?"
    }

    public static func workoutCompleted() -> String {
        "Workout complete. Great job."
    }

    public static func calibrationStill() -> String {
        "Keep your head still for 2 seconds."
    }

    public static func calibrationNod() -> String {
        "Now nod naturally 3 times, pausing briefly after each chime."
    }

    public static func calibrationShake() -> String {
        "Great. Now shake your head left and right 3 times, pausing briefly after each chime."
    }

    public static func calibrationComplete() -> String {
        "Calibration complete. Try double nodding or shaking to test."
    }
}
