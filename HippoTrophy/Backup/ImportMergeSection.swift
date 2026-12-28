import SwiftUI

/// The file's exercise and the user's own of its name log different things:
/// one of them from now on, with the fields of both, unless the user wants
/// two.
struct ImportMergeSection: View {
    let plan: ImportPlan
    let item: ImportPlanner.ExerciseItem
    let target: ExerciseRecord
    @Binding var decisions: ImportDecisions

    @State private var isMapping = false

    var body: some View {
        Section {
            LabeledContent("Mine", value: describe(target))
            LabeledContent("File", value: describe(item.record))
            AnswerRow(title: "Merge into mine", isChosen: newName == nil) {
                if newName != nil { decisions.merges[item.id] = nil }
            }
            if newName == nil {
                Button {
                    isMapping = true
                } label: {
                    LabeledContent("Fields", value: mappingSummary)
                }
            }
            AnswerRow(title: "Import under another name", isChosen: newName != nil) {
                if newName == nil { decisions.merges[item.id] = .rename(plan.suggestedName(for: item, given: decisions)) }
            }
            if let newName {
                TextField("New name", text: Binding(get: { newName }, set: { decisions.merges[item.id] = .rename($0) }))
            }
        } header: {
            Text(item.record.name)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(newName == nil
                     ? "Yours gains the fields it lacks. Workouts from the file are logged under your exercise."
                     : "Both exercises exist afterwards. Merge them later from Settings if they turn out to be the same.")
                if let newName, let refusal = plan.refusal(of: newName, for: item, given: decisions) {
                    Text(refusal)
                        .foregroundStyle(.red)
                }
            }
        }
        .sheet(isPresented: $isMapping) {
            MergeMappingSheet(source: item.record, target: target, mapping: mapping) { decisions.merges[item.id] = .merge($0) }
        }
    }

    private var newName: String? {
        if case .rename(let name) = decisions.merges[item.id] { name } else { nil }
    }

    private var mapping: FieldMapping {
        if case .merge(let mapping) = decisions.merges[item.id] { mapping } else { .suggested(from: item.record, into: target) }
    }

    private func describe(_ record: ExerciseRecord) -> String {
        let fields = record.fields.map(\.label)
        let sets = record.tracksSets ? "sets" : "no sets"
        return fields.isEmpty ? sets : "\(sets) · \(fields.joined(separator: ", "))"
    }

    private var mappingSummary: String {
        let carried = mapping.destinations.values.filter { $0 == .newField }.count
        return "\(item.record.fields.count - carried) matched, \(carried) new"
    }
}

/// The field mapping for one merge, in a sheet of its own so the review list
/// does not have to hold every picker for every conflict at once.
private struct MergeMappingSheet: View {
    let source: ExerciseRecord
    let target: ExerciseRecord
    let onDone: (FieldMapping) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mapping: FieldMapping

    init(source: ExerciseRecord, target: ExerciseRecord, mapping: FieldMapping, onDone: @escaping (FieldMapping) -> Void) {
        self.source = source
        self.target = target
        self.onDone = onDone
        _mapping = State(initialValue: mapping)
    }

    var body: some View {
        NavigationStack {
            Form {
                FieldMappingView(source: source, target: target, mapping: $mapping)
            }
            .navigationTitle("Merge Fields")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onDone(mapping)
                        dismiss()
                    }
                    .disabled(problem != nil)
                }
            }
        }
    }

    private var problem: DefinitionMerge.Problem? {
        if case .failure(let problem) = DefinitionMerge.merge(source: source, into: target, mapping: mapping) {
            return problem
        }
        return nil
    }
}
