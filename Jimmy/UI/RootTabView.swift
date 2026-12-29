import SwiftUI

extension Color {
    static let pine = Color(red: 0.16, green: 0.35, blue: 0.28)
    static let paper = Color(red: 0.975, green: 0.973, blue: 0.96)
}

struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Color.pine.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 8))
            .foregroundStyle(.white)
    }
}

struct RootTabView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var coordinator: WorkoutCoordinator
    @State private var showDebugSheet = false
    @State private var showActiveWorkout = false
    @State private var day = Date()
    @State private var expanded = false
    @State private var draft: WorkoutPlan?
    @State private var showPlans = false
    @State private var activePlanID: UUID?
    private let calendar = Calendar.current

    private var isToday: Bool { calendar.isDateInToday(day) }

    private var plans: [WorkoutPlan] {
        coordinator.plans.filter { plan in
            guard let date = plan.scheduledDate else { return false }
            return calendar.isDate(day, inSameDayAs: date)
        }
    }

    private var selectedPlan: WorkoutPlan? {
        plans.first { $0.id == activePlanID } ?? plans.first
    }

    private var sessions: [WorkoutSessionSummary] {
        coordinator.history.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    TrainingCalendar(day: $day, expanded: $expanded, history: coordinator.history,
                                     scheduled: coordinator.plans.compactMap(\.scheduledDate))
                        .padding(.horizontal, -16)
                    Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.system(size: 32, weight: .bold))
                    if !sessions.isEmpty {
                        WorkoutHistoryView(coordinator: coordinator, sessions: sessions) { copy in
                            day = Date()
                            expanded = false
                            draft = copy
                        }
                    }
                    if let plan = selectedPlan {
                        planDetail(plan)
                    } else if isToday || day > Date() {
                        if sessions.isEmpty {
                            Text(coordinator.plans.isEmpty ? "No Workout Plans" : "No plan scheduled")
                                .foregroundStyle(.secondary)
                        }
                        if !coordinator.plans.isEmpty {
                            Button("Choose a Plan") { showPlans = true }.buttonStyle(PrimaryButton())
                        }
                        Button("New Plan") { draft = WorkoutPlan(name: "", blocks: []) }
                            .frame(minHeight: 48)
                    } else if sessions.isEmpty {
                        Text("Rest day").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .background(Color.paper)
            .safeAreaInset(edge: .bottom) {
                if isToday, let plan = selectedPlan {
                    Button("Start Workout") { coordinator.startWorkout(plan: plan) }
                        .buttonStyle(PrimaryButton())
                        .padding(.horizontal, 24).padding(.vertical, 8)
                        .background(Color.paper)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(isToday ? "Plans" : "Today") {
                        if isToday { showPlans = true }
                        else { day = Date(); expanded = false }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("New Plan") { draft = WorkoutPlan(name: "", blocks: []) }
                        Button("All Plans") { showPlans = true }
                        Button("Dorm Test") { draft = .dormTest }
                        Button("Home Test") { draft = .homeTest }
                        Button("Load Starter Plans") { coordinator.loadStarterGymTestPlans() }
                        Button("Debug Settings") { showDebugSheet = true }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }.accessibilityLabel("More")
                }
            }
        }
        .tint(.pine)
        .onAppear { coordinator.reconcileOnForeground() }
        .preferredColorScheme(.light)
        .sheet(item: $draft) { plan in
            PlanEditorView(catalog: coordinator.catalog, existingPlan: plan.blocks.isEmpty ? nil : plan) { saved in
                var scheduled = saved
                scheduled.scheduledDate = calendar.startOfDay(for: day)
                coordinator.savePlan(scheduled)
                activePlanID = saved.id
            }
        }
        .sheet(isPresented: $showPlans) {
            PlanListView(coordinator: coordinator) { plan in
                showPlans = false
                if plans.contains(where: { $0.id == plan.id }) {
                    activePlanID = plan.id
                } else {
                    draft = WorkoutPlan(name: plan.name, blocks: plan.blocks)
                }
            }
        }
        .sheet(isPresented: $showDebugSheet) { DebugSheetView(coordinator: coordinator) }
        .fullScreenCover(isPresented: $showActiveWorkout) {
            ActiveWorkoutView(coordinator: coordinator) { showActiveWorkout = false }
        }
        .alert("Save failed", isPresented: Binding(
            get: { coordinator.saveError != nil }, set: { if !$0 { coordinator.saveError = nil } }
        )) { Button("OK") {} } message: { Text(coordinator.saveError ?? "") }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { coordinator.reconcileOnForeground() }
        }
        .onChange(of: coordinator.snapshot.phase) { _, phase in
            if phase.primaryAction != nil { showActiveWorkout = true }
        }
    }

    private func planDetail(_ plan: WorkoutPlan) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if plans.count > 1 {
                Picker("Plan", selection: Binding(get: { plan.id }, set: { activePlanID = $0 })) {
                    ForEach(plans) { Text($0.name).tag($0.id) }
                }.pickerStyle(.menu)
            }
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    Text(plan.name).font(.title2.bold())
                    Text("\(plan.totalSets) sets · ~\(plan.estimatedMinutes) min")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit") { draft = plan }.frame(minWidth: 44, minHeight: 44)
            }
            ForEach(plan.blocks) { block in
                VStack(alignment: .leading, spacing: 8) {
                    Text(block.exerciseName).font(.system(size: 18, weight: .medium))
                    Text(block.summaryText).font(.system(size: 16)).foregroundStyle(.secondary)
                }
            }
        }
    }
}
