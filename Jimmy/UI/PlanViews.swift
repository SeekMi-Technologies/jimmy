import SwiftUI

struct PlanListView: View {
    @Bindable var coordinator: WorkoutCoordinator
    let onStartPlan: (WorkoutPlan) -> Void
    let onOpenCalibration: () -> Void
    let onOpenDebug: () -> Void

    @State private var editingPlan: WorkoutPlan?
    @State private var isCreatingNewPlan = false

    var body: some View {
        NavigationStack {
            Group {
                if coordinator.plans.isEmpty {
                    ContentUnavailableView {
                        Label("No Workout Plans", systemImage: "figure.strengthtraining.traditional")
                    } description: {
                        Text("Create a plan or try a short workout.")
                    } actions: {
                        VStack(spacing: 10) {
                            Button {
                                isCreatingNewPlan = true
                            } label: {
                                Label("New Plan", systemImage: "plus")
                                    .font(.headline)
                            }
                            .buttonStyle(.borderedProminent)

                            Button {
                                coordinator.loadStarterGymTestPlans()
                            } label: {
                                Label("Load 5 Gym Test Plans", systemImage: "tray.and.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } else {
                    List {
                        ForEach(coordinator.plans) { plan in
                            PlanRowCard(
                                plan: plan,
                                onStart: { onStartPlan(plan) },
                                onEdit: { editingPlan = plan }
                            )
                            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                            .listRowSeparator(.hidden)
                        }
                        .onDelete { offsets in
                            for idx in offsets {
                                coordinator.deletePlan(id: coordinator.plans[idx].id)
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Jimmy")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 12) {
                        Button(action: onOpenCalibration) {
                            Image(systemName: "airpods.gen4")
                        }
                        .accessibilityLabel("Gesture Calibration")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Menu {
                            Button("Dorm Test", systemImage: "figure.jumprope") {
                                onStartPlan(.dormTest)
                            }
                            Button("Home Test", systemImage: "house") {
                                onStartPlan(.homeTest)
                            }
                            Button("Load Starter Plans", systemImage: "tray.and.arrow.down") {
                                coordinator.loadStarterGymTestPlans()
                            }
                            Button("Debug Settings", systemImage: "slider.horizontal.3", action: onOpenDebug)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("More")

                        Button {
                            isCreatingNewPlan = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("New Plan")
                    }
                }
            }
            .sheet(isPresented: $isCreatingNewPlan) {
                PlanEditorView(
                    catalog: coordinator.catalog,
                    existingPlan: nil,
                    onSave: { coordinator.savePlan($0) }
                )
            }
            .sheet(item: $editingPlan) { plan in
                PlanEditorView(
                    catalog: coordinator.catalog,
                    existingPlan: plan,
                    onSave: { coordinator.savePlan($0) }
                )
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

private struct PlanRowCard: View {
    let plan: WorkoutPlan
    let onStart: () -> Void
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.name.isEmpty ? "Untitled Plan" : plan.name)
                        .font(.headline)
                    Text("\(plan.totalSets) sets · ~\(plan.estimatedMinutes) min")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit", action: onEdit)
                    .font(.subheadline)
                    .buttonStyle(.borderless)
            }

            if !plan.blocks.isEmpty {
                Text(plan.blocks.map(\.exerciseName).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Button(action: onStart) {
                Label("Start Workout", systemImage: "play.fill")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .disabled(plan.blocks.isEmpty)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 14))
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
                    if blocks.isEmpty {
                        Text("No exercises yet. Tap Add Exercise to browse the library.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(blocks.enumerated()), id: \.element.id) { idx, block in
                            Button {
                                editingBlockIndex = idx
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: block.symbolName)
                                        .foregroundStyle(.tint)
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 2) {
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
                    Text("Exercises (\(blocks.count))")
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
                            in: 10...1800,
                            step: 15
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
                                guard hasLoadedInitialLoad else { return }
                                if let val = Double(newValue), val > 0 {
                                    block.loadKg = val
                                } else {
                                    block.loadKg = nil
                                }
                            }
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
                }
            }
            .onAppear {
                if let load = block.loadKg, load > 0 {
                    loadText = load.formatted(.number.precision(.fractionLength(0...2)))
                }
                hasLoadedInitialLoad = true
            }
        }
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
