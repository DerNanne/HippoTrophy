import SwiftData
import SwiftUI

/// Settings → Apple Health → Import Workouts: what was recorded there and is
/// not here, to pick from. Each row says what will become of it.
struct HealthImportView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var model = HealthImportModel()

    private var runningID: UUID? { RunningWorkoutCenter.shared.running?.sessionID }

    var body: some View {
        content
            .navigationTitle("Import Workouts")
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.load(into: modelContext, runningID: runningID) }
            .alert(
                "Import Finished",
                isPresented: Binding(get: { model.outcome != nil }, set: { if !$0 { model.outcome = nil } }),
                presenting: model.outcome
            ) { _ in
                Button("OK") {}
            } message: { outcome in
                Text(outcome.text)
            }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .reading:
            ProgressView("Reading Apple Health…")
        case .failed(let message):
            ContentUnavailableView {
                Label("Import Failed", systemImage: "exclamationmark.triangle.fill")
            } description: {
                Text(message)
            } actions: {
                Button("Try Again") { reload() }
            }
        case .importing(let done, let total):
            ProgressView(value: Double(done), total: Double(total)) {
                Text("Importing \(done + 1) of \(total)…")
            }
            .padding(40)
        case .ready where model.plan.rows.isEmpty:
            // Health never says that reading was refused, so this says both.
            ContentUnavailableView {
                Label("Nothing to Import", systemImage: "heart.text.square")
            } description: {
                Text("Either every workout in Apple Health is here already, or HippoTrophy may not read them. To allow it, open the Health app: your picture, then Apps, then HippoTrophy.")
            }
        case .ready:
            list
        }
    }

    private var list: some View {
        List {
            Section {
                Picker("Show", selection: $model.filter) {
                    ForEach(model.plan.filters, id: \.self) { filter in
                        Text("\(filter.title) (\(model.plan.rows(in: filter).count))").tag(filter)
                    }
                }
                Button(model.isAllPicked ? "Deselect All" : "Select All") { model.toggleAll() }
                    .disabled(model.plan.selectable(in: model.filter).isEmpty)
            } footer: {
                Text(footer)
            }
            ForEach(model.plan.months(in: model.filter)) { month in
                Section(month.id.formatted(.dateTime.month(.wide).year())) {
                    ForEach(month.rows) { row in
                        HealthImportRow(row: row, model: model)
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !model.picked.isEmpty {
                Button {
                    Task {
                        await model.importPicked(into: modelContext, runningID: runningID)
                        if model.outcome != nil { SyncCenter.shared.syncInBackground(.automatic, in: modelContext) }
                    }
                } label: {
                    Text("Import \(CountFormat.text(model.picked.count, "Workout", "Workouts"))")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.glassProminent)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
    }

    private var footer: String {
        let copied = "Copied once, with heart rate and calories. Nothing in Apple Health changes."
        guard model.filter == .all, model.plan.rows.contains(where: \.bringsNothingLogged) else { return copied }
        return copied + " Strength training you did not log here would come in without exercises, so Select All leaves it out. Show only Strength Training to select it all."
    }

    private func reload() {
        Task { await model.load(into: modelContext, runningID: runningID) }
    }
}

extension HealthImportPlan.Filter {
    var title: String {
        switch self {
        case .all: "All"
        case .activity(let activity): activity.title
        case .unsupported: "Not Supported Yet"
        }
    }
}

extension HealthImporter.Outcome {
    /// `3 workouts added, 1 workout updated.`
    var text: String {
        let parts = [
            created > 0 ? "\(CountFormat.text(created, "workout", "workouts")) added" : nil,
            updated > 0 ? "\(CountFormat.text(updated, "workout", "workouts")) updated" : nil,
        ]
        return parts.compactMap(\.self).joined(separator: ", ") + "."
    }
}

#Preview {
    NavigationStack { HealthImportView() }
        .modelContainer(for: AppSchema.models, inMemory: true)
}
