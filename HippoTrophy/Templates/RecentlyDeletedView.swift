import SwiftUI
import SwiftData

/// The deleted templates, each with the days it has left: it can come back
/// to the shelf, first in line, or go for good at once. Only what cannot be
/// taken back asks first. A planned workout keeps its badge here, so it is told
/// apart from the template it was made of.
struct RecentlyDeletedView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(filter: WorkoutSession.templates) private var templates: [WorkoutSession]
    @State private var pendingDeletion: WorkoutSession?
    @State private var confirmsDeletingAll = false
    @State private var alertMessage = ""
    @State private var showAlert = false

    private var shelf: TemplateShelf { TemplateShelf(templates) }

    var body: some View {
        let deleted = shelf.deleted
        NavigationStack {
            List {
                Section {
                    ForEach(deleted) { template in
                        row(template)
                    }
                } footer: {
                    if !deleted.isEmpty {
                        Text("Deleted templates stay here for \(Trash.days) days. After that they are deleted for good.")
                    }
                }
            }
            .overlay {
                if deleted.isEmpty {
                    ContentUnavailableView("No Deleted Templates", systemImage: "trash")
                }
            }
            .navigationTitle("Recently Deleted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Delete All", role: .destructive) {
                        confirmsDeletingAll = true
                    }
                    .tint(.red)
                    .disabled(deleted.isEmpty)
                }
            }
            .alert(
                "Delete \"\(pendingDeletion?.name ?? "")\" for good?",
                isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
                presenting: pendingDeletion
            ) { template in
                Button("Delete", role: .destructive) { deleteForGood([template]) }
                Button("Cancel", role: .cancel) { pendingDeletion = nil }
            } message: { _ in
                Text("This cannot be undone. Workouts started from it stay as they are.")
            }
            .alert("Delete \(CountFormat.text(deleted.count, "template", "templates")) for good?", isPresented: $confirmsDeletingAll) {
                Button("Delete All", role: .destructive) { deleteForGood(deleted) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This cannot be undone. Workouts started from them stay as they are.")
            }
            .alert("Templates", isPresented: $showAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
        }
    }

    private func row(_ template: WorkoutSession) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(template.name)
                    .font(.headline)
                if let day = template.plannedFor {
                    PlannedDayBadge(day: day)
                }
                if !template.exercises.isEmpty {
                    Text(TemplateShelf.exerciseLine(of: template))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if let deletedAt = template.deletedAt {
                    Text(Trash.text(daysLeft: Trash.daysLeft(since: deletedAt)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button {
                    restore(template)
                } label: {
                    Label("Restore", systemImage: "arrow.uturn.backward")
                }
                Button(role: .destructive) {
                    pendingDeletion = template
                } label: {
                    Label("Delete Now", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
            }
            .accessibilityLabel("Template Actions")
        }
        .swipeActions(edge: .trailing) {
            // No destructive role: the row would leave before the question
            // is answered.
            Button("Delete Now") {
                pendingDeletion = template
            }
            .tint(.red)
            Button("Restore") {
                restore(template)
            }
            .tint(.accentColor)
        }
    }

    private func restore(_ template: WorkoutSession) {
        withAnimation {
            shelf.restore(template, on: .now)
        }
        save("Could not restore template.")
    }

    private func deleteForGood(_ templates: [WorkoutSession]) {
        withAnimation {
            templates.forEach(modelContext.delete)
        }
        pendingDeletion = nil
        save("Could not delete template.")
    }

    private func save(_ fallbackMessage: String) {
        guard let failure = modelContext.save(reporting: fallbackMessage) else { return }
        alertMessage = failure
        showAlert = true
    }
}
