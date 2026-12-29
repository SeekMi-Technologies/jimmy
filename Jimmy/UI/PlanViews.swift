import SwiftUI

struct PlanListView: View {
    @Bindable var coordinator: WorkoutCoordinator
    let select: (WorkoutPlan) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(coordinator.plans) { plan in
                    Button {
                        select(plan)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(plan.name).font(.headline)
                            Text(plan.blocks.map(\.exerciseName).joined(separator: " · "))
                                .font(.subheadline).foregroundStyle(.secondary)
                            if let date = plan.scheduledDate {
                                Text(date, style: .date).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
                .onDelete { offsets in
                    for id in offsets.map({ coordinator.plans[$0].id }) { coordinator.deletePlan(id: id) }
                }
                Button("New Plan") { select(WorkoutPlan(name: "", blocks: [])) }
            }
            .navigationTitle("Plans")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }
}

extension WorkoutPlan {
    static var dormTest: WorkoutPlan {
        WorkoutPlan(name: "Dorm Test", blocks: [
            ExerciseBlock(exerciseName: "Hops in Place", imuLabel: "hops_in_place", sets: 1,
                          kind: .timed, targetDuration: 30, restSeconds: 0),
            ExerciseBlock(exerciseName: "Push-Up", imuLabel: "push_up", sets: 1,
                          kind: .reps, targetReps: 20, restSeconds: 0),
            ExerciseBlock(exerciseName: "Bodyweight Squat", imuLabel: "squat", sets: 1,
                          kind: .reps, targetReps: 20, restSeconds: 0)
        ])
    }

    static var homeTest: WorkoutPlan {
        WorkoutPlan(name: "Home Test", blocks: [
            ExerciseBlock(exerciseName: "Push-Up", imuLabel: "push_up", sets: 3,
                          kind: .reps, targetReps: 5, restSeconds: 10),
            ExerciseBlock(exerciseName: "Jump Rope (Single-Under)", imuLabel: "jump_rope_single", sets: 2,
                          kind: .timed, targetDuration: 15, restSeconds: 10)
        ])
    }
}

struct PlanEditorView: View {
    let catalog: ExerciseCatalogProviding
    let existingPlan: WorkoutPlan?
    let onSave: (WorkoutPlan) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var blocks: [ExerciseBlock]
    @State private var showExercisePicker = false
    @State private var editingBlockIndex: Int?

    init(
        catalog: ExerciseCatalogProviding,
        existingPlan: WorkoutPlan?,
        onSave: @escaping (WorkoutPlan) -> Void
    ) {
        self.catalog = catalog
        self.existingPlan = existingPlan
        self.onSave = onSave
        _name = State(initialValue: existingPlan?.name ?? "")
        _blocks = State(initialValue: existingPlan?.blocks ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Plan Name") {
                    TextField("e.g. Upper Pull & Jump Rope", text: $name)
                }

                Section {
                    if !blocks.isEmpty {
                        ForEach(Array(blocks.enumerated()), id: \.element.id) { idx, block in
                            Button {
                                editingBlockIndex = idx
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(block.exerciseName)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        Text(block.summaryText)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                        .onMove { from, to in
                            blocks.move(fromOffsets: from, toOffset: to)
                        }
                        .onDelete { offsets in
                            blocks.remove(atOffsets: offsets)
                        }
                    }

                    Button {
                        showExercisePicker = true
                    } label: {
                        Label("Add Exercise", systemImage: "plus.circle.fill")
                    }
                } header: {
                    HStack {
                        Text("Exercises (\(blocks.count))")
                        Spacer()
                        if blocks.count > 1 { EditButton() }
                    }
                }
            }
            .navigationTitle(existingPlan == nil ? "New Plan" : "Edit Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let plan = WorkoutPlan(
                            id: existingPlan?.id ?? UUID(),
                            name: cleanName.isEmpty ? "My Workout" : cleanName,
                            blocks: blocks,
                            createdAt: existingPlan?.createdAt ?? Date(),
                            updatedAt: Date()
                        )
                        onSave(plan)
                        dismiss()
                    }
                    .disabled(blocks.isEmpty)
                }
            }
            .sheet(isPresented: $showExercisePicker) {
                ExercisePickerView(catalog: catalog) { template in
                    blocks.append(template.makeBlock())
                }
            }
            .sheet(isPresented: Binding(
                get: { editingBlockIndex != nil },
                set: { if !$0 { editingBlockIndex = nil } }
            )) {
                if let idx = editingBlockIndex, blocks.indices.contains(idx) {
                    BlockConfigSheet(block: $blocks[idx])
                }
            }
        }
    }
}

private struct BlockConfigSheet: View {
    @Binding var block: ExerciseBlock
    @Environment(\.dismiss) private var dismiss
    @State private var loadText: String = ""
    @State private var hasLoadedInitialLoad = false

