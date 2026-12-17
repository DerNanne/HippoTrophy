import SwiftUI

/// All that came from other devices, each with what can be done about it: from
/// the notice over the tab bar, and from the server's page after it was
/// closed.
struct ServerNoticeView: View {
    private let center = ServerCenter.shared
    @State private var confirmsUndo = false

    var body: some View {
        Group {
            if let notice = center.notice {
                list(notice)
            } else {
                ContentUnavailableView(
                    "Nothing Left to Show", systemImage: "arrow.triangle.2.circlepath",
                    description: Text("What your other devices change appears here.")
                )
            }
        }
        .navigationTitle("From Other Devices")
        .navigationBarTitleDisplayMode(.inline)
        // It lies over the app, and what is taken back goes out at once.
        .looksAfterSync()
    }

    private func list(_ notice: SyncNotice) -> some View {
        let items = notice.items
        return List {
            if let problem = center.undoProblem {
                Section { ServerWarning(problem.whileUndoing) }
            }
            section("Changed on Both Sides", items.filter(\.isWarning))
            section("Deleted", items.filter { !$0.isWarning && $0.change == .deleted })
            section("Changed", items.filter { !$0.isWarning && $0.change == .changed })
            section("Added", items.filter { !$0.isWarning && $0.change == .added })
            if !notice.leftInHealth.isEmpty || !notice.removedFromHealth.isEmpty {
                Section("Deleted Workouts") {
                    LeftInHealthRow(left: notice.leftInHealth.count, removed: notice.removedFromHealth.count, remove: center.removeFromHealth)
                }
            }
            if let question = notice.undoQuestion {
                Section {
                    WorkingButton(title: "Undo All", role: .destructive, isWorking: center.isSyncing) { confirmsUndo = true }
                        .undoConfirmation(isPresented: $confirmsUndo, question: question)
                } footer: {
                    Text("What you take back goes to your other devices too. What you changed here since stays.")
                }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, _ items: [SyncNotice.Item]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { ServerNoticeRow(item: $0) }
            }
        }
    }
}

private struct ServerNoticeRow: View {
    let item: SyncNotice.Item

    private let center = ServerCenter.shared
    @State private var confirms = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if item.isWarning {
                ServerWarning(item.text)
            } else {
                // The section says what became of it, unless there is more.
                Text(item.remark == nil ? item.title : item.text)
            }
            if !item.differences.isEmpty {
                Text("Different: \(item.differences.inWords)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if item.isOvertaken {
                Text("You changed it here since.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if item.canSwitch {
                Button(action.title) {
                    if item.isOvertaken || action.deletes { confirms = true } else { undo() }
                }
                .font(.subheadline)
                .buttonStyle(.borderless)
                .disabled(center.isSyncing)
                .confirmationDialog(
                    item.isOvertaken ? "Replace what you changed since?" : "Delete it on all your devices?",
                    isPresented: $confirms, titleVisibility: .visible
                ) {
                    Button(action.title, role: .destructive, action: undo)
                } message: {
                    Text(item.title)
                }
            }
        }
    }

    private var action: (title: LocalizedStringKey, deletes: Bool) {
        if case .clashed = item.remark { return ("Use the Other Version", false) }
        return switch item.change {
        case .deleted: ("Bring Back", false)
        case .changed: ("Undo", false)
        case .added: ("Delete", true)
        }
    }

    private func undo() {
        Task { await center.undo(item.id, evenIfChanged: item.isOvertaken) }
    }
}
