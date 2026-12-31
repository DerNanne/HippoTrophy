import SwiftUI

/// Plans an interval training: warm-up, a block of intervals and how often it
/// repeats, cool-down. The editor lays the sets out by it.
struct IntervalPlanSheet: View {
    let exerciseName: String
    /// The level or the incline, where the exercise has one to set.
    let settingLabel: String?
    /// Whether the exercise has a field for the heart rate to train at.
    let takesTarget: Bool
    let onSave: (IntervalPlan) -> Void

    @State private var plan: IntervalPlan
    @State private var pickedStep: StepID?
    @Environment(\.dismiss) private var dismiss

    /// Which step's duration is being picked.
    private enum StepID: Hashable, Identifiable {
        case warmUp
        case block(Int)
        case coolDown

        var id: Self { self }
    }

    init(plan: IntervalPlan, exerciseName: String, settingLabel: String?, takesTarget: Bool, onSave: @escaping (IntervalPlan) -> Void) {
        self.exerciseName = exerciseName
        self.settingLabel = settingLabel
        self.takesTarget = takesTarget
        self.onSave = onSave
        _plan = State(initialValue: plan)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Warm-Up", isOn: isOn(\.warmUp, standard: IntervalPlan.standardWarmUp))
                    if let step = plan.warmUp { valueRow(step, .warmUp) }
                }

                Section {
                    ForEach(Array(plan.block.enumerated()), id: \.offset) { index, step in
                        intervalRow(step, index)
                    }
                    .onDelete { offsets in
                        plan.block.remove(atOffsets: offsets)
                    }
                    .onMove { source, destination in
                        plan.block.move(fromOffsets: source, toOffset: destination)
                    }
                    .deleteDisabled(plan.block.count < 2)
                    Button {
                        // The last one's opposite is what mostly comes next.
                        let isHard = plan.block.last.flatMap { IntervalIntensity(text: $0.intensity) }.map { $0.rank > 0 } ?? false
                        plan.block.append(isHard ? IntervalPlan.standard.block[1] : IntervalPlan.standard.block[0])
                    } label: {
                        Label("Add Interval", systemImage: "plus")
                    }
                    .disabled(plan.block.count >= IntervalPlan.maxSteps)
                } header: {
                    Text("Each Round")
                } footer: {
                    if plan.block.count > 1 { Text("Swipe to delete, hold to move.") }
                }

                Section {
                    Stepper(value: $plan.rounds, in: IntervalPlan.roundChoices) {
                        LabeledContent("Rounds") { Text("\(plan.rounds)").monospacedDigit() }
                    }
                }

                Section {
                    Toggle("Cool-Down", isOn: isOn(\.coolDown, standard: IntervalPlan.standardCoolDown))
                    if let step = plan.coolDown { valueRow(step, .coolDown) }
                }

                Section {
                    LabeledContent("Total") { Text(DurationFormat.text(forSeconds: plan.totalSeconds)).monospacedDigit() }
                } footer: {
                    if plan.phases.contains(where: { $0.seconds == nil }) {
                        Text("An interval without a duration goes on until you tap Skip.")
                    }
                }
            }
            // The number pad has no key to put it away, and covers the rounds.
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle(exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(plan)
                        dismiss()
                    }
                }
            }
            .sheet(item: $pickedStep) { id in
                DurationPickerSheet(title: "Duration", totalSeconds: seconds(of: id))
                    .presentationDetents([.height(380)])
            }
        }
    }

    // MARK: - Rows

    private func intervalRow(_ step: IntervalPlan.Step, _ index: Int) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(IntervalPhase.color(of: step.intensity))
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Picker("Intensity", selection: Binding(
                    get: { self.step(.block(index))?.intensity ?? "" },
                    set: { intensity in change(.block(index)) { $0.intensity = intensity } }
                )) {
                    ForEach(IntervalIntensity.choices) { Text($0.rawValue).tag($0.rawValue) }
                    // A word of the user's own, typed in the web app.
                    if !IntervalIntensity.choices.contains(where: { $0.rawValue == step.intensity }) {
                        Text(step.intensity.isEmpty ? "None" : step.intensity).tag(step.intensity)
                    }
                }
                .labelsHidden()
                .tint(.primary)
                .fixedSize()
                Spacer(minLength: 0)
                values(step, .block(index))
            }
            targetLine(.block(index))
        }
        // Or the line below would start at the duration.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    private func valueRow(_ step: IntervalPlan.Step, _ id: StepID) -> some View {
        VStack(spacing: 8) {
            HStack {
                Text("Duration")
                Spacer(minLength: 0)
                values(step, id)
            }
            targetLine(id)
        }
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
    }

    /// The heart rate to train at, on a line of its own: beside the level and
    /// the duration the narrowest phone has no room for it.
    @ViewBuilder
    private func targetLine(_ id: StepID) -> some View {
        if takesTarget {
            HStack(spacing: 10) {
                Image(systemName: "heart")
                    .font(.footnote)
                    .frame(width: 10)
                    .accessibilityHidden(true)
                Text("Target Heart Rate")
                    .font(.subheadline)
                Spacer(minLength: 0)
                TextField("bpm", value: Binding(
                    get: { self.step(id)?.target },
                    set: { target in change(id) { $0.target = target.flatMap { $0 > 0 ? $0 : nil } } }
                ), format: .number.grouping(.never))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.center)
                .foregroundStyle(.primary)
                .frame(width: 68, height: 34)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
                .accessibilityLabel("Target heart rate")
            }
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func values(_ step: IntervalPlan.Step, _ id: StepID) -> some View {
        if let settingLabel {
            TextField(settingLabel, value: Binding(
                get: { self.step(id)?.setting },
                set: { setting in change(id) { $0.setting = setting } }
            ), format: .number.grouping(.never))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.center)
            .frame(width: 84, height: 34)
            .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
            .accessibilityLabel(settingLabel)
        }
        Button {
            pickedStep = id
        } label: {
            Text(step.seconds > 0 ? DurationFormat.text(forSeconds: step.seconds) : "No End")
                .monospacedDigit()
                .frame(minWidth: 60, minHeight: 34)
                .padding(.horizontal, 4)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Duration")
        .accessibilityValue(step.seconds > 0 ? DurationFormat.text(forSeconds: step.seconds) : "No End")
    }

    // MARK: - Reaching a step

    private func step(_ id: StepID) -> IntervalPlan.Step? {
        switch id {
        case .warmUp: return plan.warmUp
        case .block(let index): return plan.block.indices.contains(index) ? plan.block[index] : nil
        case .coolDown: return plan.coolDown
        }
    }

    private func change(_ id: StepID, _ edit: (inout IntervalPlan.Step) -> Void) {
        guard var step = step(id) else { return }
        edit(&step)
        switch id {
        case .warmUp: plan.warmUp = step
        case .block(let index): plan.block[index] = step
        case .coolDown: plan.coolDown = step
        }
    }

    private func seconds(of id: StepID) -> Binding<Int?> {
        Binding(
            get: { step(id).flatMap { $0.seconds > 0 ? $0.seconds : nil } },
            set: { seconds in change(id) { $0.seconds = seconds ?? 0 } }
        )
    }

    private func isOn(_ step: WritableKeyPath<IntervalPlan, IntervalPlan.Step?>, standard: IntervalPlan.Step) -> Binding<Bool> {
        Binding(
            get: { plan[keyPath: step] != nil },
            set: { isOn in withAnimation { plan[keyPath: step] = isOn ? standard : nil } }
        )
    }
}
