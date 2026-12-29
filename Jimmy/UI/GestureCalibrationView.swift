import SwiftUI

struct GestureCalibrationView: View {
    @Bindable var coordinator: WorkoutCoordinator
    @Environment(\.dismiss) private var dismiss
    @State private var detector = HeadGestureDetector()
    @State private var calibration = TapCalibration()
    @State private var learning = true
    @State private var feedback = ""
    @State private var saveError: String?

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
                        Text(learning ? "Double-tap the right AirPod" : "Calibrated · Live Test")
                            .font(.title3.bold())
                            .accessibilityIdentifier("calibrationStepTitle")
                        if learning {
                            Text("Hold still and lightly tap the shell twice. Pause, then repeat once.")
                            ProgressView(value: Double(calibration.intervals.count), total: 2)
                            Text("\(calibration.intervals.count) of 2 pairs")
                                .foregroundStyle(.secondary)
                        } else if let interval = coordinator.calibrationProfile.tapInterval {
                            Text("Tap spacing · \(Int((interval * 1000).rounded())) ms")
                                .foregroundStyle(.secondary)
                        }
                        if !feedback.isEmpty {
                            Text(feedback).font(.headline).foregroundStyle(.green)
                                .accessibilityIdentifier("sandboxFeedbackBadge")
                        }
                        if let saveError { Text(saveError).foregroundStyle(.red) }
                    }
                    .padding(.vertical, 8)
                    if !learning || !calibration.intervals.isEmpty {
                        Button("Recalibrate") { configure(learning: true) }
                    }
                } footer: {
                    Text("Double-tap to start or finish a rep set. Timed sets finish automatically. Shake to skip only while Ready.")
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
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                configure(learning: coordinator.calibrationProfile.tapInterval == nil)
                coordinator.onCalibrationSample = ingest
                coordinator.startCalibrationStreaming()
            }
            .onDisappear { coordinator.stopCalibrationStreaming() }
        }
    }

    private func configure(learning: Bool) {
        self.learning = learning
        calibration = TapCalibration()
        saveError = nil
        feedback = ""
        var profile = coordinator.calibrationProfile
        if learning { profile.tapInterval = nil }
        detector.profile = profile
    }

    private func ingest(_ sample: IMUSample) {
        guard let event = detector.process(sample: sample, allowTap: true, allowShake: !learning) else { return }
        switch event {
        case .shake:
            feedback = "Shake detected"
        case .doubleTap(let interval):
            feedback = "Double tap detected"
            guard learning else { return }
            guard let profile = calibration.record(interval, preserving: coordinator.calibrationProfile) else {
                feedback = "One more pair"
                return
            }
            do {
                try coordinator.saveCalibrationProfile(profile)
                configure(learning: false)
                feedback = "Saved"
            } catch {
                saveError = error.localizedDescription
                feedback = ""
                calibration = TapCalibration()
            }
        }
    }
}
