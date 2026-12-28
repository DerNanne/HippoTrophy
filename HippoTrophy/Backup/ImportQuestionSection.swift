import SwiftUI

/// Asks whether an exercise of the file is the catalog's. Nothing is picked
/// beforehand: a guess here would be a value under the wrong title.
struct ImportQuestionSection: View {
    let question: ImportQuestion
    @Binding var answer: ImportQuestion.Answer?

    var body: some View {
        Section(question.name) {
            Text(question.text)
            AnswerRow(title: "Use the catalog exercise", detail: question.catalogText, isChosen: picked != nil) {
                if picked == nil { answer = question.catalogsAnswer }
            }
            if let picked {
                ForEach(question.fields.filter { $0.candidates.count > 1 }) { field in
                    Picker(field.label, selection: binding(field.id)) {
                        if picked[field.id] == nil { Text("Choose…").tag(String?.none) }
                        ForEach(question.candidates(for: field, given: picked), id: \.key) { candidate in
                            Text(candidate.label).tag(String?.some(candidate.key))
                        }
                    }
                }
            }
            AnswerRow(title: "Keep it as my own exercise", detail: question.ownText, isChosen: answer == .own) {
                answer = .own
            }
        }
    }

    private var picked: [ImportQuestion.FieldID: String]? {
        if case .catalog(let picked) = answer { picked } else { nil }
    }

    private func binding(_ field: ImportQuestion.FieldID) -> Binding<String?> {
        Binding(
            get: { picked?[field] },
            set: { key in
                guard var picked else { return }
                picked[field] = key
                answer = .catalog(picked)
            }
        )
    }
}