    private var invalidWeight: Bool { SetLog.parseWeight(loadText) == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Exercise") {
                    HStack {
                        Image(systemName: block.symbolName)
                            .foregroundStyle(.tint)
                        Text(block.exerciseName)
                            .font(.headline)
                    }
                    Picker("Mode", selection: $block.kind) {
                        ForEach(ExerciseKind.allCases, id: \.self) { kind in
                            Text(kind.displayTitle).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: block.kind) { _, newKind in
                        if newKind == .reps && block.targetReps == nil {
                            block.targetReps = 10
                        } else if newKind == .timed && block.targetDuration == nil {
                            block.targetDuration = 60
                        }
                    }
                }

                Section("Volume & Rest") {
                    Stepper("Sets: \(block.sets)", value: $block.sets, in: 1...20)

                    if block.kind == .reps {
                        Stepper(
                            "Target: \(block.targetReps ?? 10) reps",
                            value: Binding(
                                get: { block.targetReps ?? 10 },
                                set: { block.targetReps = $0 }
                            ),
                            in: 1...100
                        )
                    } else {
                        Stepper(
                            "Duration: \(block.targetDuration ?? 60)s",
                            value: Binding(
                                get: { block.targetDuration ?? 60 },
                                set: { block.targetDuration = $0 }
                            ),
                            in: 5...1800,
                            step: 5
                        )
                    }

                    HStack {
                        Text("Added Weight (kg)")
                        Spacer()
                        TextField("Bodyweight", text: $loadText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 100)
                            .onChange(of: loadText) { _, newValue in
                                guard hasLoadedInitialLoad, let value = SetLog.parseWeight(newValue) else { return }
                                block.loadKg = value > 0 ? value : nil
                            }
                    }
                    if invalidWeight {
                        Text("Enter a weight in kg or clear the field for bodyweight.")
                            .font(.footnote)
                    }

                    Stepper("Rest: \(block.restSeconds)s", value: $block.restSeconds, in: 0...300, step: 15)
                        .onChange(of: block.restSeconds) { _, newVal in
                            block.transitionRestSeconds = newVal
                        }
                }
            }
            .navigationTitle("Configure Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(invalidWeight)
                }
            }
            .onAppear {
                if let load = block.loadKg, load > 0 {
                    loadText = load.formatted(.number.grouping(.never))
                }
                hasLoadedInitialLoad = true
            }
        }
        .interactiveDismissDisabled(invalidWeight)
        .presentationDetents([.medium])
    }
}

struct ExercisePickerView: View {
    let catalog: ExerciseCatalogProviding
    let onSelect: (ExerciseTemplate) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""
    @State private var selectedGroup: String?
    @State private var showCustomSheet = false

    private var filtered: [ExerciseTemplate] {
        catalog.search(query: searchText, group: selectedGroup)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        GroupChip(title: "All", isSelected: selectedGroup == nil) {
                            selectedGroup = nil
                        }
                        ForEach(catalog.groups, id: \.self) { group in
                            GroupChip(title: group, isSelected: selectedGroup == group) {
                                selectedGroup = (selectedGroup == group) ? nil : group
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }

                List(filtered) { template in
                    Button {
                        onSelect(template)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: template.symbolName)
                                .font(.title3)
                                .foregroundStyle(.tint)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                Text("\(template.group) · \(template.equipment.capitalized) · \(template.defaultKind.displayTitle)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(.tint)
                        }
                    }
                }
                .listStyle(.plain)
            }
            .searchable(text: $searchText, prompt: "Search exercises (e.g. pull-up, squat, rope)")
            .navigationTitle("Exercise Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCustomSheet = true
                    } label: {
                        Label("Custom", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showCustomSheet) {
                CustomExerciseSheet { custom in
                    onSelect(custom)
                    dismiss()
                }
            }
        }
    }
}

private struct GroupChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.bold())
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color(.secondarySystemBackground))
                .foregroundStyle(isSelected ? .white : .primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct CustomExerciseSheet: View {
    let onCreate: (ExerciseTemplate) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var kind: ExerciseKind = .reps
    @State private var target = 10
    @State private var restSeconds = 90

    var body: some View {
        NavigationStack {
            Form {
                Section("Custom Exercise") {
                    TextField("Exercise name", text: $name)
                    Picker("Mode", selection: $kind) {
                        ForEach(ExerciseKind.allCases, id: \.self) { k in
                            Text(k.displayTitle).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                    Stepper(
                        kind == .reps ? "Default target: \(target) reps" : "Default duration: \(target)s",
                        value: $target,
                        in: 1...600,
                        step: kind == .reps ? 1 : 15
                    )
                    Stepper("Default rest: \(restSeconds)s", value: $restSeconds, in: 0...300, step: 15)
                }
            }
            .navigationTitle("Custom Exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let label = BundledExerciseCatalog.normalizeIMULabel(clean)
                        let template = ExerciseTemplate(
                            id: "custom_\(UUID().uuidString.prefix(8))",
                            name: clean,
                            imuLabel: label,
                            group: "Custom",
                            equipment: "custom",
                            defaultKind: kind,
                            defaultTarget: target,
                            defaultRestSeconds: restSeconds,
                            symbolName: kind == .timed ? "timer" : "figure.strengthtraining.traditional",
                            supportsLoad: true
                        )
                        onCreate(template)
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
