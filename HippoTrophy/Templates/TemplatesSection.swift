import SwiftUI
import SwiftData

/// How the start screen opens the editor: on something made for it, which
/// is inserted first and gone again on Cancel, or on a template that is
/// already there.
enum EditorOpening: Equatable {
    /// Made for the editor; `failure` is said when inserting it fails.
    case new(failure: String)
    case existing
}

/// The "Templates" section of the start screen: the shelf, the way to the
/// deleted templates, and everything the shelf's menus do. Opening the
/// editor is the start screen's, which owns it. Each time the screen comes
/// up, what has had its time is cleared away — see `TemplateShelf.tidyUp`.
struct TemplatesSection: View {
    /// Whether a workout can start: not while one is being trained.
    let canStart: Bool
    /// Opens the editor; the third is the planned workout a workout started
    /// from, which its Save uses up.
    let open: (WorkoutSession, EditorOpening, WorkoutSession?) -> Void

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query(filter: WorkoutSession.templates) private var templates: [WorkoutSession]
    @State private var renamingTemplate: WorkoutSession?
    @State private var templateName = ""
    @State private var pendingDeletion: WorkoutSession?
    @State private var showDeleted = false
    /// The template looked at before starting from it.
    @State private var previewing: WorkoutSession?
    /// Set by Start Workout in the preview, acted on once the preview has
    /// closed: the editor cannot cover the screen while the sheet still does.
    @State private var startAfterPreview: WorkoutSession?
    /// The template to plan a workout from, while the sheet asks for the day.
    @State private var planning: WorkoutSession?
    /// What the day was picked for, opened once that sheet has closed.
    @State private var openAfterPlanning: WorkoutSession?
    @State private var alertMessage = ""
    @State private var showAlert = false

    private var shelf: TemplateShelf { TemplateShelf(templates) }

    var body: some View {
        Section {
            TemplateShelfView(templates: shelf.templates, actions: actions)
                .sheet(isPresented: $showDeleted) {
                    RecentlyDeletedView()
                }
                .sheet(item: $previewing, onDismiss: startIfAsked) { template in
                    NavigationStack {
                        WorkoutDetailView(session: template, canStartWorkout: canStart) {
                            startAfterPreview = template
                            previewing = nil
                        }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { previewing = nil }
                            }
                        }
                    }
                }
                .sheet(item: $planning, onDismiss: openPlanned) { template in
                    PlanWorkoutSheet(templateName: template.name) { day in
                        openAfterPlanning = PlannedWorkouts.copy(of: template, on: day)
                        planning = nil
                    }
                }
                .alert(
                    "Rename \(renamingTemplate?.kindName ?? "Template")",
                    isPresented: Binding(get: { renamingTemplate != nil }, set: { if !$0 { renamingTemplate = nil } })
                ) {
                    TextField("Name", text: $templateName)
                    Button("Cancel", role: .cancel) { renamingTemplate = nil }
                    Button("Rename") { rename() }
                }
                .alert(
                    "Delete \"\(pendingDeletion?.name ?? "")\"?",
                    isPresented: Binding(get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }),
                    presenting: pendingDeletion
                ) { template in
                    Button("Delete", role: .destructive) { delete(template) }
                    Button("Cancel", role: .cancel) { pendingDeletion = nil }
                } message: { _ in
                    Text("You can restore it for \(Trash.days) days. After that it is deleted for good.")
                }
                .alert("Templates", isPresented: $showAlert) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(alertMessage)
                }
        } header: {
            header
        }
        .onAppear(perform: tidyUp)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { tidyUp() }
        }
        // The cards scroll in from the screen's edge, like the activity
        // graphs above.
        .listRowInsets(EdgeInsets())
        .listRowBackground(Color.clear)
        .listSectionMargins(.horizontal, 0)
        .listRowSeparator(.hidden)
    }

    /// The header carries the way to the deleted templates, there only
    /// when there are some.
    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Templates")
            Spacer(minLength: 8)
            if !shelf.deleted.isEmpty {
                Button {
                    showDeleted = true
                } label: {
                    Image(systemName: "trash")
                        .font(.footnote)
                        // More to hit than the small sign, without the
                        // header growing for it.
                        .padding(12)
                        .contentShape(.rect)
                        .padding(-12)
                }
                .accessibilityLabel("Recently Deleted")
            }
        }
        // The section has no margins of its own; the header keeps the list's.
        .padding(.horizontal, 16)
    }

    private var actions: TemplateShelfView.Actions {
        TemplateShelfView.Actions(
            start: { template in
                previewing = template
            },
            edit: { template in
                open(template, .existing, nil)
            },
            plan: { template in
                planning = template
            },
            rename: { template in
                templateName = template.name
                renamingTemplate = template
            },
            duplicate: { template in
                let copy = template.templateCopy(named: TemplateShelf.duplicateName(of: template.name))
                modelContext.insert(copy)
                withAnimation {
                    shelf.place(copy, after: template)
                }
                save("Could not duplicate template.")
            },
            delete: { template in
                pendingDeletion = template
            },
            move: { template, target in
                shelf.move(template, to: target)
            },
            finishMoving: {
                save("Could not reorder templates.")
            },
            create: {
                let template = WorkoutSession()
                template.isTemplate = true
                shelf.placeFirst(template)
                open(template, .new(failure: "Could not create template."), nil)
            }
        )
    }

    private func startIfAsked() {
        guard let template = startAfterPreview else { return }
        startAfterPreview = nil
        open(template.trainingCopy(dated: .now, in: modelContext), .new(failure: "Could not start workout."), template.plannedFor == nil ? nil : template)
    }

    private func openPlanned() {
        guard let planned = openAfterPlanning else { return }
        openAfterPlanning = nil
        shelf.placeFirst(planned)
        open(planned, .new(failure: "Could not plan workout."), nil)
    }

    private func delete(_ template: WorkoutSession) {
        withAnimation {
            shelf.delete(template, at: .now)
        }
        pendingDeletion = nil
        save("Could not delete template.")
    }

    private func tidyUp() {
        guard TemplateShelf.tidyUp(in: modelContext) else { return }
        save("Could not clear away old templates.")
    }

    /// A name left empty keeps the one there was: a template without one
    /// would be a blank card.
    private func rename() {
        defer { renamingTemplate = nil }
        let name = templateName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let template = renamingTemplate, !name.isEmpty else { return }
        template.name = name
        save("Could not rename template.")
    }

    private func save(_ fallbackMessage: String) {
        guard let failure = modelContext.save(reporting: fallbackMessage) else { return }
        alertMessage = failure
        showAlert = true
    }
}
