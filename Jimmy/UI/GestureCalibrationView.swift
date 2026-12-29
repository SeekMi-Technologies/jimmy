import SwiftUI

struct GestureCalibrationView: View {
    @Bindable var coordinator: WorkoutCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var detector = HeadGestureDetector()
    @State private var recorder = IMURecorder()
    @State private var samples: [IMUSample] = []
    @State private var recording = false
    @State private var tapCount = 0
    @State private var feedback = ""
    @State private var saveError: String?

    private var calibrated: Bool { coordinator.calibrationProfile.tapSensitivity != nil }

    private var canRecord: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        coordinator.motionSource == .right
        #endif
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Motion source") {
                        switch coordinator.motionSource {
                        case .right: Label("Right AirPod", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        case .left: Text("Left AirPod").foregroundStyle(.orange)
                        case .unknown: Text("Waiting…")
                        }
                    }
                    if coordinator.motionSource == .left {
                        Text("Only the left AirPod is sending motion. Keep the right one in and put the left one in its case, or use the workout buttons.")
                    } else if coordinator.motionSource == .unknown {
                        Text("Wear your right AirPod and allow Motion & Fitness access.")
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(recording ? "Recording…" : calibrated ? "Calibrated · Live Test" : "Right AirPod")
                            .font(.title3.bold())
                            .accessibilityIdentifier("calibrationStepTitle")
                        if recording {
                            Text("Hold still. Lightly tap the side of the right stem twice. Pause, then press Stop.")
                            Text("\(samples.count) samples").monospacedDigit()
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("sampleCount")
                        } else if calibrated, let interval = coordinator.calibrationProfile.tapInterval {
                            Text("Tap spacing · \(Int((interval * 1000).rounded())) ms")
                                .foregroundStyle(.secondary)
                            Text("Lightly double-tap the right stem to test.")
                        } else {
                            Text("Light taps are enabled. To personalize, press Start, pause, then lightly tap the side of the right stem twice. Pause again and press Stop.")
                        }
                        if !feedback.isEmpty {
                            Text(feedback).font(.headline).foregroundStyle(.green)
                                .accessibilityIdentifier("sandboxFeedbackBadge")
                        }
                        if let saveError { Text(saveError).foregroundStyle(.red) }
                    }
                    .padding(.vertical, 8)
                    if recording {
                        Button("Stop", role: .destructive, action: finish)
                    } else {
                        Button(calibrated ? "Recalibrate" : "Start", action: begin)
                            .disabled(!canRecord)
                    }
                } footer: {
                    Text("Double-tap to start any set or finish a rep set. Timed sets finish automatically. Shake to skip only while Ready.")
                }
                #if targetEnvironment(simulator)
                Section("Simulate") {
                    Button("Double Tap") { coordinator.runMockGesture(.doubleTap) }
                    Button("Shake") { coordinator.runMockGesture(.shake) }
                }
                #endif
            }
            .navigationTitle("AirPods Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.disabled(recording)
                }
            }
            .onAppear {
                detector.profile = coordinator.calibrationProfile
                coordinator.onCalibrationSample = ingest
                coordinator.startCalibrationStreaming()
            }
            .onDisappear {
                if recording { _ = recorder.stopSession() }
                coordinator.stopCalibrationStreaming()
            }
            .interactiveDismissDisabled(recording)
        }
    }

    private func begin() {
        feedback = ""
        saveError = nil
        samples.removeAll()
        detector.reset()
        do {
            _ = try recorder.startSession(tag: "tap_calibration")
            recording = true
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func finish() {
        recording = false
        let files = recorder.stopSession()
        do {
            let profile = try TapCalibration.fit(samples, preserving: coordinator.calibrationProfile)
            try coordinator.saveCalibrationProfile(profile)
            detector.profile = profile
            tapCount = 0
            feedback = "Saved"
            saveError = files?.writeErrorMessage
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func ingest(_ sample: IMUSample) {
        if recording {
            recorder.append(sample)
            samples.append(sample)
            if samples.count >= 600 { finish() }
            return
        }
        guard let event = detector.process(sample: sample, allowTap: true, allowShake: true) else { return }
        switch event {
        case .shake:
            feedback = "Shake detected"
        case .doubleTap:
            tapCount += 1
            feedback = "Double taps · \(tapCount)"
        }
    }
}
