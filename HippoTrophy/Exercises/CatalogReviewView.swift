import SwiftUI
import SwiftData

/// My Exercises next to the catalog, one at a time: for each, move it to the
/// catalog exercise it really is, keep it as the user's own, or delete it.
/// What fits where is `CatalogMigration`'s to decide; this only asks.
struct CatalogReviewView: View {
    @Query(sort: \ExerciseDefinition.orderIndex) private var definitions: [ExerciseDefinition]
    @AppStorage(SettingsKey.keptOwnExercises) private var keptStored = ""

    private var kept: Set<UUID> { KeptOwnExercises(stored: keptStored).ids }

    private var own: [ExerciseDefinition] {
        definitions.filter { !$0.isCatalog }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let open = CatalogReview.open(in: definitions, kept: kept)
        let others = own.filter { definition in !kept.contains(definition.id) && !open.contains { $0.id == definition.id } }
        let keptOnes = own.filter { kept.contains($0.id) }

        List {
            if own.isEmpty {
                Section {
                    Text("All your exercises are catalog exercises.")
                        .foregroundStyle(.secondary)
                }
            }
            section("Might Be in the Catalog", open, footer: "A catalog exercise logs the same kinds of values.")
            section("Others", others, footer: nil)
            section("Kept as Mine", keptOnes, footer: nil)
        }
        .navigationTitle("Review My Exercises")
    }

    @ViewBuilder
    private func section(_ title: String, _ definitions: [ExerciseDefinition], footer: String?) -> some View {
        if !definitions.isEmpty {
            Section {
                ForEach(definitions) { definition in
                    NavigationLink {
                        CatalogReviewDetailView(definition: definition)
                    } label: {
                        ExerciseDefinitionRow(definition: definition, amongCatalog: false)
                    }
                }
            } header: {
                Text(title)
            } footer: {
                if let footer { Text(footer) }
            }
        }
    }
}

/// What the exercise list and the review ask about the own exercises.
@MainActor
enum CatalogReview {
    /// The own exercises still open for the review, by name: not kept, and
    /// able to move to some catalog exercise — see `CatalogMigration.isOpen`.
    /// The review's first section, and what the menu's dot counts.
    static func open(in definitions: [ExerciseDefinition], kept: Set<UUID>) -> [ExerciseDefinition] {
        let catalog = definitions.filter(\.isCatalog).map(BackupExporter.record)
        return definitions
            .filter { !$0.isCatalog && !kept.contains($0.id) && CatalogMigration.isOpen(BackupExporter.record($0), among: catalog) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func pendingCount(in definitions: [ExerciseDefinition], kept: Set<UUID>) -> Int {
        open(in: definitions, kept: kept).count
    }
}
