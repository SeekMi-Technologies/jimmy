import SwiftUI

public struct GestureCalibrationView: View {
    @Bindable var coordinator: WorkoutCoordinator
    @Environment(\.dismiss) private var dismiss

    @State private var engine: CalibrationSessionEngine
    @State private var currentStep: CalibrationStep
    @State private var livePitch: Double = 0
    @State private var liveRoll: Double = 0
    @State private var liveYaw: Double = 0
    @State private var nodRate: Double = 0
    @State private var shakeRate: Double = 0
    @State private var sandboxFeedback: SandboxFeedback = .none
    @State private var isCoolingDown: Bool = false
    @State private var voiceGuidanceEnabled: Bool = true
    @State private var hasReceivedLiveMotion: Bool = false

    public init(coordinator: WorkoutCoordinator) {
        self.coordinator = coordinator
        let initialProfile = coordinator.calibrationProfile
        let session = CalibrationSessionEngine(initialProfile: initialProfile)
        if initialProfile.isPersonalized {
            _ = session.enterSandbox(with: initialProfile)
        }
        _engine = State(initialValue: session)
        _currentStep = State(initialValue: session.step)
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                stepProgressBar

                // 3D Coach Avatar Card
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color(.secondarySystemBackground))
                        .frame(height: 300)

