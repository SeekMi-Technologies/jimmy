import SwiftUI

@main
struct JimmyStep1App: App {
    @State private var test = RestTest()

    var body: some Scene {
        WindowGroup { ContentView(test: test) }
    }
}

struct ContentView: View {
    @Bindable var test: RestTest

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let state = test.state {
                        LabeledContent("Sets done", value: "\(state.setsDone)")
                        if let end = state.restEnd {
                            LabeledContent("Rest") { Text(end, style: .timer).monospacedDigit() }
                        }
                        Button("Done") { Task { await test.done(state.nextSetID, from: "app") } }
                        Button("End", role: .destructive) { Task { await test.end() } }
                    } else {
                        Picker("End sound", selection: $test.sound) {
                            ForEach(SoundOption.allCases, id: \.self) { Text($0.rawValue) }
                        }
                        Picker("Rest", selection: $test.restSeconds) {
                            ForEach([30, 60, 90], id: \.self) { Text("\($0)s") }
                        }
                        Button("Start") { Task { await test.start() } }
                    }
                }
                Section("Log") {
                    if !test.log.isEmpty {
                        ShareLink("Share log", item: test.log.joined(separator: "\n"))
                        Button("Clear log") { test.clearLog() }
                    }
                    ForEach(Array(test.log.enumerated().reversed()), id: \.offset) { Text($0.element).font(.caption) }
                }
            }
            .navigationTitle("Jimmy Test")
        }
    }
}
