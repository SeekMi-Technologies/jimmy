# Jimmy

I started Jimmy because reaching for a phone after every set to log reps or start a rest timer kept breaking our flow. I want a **hands-free, phone-free workout** where you put on your AirPods, start a plan, and train at your own pace with the music playing.

Our goal is to keep you in that flow state until the last rep. Jimmy should give you a brief cue when you need one and leave you with a complete workout log in Apple Health.

**Today**, the iPhone app guides you through a plan, times work and rest, and records a timeline. You still start each set and mark rep sets complete. Automatic rep counting and set detection are [the next experiment](#learning-to-follow-a-workout).

## Try a workout

Select today in the calendar. Open **More → Dorm Test**, then tap **Save → Start Workout** for a short workout with three sets.

1. Tap **Start** when ready. Hop in place for 30 seconds. The timer ends the set automatically.
2. Start the push-up set, do 20 reps, then tap **Done**.
3. Repeat for 20 bodyweight squats. Expand the session under today’s date to review each set and check its Apple Health status.

The Lock Screen Live Activity and Dynamic Island show workout progress. You can also use the Live Activity controls to advance a set or extend a rest. Tapping **Done** logs the displayed reps and load. Correct them during rest or later in the journal.

**To try rest gestures**, choose **Home Test** instead. When a rest timer ends, Jimmy asks if you’re ready. Nod to start the next set, or shake your head within six seconds to add 30 seconds. You can nod at any point during the extension. If you keep resting, Jimmy tracks the extra time. Use **Skip Set** on screen to skip. Active sets ignore head gestures, and double taps no longer control workouts.

## Trial and error

### How far could I get with the phone locked?

I put the timer and controls on the Lock Screen and Dynamic Island so a glance would be enough. On a real iPhone, motion recording continued in the background while the display sometimes fell a whole set behind. iOS rejected Live Activity updates when background audio was the only thing keeping the app running.

I switched to a HealthKit workout session, made timers follow their deadlines even when callbacks arrive late, and tied each button to the state that produced it. A stale **End Rest** button could previously start the next set. Now Jimmy ignores that tap. That made the screen a better fallback, but checking it after every set still broke the rhythm.

### Could a nod replace a button?

I tried double nods to advance the plan and side-to-side shakes to skip. I calibrated the axes for each person and added a 3D coach to demonstrate the motions. The hardest part was telling a deliberate command from the movement of the exercise itself.

During one workout, Jimmy started and finished a push-up set in **1.9 seconds** while I was still jumping rope. Later, it ended the entire session on the third pull-up of the final set. Recording stopped with it. I also saw the opposite problem when a small sideways movement caused Jimmy to miss a deliberate nod.

I removed nod calibration and the coach. Shaking was easier to spot, but looking to one side and back could trigger it. Repeating it throughout a workout felt awkward, so I limited shakes to a short window after a rest prompt.

### What if Jimmy asked first?

I considered a slow nod to request a prompt, then a second nod to confirm. That gave us two gestures for one button press. Letting Jimmy ask “Set done?” and listening for a nod or shake only briefly sounded easier. But when should it ask? A pause at the top of a push-up can mean you're catching your breath before the next rep. Asking every time would interrupt both the music and the set.

Siri and voice shortcuts would require speaking during a workout. I wanted to train quietly and keep Apple Music playing. The regular AirPods stem press already controls playback, and I couldn't assign it an independent workout action while preserving those controls.

### Could I feel two taps through the motion sensor?

I tried tapping the AirPod shell, then lightly tapping the stem. The motion sensor picked up two short spikes with a quiet gap between them. In one recording, all 1,633 samples came from the right ear. Taps on the right stood out clearly. Taps on the left barely registered. iOS supplies one ear's motion at a time and the source can change, so Jimmy now logs the source with every sample.

Fixed thresholds missed light taps. Lowering them admitted ordinary movement. I added a **Start** and **Stop** calibration that learns from the shape and spacing of a person's taps. I also checked how quickly motion settled between impacts. The tuned detector found 11 clear pairs and fired zero times across 18 comparison recordings. I used those recordings to tune it, so those numbers only describe the replay.

In use, misses and false triggers made us keep trying. Harder taps hurt. Even a perfect detector would have required **five double taps** for the three sets in Dorm Test. I dropped tapping as the long-term control scheme.

### Could a timer handle everything?

For 30 seconds of hops, the timer already knows when to finish. I considered pacing push-ups and squats with a beat, or starting each set after a fixed countdown. A countdown can expire while you're still getting into position. Twenty beats can pass while you're catching your breath. I wanted Jimmy to follow the pace I actually kept.

## Motion data and workout history

Jimmy records a timeline of work and rest intervals. With HealthKit authorization, it saves workouts that contain active time to Apple Health. Use **Check** on the calendar entry to compare the start, end and duration with Apple Health. If a save fails, you can retry there. When ending early, **Keep Local Only** saves the session on the phone.

During a workout, Jimmy records headphone motion locally. Open a saved session in the calendar to export CSV or JSONL. Each sample includes a timestamp, orientation, rotation rate, gravity, user acceleration, exercise label, set index, and source ear when available. AirPods 4 delivered about 50 samples per second in device tests. Use timestamps to account for gaps and changes in sample rate.

The exercise label and set index describe the app's state. For example, someone jumping rope between pull-up sets may appear under `rest` in the recording. This distinction matters when labeling data for training.

## Learning to follow a workout

Our first offline test used two push-up sets from one workout. I trained a simple classifier on one set and tested on the other, then swapped them. It kept both sets intact through pauses, but also mistook other movements for push-ups. I estimated the boundaries from motion traces. I still need synchronized video and workouts from different days to evaluate it.

The next step is a small [on-device motion model](docs/jimmy-data-collection-and-ml-pipeline.md) using Core ML. I want to answer two questions separately.

1. **What is the person doing?** Recognize jump rope, push-ups, pull-ups, squats, walking, resting, and transitions such as getting into position or stepping away. Count reps from the movement cycles.
2. **Where are they in the plan?** Use the planned exercise, rep target, and recent movement to interpret a pause. Holding the bar after three pull-ups should keep the set open. Dropping down and walking away is stronger evidence that the set is over. Timed sets can keep their countdown.

I'll run predictions silently through complete workouts before letting them change the plan. I'll compare them with video on held-out training days and measure premature endings, rep errors per set, time to detect a set ending, and manual corrections. **Done** stays available when Jimmy is unsure.

## Build and run

Use Xcode 26 or later on macOS. Jimmy targets iOS 26 or later and uses Swift 6.

1. Open `Jimmy.xcodeproj`. The project is checked in. To regenerate it from [project.yml](project.yml), run `xcodegen generate`.
2. Select the **Jimmy** scheme. Choose an iPhone simulator for the workout UI and simulated gestures, or an iPhone paired with AirPods 4 for real motion data.
3. For a physical device, select a signing team for **Jimmy** and **JimmyLiveActivity** under **Signing & Capabilities**. The app requires a team that can provision HealthKit. If you change the app bundle ID, update the extension ID to use the same prefix.
4. Press **Command-R**. Grant Motion & Fitness access for headphone tracking and Health access to save workouts.

### Run unit tests

Use an installed simulator name and runtime from `xcrun simctl list devices available`.

```bash
xcodebuild -project Jimmy.xcodeproj \
  -scheme Jimmy \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
  -only-testing:JimmyTests \
  test
```

## Project layout

- [Jimmy/Core](Jimmy/Core) contains the workout state machine, motion processing, audio cues, Live Activity updates, and HealthKit integration.
- [Jimmy/UI](Jimmy/UI) contains the plan editor, active workout, history, and calibration screens.
- [Jimmy/Storage](Jimmy/Storage) persists plans, history, and calibration profiles.
- [Shared](Shared) defines workout models, ActivityKit attributes, and App Intents shared with [JimmyLiveActivity](JimmyLiveActivity).
- [JimmyTests](JimmyTests) and [JimmyUITests](JimmyUITests) cover unit and simulator UI tests.
