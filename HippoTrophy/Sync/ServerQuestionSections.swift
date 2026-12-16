import SwiftUI
import SwiftData
import UniformTypeIdentifiers

// What the sync with the server stops for, each a section of the server's
// page. Leaving the page is the answer "not now": nothing is synced until
// there is another.

/// Both have data, and neither began with the other's.
struct ServerChoiceSection: View {
    let center: ServerCenter
    let here: SyncStand
    let onServer: SyncStand

    @State private var confirmsServer = false
    @State private var confirmsDevice = false

    var body: some View {
        Section {
            ServerWarning("This iPhone and the server both have data, and the app cannot tell which of it is newer. One of the two has to give way.")
            StandRow(title: "This iPhone", stand: here)
            StandRow(title: "Server", stand: onServer)
            ExportEverythingButton()
            Button("Use the Server's Data", role: .destructive) { confirmsServer = true }
                .confirmationDialog("Replace what is on this iPhone?", isPresented: $confirmsServer, titleVisibility: .visible) {
                    Button("Use the Server's Data", role: .destructive) {
                        Task { await center.sync(choosing: .server) }
                    }
                } message: {
                    Text("Everything here becomes as it is on the server. Workouts, templates, exercises, gyms and machines only this iPhone has are deleted, and what you changed only here is lost. Export a backup first if you may want it back.")
                }
            Button("Use This iPhone's Data", role: .destructive) { confirmsDevice = true }
                .confirmationDialog("Replace what is on the server?", isPresented: $confirmsDevice, titleVisibility: .visible) {
                    Button("Use This iPhone's Data", role: .destructive) {
                        Task { await center.sync(choosing: .device) }
                    }
                } message: {
                    Text("Everything there becomes as it is on this iPhone, and then on every other device connected to it. What only the server has is deleted, and what was changed only there is lost. The server keeps copies of the last 14 days with changes.")
                }
        } header: {
            Text("Whose Data?")
        } footer: {
            Text("Until you choose, nothing is synced.")
        }
        .disabled(center.isSyncing)
    }
}

private struct StandRow: View {
    let title: LocalizedStringKey
    let stand: SyncStand

    var body: some View {
        LabeledContent(title) {
            VStack(alignment: .trailing) {
                Text(CountFormat.text(stand.workouts, "Workout", "Workouts"))
                if let last = stand.lastWorkout {
                    Text("Last \(last.formatted(date: .abbreviated, time: .omitted))")
                        .font(.footnote)
                }
                if stand.templates > 0 {
                    Text(CountFormat.text(stand.templates, "Template", "Templates"))
                        .font(.footnote)
                }
                if stand.exercises > 0 {
                    Text(CountFormat.text(stand.exercises, "Exercise of Your Own", "Exercises of Your Own"))
                        .font(.footnote)
                }
            }
        }
    }
}

/// A lot would go, here or there.
struct ServerDeletionsSection: View {
    let center: ServerCenter
    let deletions: DeletionBrake.Deletions
    let here: DeletionList
    let onServer: DeletionList

    @State private var confirms = false

    private var isOnlyHere: Bool { deletions.onServer.isEmpty }

    var body: some View {
        Section {
            if here.count > 0 {
                ServerWarning("\(here.summary) would be deleted from this iPhone, because another device deleted them.")
                NavigationLink("Show What Would Go Here") {
                    DeletionListView(list: here)
                }
            }
            if onServer.count > 0 {
                ServerWarning("\(onServer.summary) would be deleted from the server and your other devices, because they are gone from this iPhone.")
                NavigationLink("Show What Would Go There") {
                    DeletionListView(list: onServer)
                }
            }
            Button("Keep Them") {
                Task { await center.answer(deletions, deletes: false) }
            }
            Button("Delete Them", role: .destructive) { confirms = true }
                .confirmationDialog(
                    isOnlyHere ? "Delete them from this iPhone too?" : "Delete them everywhere?", isPresented: $confirms, titleVisibility: .visible
                ) {
                    Button("Delete", role: .destructive) {
                        Task { await center.answer(deletions, deletes: true) }
                    }
                } message: {
                    Text(isOnlyHere
                         ? "On the server they are deleted already."
                         : "They are deleted on the server and on every device connected to it.")
                }
        } header: {
            Text("A Lot Would Be Deleted")
        } footer: {
            Text("Keep Them brings them back wherever they were deleted. Until you choose, nothing is synced.")
        }
        .disabled(center.isSyncing)
    }
}

private struct DeletionListView: View {
    let list: DeletionList

    var body: some View {
        List(list.groups) { group in
            Section(Self.title(of: group.kind)) {
                ForEach(group.items) { item in
                    if let date = item.date {
                        LabeledContent(item.name, value: date.formatted(date: .abbreviated, time: .omitted))
                    } else {
                        Text(item.name)
                    }
                }
            }
        }
        .navigationTitle("Would Be Deleted")
        .navigationBarTitleDisplayMode(.inline)
        .looksAfterSync()
    }

    private static func title(of kind: SyncRecord.Kind) -> String {
        switch kind {
        case .workouts: "Workouts"
        case .templates: "Templates"
        case .exercises: "My Exercises"
        case .machines: "Machines"
        case .gyms: "Gyms"
        case .catalogSettings: "Settings of Catalog Exercises"
        case .measurements: "Heart Rate and Calories"
        case .templateOrder: "Order of the Templates"
        }
    }
}

/// Everything into one file, without asking what: for the moment before it
/// may be replaced.
private struct ExportEverythingButton: View {
    @Environment(\.modelContext) private var modelContext
    @State private var document: BackupFileDocument?
    @State private var showsExporter = false
    @State private var note: String?
    @State private var problem: String?

    var body: some View {
        Button("Export a Backup of This iPhone", action: export)
            .fileExporter(
                isPresented: $showsExporter, document: document,
                contentType: document?.contentType ?? .json, defaultFilename: BackupFileDocument.defaultFilename()
            ) { result in
                switch result {
                case .success: note = "Backup saved."
                case .failure(let error): problem = "Export failed: \(error.localizedDescription)"
                }
            }
        if let note { Text(note).foregroundStyle(.secondary) }
        if let problem { ServerWarning(problem) }
    }

    private func export() {
        (note, problem) = (nil, nil)
        do {
            document = BackupFileDocument(package: try BackupExporter.everything(in: modelContext))
            showsExporter = true
        } catch {
            problem = "Export failed: \(error.localizedDescription)"
        }
    }
}
