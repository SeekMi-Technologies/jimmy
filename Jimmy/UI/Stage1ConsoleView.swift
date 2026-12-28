import SwiftUI

struct Stage1ConsoleView: View {
    @Bindable var coordinator: WorkoutCoordinator

    var body: some View {
        NavigationStack {
            List {
                workoutStatusSection
                audioAndKeepAliveSection
                imuAndGestureSection
                imuExportSection
                eventLogSection
            }
            .navigationTitle("Jimmy · Stage 1")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var workoutStatusSection: some View {
        Section("1. 训练状态机 & 灵动岛") {
            let snap = coordinator.snapshot
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(snap.currentStep?.exerciseName ?? "未开始训练")
                        .font(.title3.bold())
                    Spacer()
                    Text(snap.phase.displayTitle)
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(phaseColor(snap.phase).opacity(0.2))
                        .foregroundStyle(phaseColor(snap.phase))
                        .clipShape(Capsule())
                }

                HStack(spacing: 16) {
                    if let step = snap.currentStep {
                        Label("第 \(step.setBadge) 组", systemImage: "repeat")
                    }
                    if snap.phase == .rest || (snap.phase == .active && snap.remainingSeconds > 0) {
                        Label("倒计时 \(formatSeconds(snap.remainingSeconds))", systemImage: "timer")
                    } else if snap.phase == .ready && snap.extraRestSeconds > 0 {
                        Label("超休 +\(formatSeconds(snap.extraRestSeconds))", systemImage: "clock.badge.exclamationmark")
                            .foregroundStyle(.orange)
                    } else if snap.phase == .paused, let reason = snap.pauseReason {
                        Label(reason.displayTitle, systemImage: "pause.circle")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.subheadline.monospacedDigit())

                HStack(spacing: 8) {
                    if snap.isInResponseWindow {
                        badge("窗口期开启 (点头/摇头)", color: .green)
                    }
                    if snap.canUndoCompletion {
                        badge("3s 可摇头撤销", color: .orange)
                    }
                    if coordinator.liveActivity.isActive {
                        badge("Live Activity 运行中", color: .blue)
                    }
                }
            }
            .padding(.vertical, 4)

            HStack(spacing: 10) {
                Button {
                    _ = coordinator.handlePrimaryAdvance(source: "Console")
                } label: {
                    Text(primaryButtonTitle)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                if snap.phase != .idle && snap.phase != .completed {
                    Button("停止") {
                        coordinator.stopWorkout()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                }
            }

            if snap.phase != .idle && snap.phase != .completed {
                HStack(spacing: 8) {
                    Button("+1 分钟") {
                        _ = coordinator.handleAddRestTime(seconds: 60, source: "Console")
                    }
                    .buttonStyle(.bordered)

                    Button("跳过动作") {
                        _ = coordinator.handleSkipExercise(source: "Console")
                    }
                    .buttonStyle(.bordered)

                    Button(snap.phase == .paused ? "恢复" : "模拟摘耳机暂停") {
                        if snap.phase == .paused {
                            _ = coordinator.handlePrimaryAdvance(source: "Console")
                        } else {
                            coordinator.handlePause(reason: .headphonesRemoved, source: "Console")
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .font(.caption)
            }
        }
    }

    private var audioAndKeepAliveSection: some View {
        Section("2. 静音保活 & Apple Music Ducking 实测") {
            LabeledContent("音频保活", value: coordinator.audioEngine.isKeepAliveRunning ? "运行中 (.playback)" : "未启动")
            LabeledContent("当前路由", value: coordinator.audioEngine.currentRouteDescription)

            Picker("Duck 释放方式", selection: $coordinator.duckReleaseMode) {
                ForEach(DuckReleaseMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }

            HStack(spacing: 8) {
                Button(coordinator.audioEngine.isKeepAliveRunning ? "停止保活" : "启动静音保活") {
                    if coordinator.audioEngine.isKeepAliveRunning {
                        coordinator.audioEngine.stopKeepAlive()
                    } else {
                        coordinator.audioEngine.startKeepAlive()
                    }
                }
                .buttonStyle(.bordered)

                Button("轻提示音") {
                    coordinator.testChime(.confirm)
                }
                .buttonStyle(.bordered)

                Button("压低音乐播报") {
                    coordinator.testDuckSpeak("引体第2组")
                }
                .buttonStyle(.borderedProminent)
            }
            .font(.caption)
        }
    }

    private var imuAndGestureSection: some View {
        Section("3. AirPods 60Hz IMU & 手势防误触") {
            LabeledContent("硬件状态") {
                Text(
                    coordinator.motionEngine.isDeviceMotionAvailable
                        ? (coordinator.motionEngine.isConnected ? "已连接" : "可用 (等待佩戴)")
                        : "Simulator (用下方 Mock)"
                )
            }
            LabeledContent("实测采样率", value: String(format: "%.1f Hz", coordinator.motionEngine.measuredHz))

            if let s = coordinator.latestSample {
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "rot  rx:%+.2f  ry:%+.2f  rz:%+.2f", s.rx, s.ry, s.rz))
                    Text(String(format: "att   p:%+.2f   r:%+.2f   y:%+.2f", s.pitch, s.roll, s.yaw))
                    Text(String(format: "acc  ax:%+.2f  ay:%+.2f  az:%+.2f  [%@]", s.ax, s.ay, s.az, s.label))
                }
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button(coordinator.motionEngine.isStreaming ? "停止 IMU" : "启动真机 IMU") {
                    if coordinator.motionEngine.isStreaming {
                        coordinator.motionEngine.stop()
                    } else {
                        coordinator.motionEngine.start()
                    }
                }
                .buttonStyle(.bordered)

                Button("开 7s 响应窗口") {
                    coordinator.openTestResponseWindow()
                }
                .buttonStyle(.bordered)
            }
            .font(.caption)

            VStack(alignment: .leading, spacing: 6) {
                Text("Simulator / 离线 Mock 60Hz 注入")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(MockGestureScript.allCases, id: \.self) { script in
                        Button(script.rawValue) {
                            coordinator.runMockGesture(script)
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(coordinator.motionEngine.isStreaming)
                    }
                }
            }
        }
    }

    private var imuExportSection: some View {
        Section("4. 60Hz IMU 录制与导出 (CSV / JSONL)") {
            LabeledContent("录制状态", value: coordinator.isRecordingIMU ? "录制中 (\(coordinator.recordedSampleCount) 点)" : "未录制")

            HStack(spacing: 10) {
                Button(coordinator.isRecordingIMU ? "停止并落盘" : "开始录制 IMU") {
                    if coordinator.isRecordingIMU {
                        coordinator.stopIMURecording()
                    } else {
                        coordinator.startIMURecordingIfNeeded()
                    }
                }
                .buttonStyle(.borderedProminent)
            }

            if let files = coordinator.lastExportedFiles {
                HStack(spacing: 12) {
                    ShareLink(item: files.csvURL) {
                        Label("导出 CSV (\(files.sampleCount))", systemImage: "square.and.arrow.up")
                    }
                    ShareLink(item: files.jsonlURL) {
                        Label("导出 JSONL", systemImage: "doc.text")
                    }
                }
                .font(.caption)
            }
        }
    }

    private var eventLogSection: some View {
        Section("5. 实时事件日志") {
            if coordinator.logs.isEmpty {
                Text("暂无事件")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(coordinator.logs.prefix(25)) { entry in
                    HStack(alignment: .top, spacing: 8) {
                        Text(entry.formattedTime)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(entry.message)
                            .font(.caption)
                    }
                }
            }
        }
    }

    private var primaryButtonTitle: String {
        switch coordinator.snapshot.phase {
        case .idle, .completed: return "开始 Stage 1 演示训练"
        case .ready: return "开始当前组"
        case .active: return "完成本组"
        case .rest: return "提前开始下一组"
        case .paused: return "恢复训练"
        }
    }

    private func phaseColor(_ phase: WorkoutPhase) -> Color {
        switch phase {
        case .active: return .green
        case .rest: return .cyan
        case .ready: return .yellow
        case .paused: return .orange
        case .idle, .completed: return .secondary
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.18))
            .foregroundStyle(color)
            .clipShape(Capsule())
    }

    private func formatSeconds(_ total: Int) -> String {
        String(format: "%d:%02d", total / 60, total % 60)
    }
}