                    HeadModelView(
                        pitch: livePitch,
                        roll: liveRoll,
                        yaw: liveYaw,
                        guideMode: avatarGuideMode
                    )
                    .frame(height: 296)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))

                    VStack {
                        HStack {
                            if case .sandbox = currentStep {
                                Button {
                                    if let sample = coordinator.latestSample {
                                        engine.tare(pitch: sample.pitch, roll: sample.roll, yaw: sample.yaw)
                                        livePitch = 0
                                        liveRoll = 0
                                        liveYaw = 0
                                    }
                                } label: {
                                    Label("Tare", systemImage: "scope")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(.ultraThinMaterial, in: Capsule())
                                }
                            }
                            Spacer()
                            connectionBadge
                        }
                        Spacer()
                        if case .sandbox = currentStep, sandboxFeedback != .none {
                            sandboxBadge
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(12)
                }
                .padding(.horizontal, 16)

                // Step Guidance Copy
                VStack(spacing: 6) {
                    Text(stepTitle)
                        .font(.title2.weight(.bold))
                        .accessibilityIdentifier("calibrationStepTitle")
                    Text(stepSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                }

                // Live Projected Axis Bars
                axisMeterCard
                    .padding(.horizontal, 16)

                // Action / Retry / Sandbox Controls
                bottomControls
                    .padding(.horizontal, 16)

                // Simulator / Mock IMU controls when real AirPods aren't streaming
                if !coordinator.motionEngine.isDeviceMotionAvailable {
                    simulatorControls
                        .padding(.horizontal, 16)
                }

                Spacer(minLength: 4)
            }
            .padding(.top, 8)
            .navigationTitle("Gesture Calibration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        voiceGuidanceEnabled.toggle()
                    } label: {
                        Image(systemName: voiceGuidanceEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                    .accessibilityLabel(voiceGuidanceEnabled ? "Mute Voice Guidance" : "Enable Voice Guidance")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                coordinator.onCalibrationSample = { sample in
                    handleSample(sample)
                }
                coordinator.startCalibrationStreaming()
                if case .still = currentStep {
                    speakCue(CoachCueFormatter.calibrationStill())
                }
            }
            .onDisappear {
                coordinator.stopCalibrationStreaming()
            }
        }
    }

    private var stepProgressBar: some View {
        HStack(spacing: 8) {
            ForEach(0..<4, id: \.self) { idx in
                Capsule()
                    .fill(idx == currentStep.stepIndex ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: idx == currentStep.stepIndex ? 26 : 8, height: 6)
            }
        }
    }

    private var connectionBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "airpods.gen4")
                .font(.caption2)
            if coordinator.motionEngine.isStreaming {
                let hz = max(50, Int(coordinator.motionEngine.measuredHz.rounded()))
                Text("AirPods · \(hz) Hz")
                    .font(.caption.weight(.medium))
            } else {
                Text("Simulator / Ready")
                    .font(.caption.weight(.medium))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
    }

    @ViewBuilder
    private var sandboxBadge: some View {
        switch sandboxFeedback {
        case .nodDetected:
            Label("DOUBLE NOD ✓ (Yes)", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.green, in: Capsule())
                .accessibilityIdentifier("sandboxFeedbackBadge")
        case .shakeDetected:
            Label("SHAKE ✓ (No / Undo)", systemImage: "xmark.circle.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Color.orange, in: Capsule())
                .accessibilityIdentifier("sandboxFeedbackBadge")
        case .none:
            EmptyView()
        }
    }

    private var axisMeterCard: some View {
        let profile = engine.activeProfile
        return VStack(spacing: 10) {
            AxisRateBar(
                title: "Nod Axis",
                rate: abs(nodRate),
                threshold: profile.nodPeakThreshold,
                maxRate: max(3.5, profile.nodPeakThreshold * 1.8),
                color: .green
            )
            AxisRateBar(
                title: "Shake Axis",
                rate: abs(shakeRate),
                threshold: profile.shakePeakThreshold,
                maxRate: max(4.2, profile.shakePeakThreshold * 1.8),
                color: .orange
            )
            if case .sandbox(let fitted) = currentStep {
                HStack {
                    Text(String(format: "Nod ≥ %.2f", fitted.nodPeakThreshold))
                    Spacer()
                    Text(String(format: "Shake ≥ %.2f", fitted.shakePeakThreshold))
                    Spacer()
                    Text(String(format: "Noise %.2f", fitted.baselineNoiseFloor))
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var bottomControls: some View {
        switch currentStep {
        case .still(let progress):
            VStack(spacing: 8) {
                ProgressView(value: progress)
                    .tint(.accentColor)
                Text("Measuring noise floor... \(Int(progress * 100))%")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .nod, .shake:
            VStack(spacing: 8) {
                Text(isCoolingDown ? "Got it · Hold still a moment..." : "Ready · Perform next gesture")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isCoolingDown ? .orange : .green)
                Button("Restart Calibration") {
                    restartCalibration()
                }
                .font(.subheadline)
                .buttonStyle(.bordered)
            }
        case .sandbox:
            HStack(spacing: 10) {
                Button {
                    restartCalibration()
                } label: {
                    Label("Recalibrate", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button("Reset Default") {
                    coordinator.resetCalibrationProfile()
                    _ = engine.enterSandbox(with: .defaultAirPods4)
                    currentStep = engine.step
                    sandboxFeedback = .none
                }
                .buttonStyle(.bordered)
            }
        case .failed:
            HStack(spacing: 10) {
                if engine.canRetryShakeOnly {
                    Button {
                        _ = engine.retryShakeStep()
                        currentStep = engine.step
                        isCoolingDown = engine.isCoolingDown
                        speakCue(CoachCueFormatter.calibrationShake())
                    } label: {
                        Label("Retry Shake", systemImage: "arrow.clockwise")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button {
                    restartCalibration()
                } label: {
                    Label(engine.canRetryShakeOnly ? "Restart All" : "Try Again", systemImage: "arrow.counterclockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var simulatorControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Simulator Mock IMU")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Still 2s") {
                    coordinator.motionEngine.runMockScript(.still)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Nod") {
                    coordinator.motionEngine.runMockScript(.nod)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Double Nod") {
                    coordinator.motionEngine.runMockScript(.doubleNod)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Shake") {
                    coordinator.motionEngine.runMockScript(.shake)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(.tertiarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var avatarGuideMode: AvatarGuideMode {
        if hasReceivedLiveMotion {
            return .liveTracking
        }
        switch currentStep {
        case .still, .failed:
            return .holdStill
        case .nod:
            return .guideNod
        case .shake:
            return .guideShake
        case .sandbox:
            return .liveTracking
        }
    }

    private var stepTitle: String {
        switch currentStep {
        case .still:
            return "Keep Head Still"
        case .nod(let done, let target):
            return "Nod Naturally (\(done) / \(target))"
        case .shake(let done, let target):
            return "Shake Left & Right (\(done) / \(target))"
        case .sandbox(let profile):
            return profile.isPersonalized ? "Calibrated · Live Test" : "Default Profile · Live Test"
        case .failed:
            return "Calibration Needed Retry"
        }
    }

    private var stepSubtitle: String {
        switch currentStep {
        case .still:
            return "Relax in any comfortable posture and keep your head still for 2 seconds."
        case .nod:
            return "Nod naturally 3 times with a brief pause between nods."
        case .shake:
            return "Shake your head left and right 3 times naturally."
        case .sandbox:
            return "Try double-nodding (Yes) or shaking (No) — your coach follows live."
        case .failed(let reason):
            return reason
        }
    }

    private func handleSample(_ sample: IMUSample) {
        let events = engine.ingest(sample)
        currentStep = engine.step
        isCoolingDown = engine.isCoolingDown
        livePitch = engine.latestRelativeAttitude.pitch
        liveRoll = engine.latestRelativeAttitude.roll
        liveYaw = engine.latestRelativeAttitude.yaw
        nodRate = engine.latestProjection.nod
        shakeRate = engine.latestProjection.shake

        if abs(sample.rx) > 0.25 || abs(sample.ry) > 0.25 || abs(sample.rz) > 0.25 {
            hasReceivedLiveMotion = true
        }

        for event in events {
            switch event {
            case .burstRecorded:
                coordinator.audioEngine.playChime(.confirm)
            case .stepEntered(let step):
                switch step {
                case .still:
                    hasReceivedLiveMotion = false
                    speakCue(CoachCueFormatter.calibrationStill())
                case .nod:
                    hasReceivedLiveMotion = false
                    speakCue(CoachCueFormatter.calibrationNod())
                case .shake:
                    hasReceivedLiveMotion = false
                    speakCue(CoachCueFormatter.calibrationShake())
                case .sandbox:
                    hasReceivedLiveMotion = true
                    coordinator.audioEngine.playChime(.setDone)
                    speakCue(CoachCueFormatter.calibrationComplete())
                case .failed:
                    break
                }
            case .profileFitted(let profile):
                coordinator.saveCalibrationProfile(profile)
            case .sandboxEvent(let fb):
                withAnimation(.spring(duration: 0.2)) {
                    sandboxFeedback = fb
                }
                if fb == .nodDetected || fb == .shakeDetected {
                    coordinator.audioEngine.playChime(.confirm)
                }
            case .failed:
                coordinator.audioEngine.playChime(.undo)
            }
        }
    }

    private func restartCalibration() {
        hasReceivedLiveMotion = false
        sandboxFeedback = .none
        _ = engine.restart()
        currentStep = engine.step
        speakCue(CoachCueFormatter.calibrationStill())
    }

    private func speakCue(_ text: String) {
        guard voiceGuidanceEnabled else { return }
        coordinator.voiceEngine.speak(text)
    }
}

private struct AxisRateBar: View {
    let title: String
    let rate: Double
    let threshold: Double
    let maxRate: Double
    let color: Color

    var body: some View {
        let ratio = min(1.0, max(0.03, rate / maxRate))
        let thresholdRatio = min(0.95, max(0.1, threshold / maxRate))
        let triggered = rate >= threshold

        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(triggered ? "TRIGGERED" : String(format: "%.2f rad/s", rate))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(triggered ? color : .secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.secondary.opacity(0.18))
                    Capsule()
                        .fill(color.opacity(triggered ? 0.95 : 0.7))
                        .frame(width: geo.size.width * ratio)
                        .animation(.linear(duration: 0.05), value: ratio)
                    Rectangle()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: 2, height: 12)
                        .offset(x: geo.size.width * thresholdRatio)
                }
            }
            .frame(height: 10)
        }
    }
}
