import SwiftUI
import SwiftData

/// What came from the web app, above the tab bar until it is closed: the changes,
/// Undo for all of them, and what waits in the web app instead.
struct InboxNoticeBanner: View {
    @Environment(\.modelContext) private var modelContext
    private let center = SyncCenter.shared

    /// So many lines name a change; the rest is counted.
    private let shown = 4

    var body: some View {
        if let notice = center.inboxNotice {
            NoticeCard(title: "From HippoTrophy Web", systemImage: "desktopcomputer", close: center.dismissInboxNotice) {
                if notice.canUndo {
                    Button("Undo") { center.undoInbox(in: modelContext) }
                }
            } content: {
                ForEach(Array(notice.changes.prefix(shown).enumerated()), id: \.offset) { _, change in
                    Text(change.text.sentence)
                }
                if notice.changes.count > shown {
                    Text("and \(notice.changes.count - shown) more")
                        .foregroundStyle(.secondary)
                }
                LeftInHealthRow(left: notice.leftInHealth.count, removed: notice.removedFromHealth.count, remove: center.removeFromHealth)
                ForEach(Array(notice.conflicts.enumerated()), id: \.offset) { _, conflict in
                    ServerWarning("Waits in HippoTrophy Web: \(conflict.text).")
                }
                if notice.needsUpdate {
                    ServerWarning("HippoTrophy Web sent a change this version of the app cannot read. Update HippoTrophy to take it.")
                }
            }
        }
    }
}
