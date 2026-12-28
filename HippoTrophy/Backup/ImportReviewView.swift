import SwiftUI

/// What the import does with the exercises of the file that are not simply
/// new or the same: what the user has to say first, and below it what
/// happens to the rest, each with the answer that is taken unless another is
/// picked.
struct ImportReviewView: View {
    let plan: ImportPlan
    let selection: ImportSelection
    @Binding var decisions: ImportDecisions
    let onImport: () -> Void

    /// Read here once a change, not for every row.
    var body: some View {
        let questions = plan.questions(with: selection, given: decisions)
        let open = questions.filter { !$0.isSettled(by: decisions.answers[$0.id]) }
        let items = plan.openItems(with: selection)

        List {
            ForEach(questions) { question in
                ImportQuestionSection(question: question, answer: $decisions.answers[question.id])
            }
            ForEach(items) { item in
                switch item.outcome {
                case .review(_, let differences):
                    reviewSection(item, differences: differences)
                case .catalog(_, let differences):
                    catalogSection(item, differences: differences)
                case .own(let local, let misfit):
                    settledSection(
                        item, why: misfit.text(name: local.record.name, isCatalogs: true),
                        what: "It comes in as an exercise of your own, next to the catalog's."
                    )
                case .another(let local, let misfit):
                    settledSection(
                        item, why: misfit.text(name: local.record.name, isCatalogs: false),
                        what: "It comes in as \"\(plan.nextName(for: item))\"."
                    )
                case .merge(let local):
                    ImportMergeSection(plan: plan, item: item, target: local.record, decisions: $decisions)
                case .add, .same, .question:
                    EmptyView()
                }
            }
        }
        .navigationTitle("Review")
        .navigationSubtitle(open.isEmpty ? "" : "\(CountFormat.text(open.count, "exercise", "exercises")) to decide")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Import", action: onImport)
                    .disabled(!open.isEmpty || items.contains { refusal(for: $0) != nil })
            }
        }
    }

    /// Why the name typed for an exercise does not do, nil when there is none
    /// or it does.
    private func refusal(for item: ImportPlanner.ExerciseItem) -> String? {
        guard case .rename(let name) = decisions.merges[item.id] else { return nil }
        return plan.refusal(of: name, for: item, given: decisions)
    }

    // MARK: - Nothing to answer

    private func settledSection(_ item: ImportPlanner.ExerciseItem, why: String, what: String) -> some View {
        Section(item.record.name) {
            VStack(alignment: .leading, spacing: 4) {
                Text(what)
                Text(why)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - The catalog's, filed otherwise

    private func catalogSection(_ item: ImportPlanner.ExerciseItem, differences: [ImportPlanner.Difference]) -> some View {
        let keepsOwn = decisions.keepsOwn.contains(item.id)
        return Section {
            ForEach(differences, id: \.self) { difference in
                // Stacked, not trailing: a muscle filing is long, and
                // two wrapped lines side by side did not line up.
                VStack(alignment: .leading, spacing: 4) {
                    Text(title(for: difference))
                    Group {
                        Text("Catalog: \(mine(difference))")
                        Text("File: \(theirs(difference))")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            AnswerRow(title: "Use the catalog exercise", isChosen: !keepsOwn) { decisions.keepsOwn.remove(item.id) }
            AnswerRow(title: "Keep it as my own exercise", isChosen: keepsOwn) { decisions.keepsOwn.insert(item.id) }
        } header: {
            Text(item.record.name)
        } footer: {
            Text(keepsOwn
                 ? "Becomes one of My Exercises with the file's details, and the file's workouts are logged under it. The catalog exercise stays as it is."
                 : "The file's workouts are logged under the catalog exercise; its details stay the catalog's.")
        }
    }

    // MARK: - Same exercise, different details

    @ViewBuilder
    private func reviewSection(_ item: ImportPlanner.ExerciseItem, differences: [ImportPlanner.Difference]) -> some View {
        ForEach(differences, id: \.self) { difference in
            Section {
                // A row each, so either can be tapped back to: one picker
                // spread over a single row took every tap as the same choice.
                choice("Mine: \(mine(difference))", side: .mine, item.id, difference)
                choice("File: \(theirs(difference))", side: .file, item.id, difference)
            } header: {
                Text("\(item.record.name) · \(title(for: difference))")
            } footer: {
                if difference == differences.last {
                    Text("The same exercise on both sides; pick which \(differences.count == 1 ? "value" : "values") it keeps.")
                }
            }
        }
    }

    private func choice(_ text: String, side: ImportDecisions.Side, _ exercise: ExerciseIdentity, _ difference: ImportPlanner.Difference) -> some View {
        AnswerRow(title: text, isChosen: decisions.side(for: exercise, difference) == side) {
            decisions.attributes[exercise, default: [:]][difference] = side
        }
    }

    private func title(for difference: ImportPlanner.Difference) -> String {
        switch difference {
        case .category: return "Category"
        case .muscles: return "Muscle groups"
        case .sides: return "Sides"
        case .assistance: return "Assistance"
        case .fieldOrder: return "Order of fields"
        }
    }

    private func mine(_ difference: ImportPlanner.Difference) -> String {
        switch difference {
        case .category(let local, _): return local.isEmpty ? "None" : local
        case .muscles(let local, _): return muscleText(local)
        case .sides(let local, _): return local.title
        case .assistance(let local, _): return assistanceText(local)
        case .fieldOrder(let local, _): return local.joined(separator: ", ")
        }
    }

    private func theirs(_ difference: ImportPlanner.Difference) -> String {
        switch difference {
        case .category(_, let file): return file.isEmpty ? "None" : file
        case .muscles(_, let file): return muscleText(file)
        case .sides(_, let file): return file.title
        case .assistance(_, let file): return assistanceText(file)
        case .fieldOrder(_, let file): return file.joined(separator: ", ")
        }
    }

    private func assistanceText(_ offered: Bool) -> String {
        offered ? "Can be assisted" : "Never assisted"
    }

    private func muscleText(_ filing: MuscleFiling) -> String {
        let names = { (raw: [String]) in raw.compactMap(MuscleGroup.from(raw:)).map(\.displayName) }
        let primary = names(filing.primary)
        let secondary = names(filing.secondary)
        guard !primary.isEmpty || !secondary.isEmpty else { return "None" }
        let main = primary.joined(separator: ", ")
        guard !secondary.isEmpty else { return main }
        return (main.isEmpty ? "" : main + "; ") + "secondary: " + secondary.joined(separator: ", ")
    }
}

/// One of several answers, each a row of its own: one picker spread over a
/// single row took every tap as the same choice.
struct AnswerRow: View {
    let title: String
    var detail: String?
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                    if let detail {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if isChosen {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .fontWeight(.semibold)
                }
            }
            .contentShape(Rectangle())
        }
        .tint(.primary)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}
