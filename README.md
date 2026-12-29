# Jimmy

AirPods workout companion for iOS 26 — **hands-free audio cues, AirPods tap and shake controls, rest timers, and 60Hz IMU logging** without ever interrupting Apple Music or opening the microphone.

## Current Status: Stage 1 (Hardware, Audio & Keep-Alive Verification)

Design doc: [`docs/design-v2.md`](docs/design-v2.md)

### What Stage 1 Verifies
1. **Silent Audio Keep-Alive + Dynamic Ducking**: `UIBackgroundModes: audio` with a zero-amplitude PCM render loop (`.playback` + `.mixWithOthers`) keeping `CMHeadphoneMotionManager` alive for 45–60 min while locked, plus smooth `.duckOthers` cues over Apple Music (with A/B toggle for ducking release mode).
2. **AirPods 4 Head Gestures & Interruption Detection**: Double-tap the right AirPod to advance while it supplies motion, shake to skip in Ready, automatic timed completion, and auto-pause on headphone removal or incoming call.
3. **60Hz IMU Local Logging & Export**: Records `ts, pitch, roll, yaw, rx, ry, rz, gx, gy, gz, ax, ay, az, label, set_index, sensor_location` to local `.csv` and `.jsonl` files with one-tap `ShareLink` export.
4. **Live Activity & Siri App Intents**: Dynamic Island / Lock Screen Live Activity with fallback advance button, plus Siri `AppShortcutsProvider` intents (`AdvanceWorkoutIntent`, `AddRestTimeIntent`, `SkipExerciseIntent`).

## Quick Start (Xcode on macOS)

1. Open `Jimmy.xcodeproj` in Xcode 26+ (or regenerate with `xcodegen generate`).
2. Select both `Jimmy` and `JimmyLiveActivity` targets → **Signing & Capabilities** → pick your **Personal Team** (free Apple ID works for Stage 1–3; if bundle ID conflicts, change `com.seekmi.jimmy` and `com.seekmi.jimmy.liveactivity` to your own prefix).
3. Connect an iPhone running iOS 26+ paired with AirPods 4, select it as the run destination, and press **Run (`Cmd+R`)**.

## CLI Build & Unit Tests (iOS Simulator)

```bash
xcodebuild -project Jimmy.xcodeproj \
  -scheme Jimmy \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
  -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO \
  test
```

## Project Structure

- `Shared/` — Shared models (`WorkoutModels`), ActivityKit attributes (`JimmyActivityAttributes`), and Siri/LiveActivity `AppIntents` (`JimmyIntents`).
- `Jimmy/Core/` — `WorkoutStateMachine`, `AudioKeepAliveEngine`, `HeadphoneMotionEngine` (real + Simulator mock), `HeadGestureDetector`, `IMURecorder`, `LiveActivityManager`, `WorkoutCoordinator`.
- `Jimmy/UI/` — `Stage1ConsoleView` hardware verification console.
- `JimmyLiveActivity/` — Dynamic Island & Lock Screen Live Activity widget extension.
- `JimmyTests/` — Unit tests for state machine, gesture detector (including vibe rejection), and IMU recorder.
