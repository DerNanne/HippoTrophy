import SwiftUI

/// What the sync with the server has to say, above the tab bar until it is
/// closed: what came from other devices, and what it waits for. Not during a
/// workout: nothing comes in then, and nobody has a hand free.
struct ServerNoticeBanner: View {
    private enum Page: String, Identifiable {
        case details, server

        var id: String { rawValue }
    }

    private let center = ServerCenter.shared
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page: Page?
    @State private var confirmsUndo = false

    var body: some View {
        VStack(spacing: 0) {
            if RunningWorkoutCenter.shared.running == nil {
                if let reminder = center.reminder {
                    NoticeCard(title: "Sync Is Waiting for You", systemImage: "server.rack", close: center.closeReminder) {
                        Button("Open") { page = .server }
                    } content: {
                        ServerWarning(reminder)
                    }
                }
                if let notice = center.notice, !notice.isClosed {
                    card(notice)
                }
            }
        }
        // Over a page the largest letters would leave nothing of it. The page
        // with the details has them.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // Here, not on the cards: taking back the last thing takes the card
        // away, and the page would go with it.
        .sheet(item: $page) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .details: ServerNoticeView()
                    case .server: ServerSettingsView()
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { self.page = nil }
                    }
                }
            }
        }
    }

    private func card(_ notice: SyncNotice) -> some View {
        // In large letters four lines would cover half the page.
        let summary = notice.summary(upTo: typeSize.isAccessibilitySize ? 1 : 4)
        return NoticeCard(title: "From Other Devices", systemImage: "arrow.triangle.2.circlepath", close: center.closeNotice) {
            if let question = notice.undoQuestion {
                Button("Undo") { confirmsUndo = true }
                    .disabled(center.isSyncing)
                    .undoConfirmation(isPresented: $confirmsUndo, question: question)
            }
        } content: {
            ForEach(Array(summary.warnings.enumerated()), id: \.offset) { _, text in ServerWarning(text) }
            ForEach(Array(summary.lines.enumerated()), id: \.offset) { _, text in Text(text) }
            LeftInHealthRow(left: notice.leftInHealth.count, removed: notice.removedFromHealth.count, remove: center.removeFromHealth)
            if notice.items.contains(where: \.isOvertaken) {
                Text("What you changed here since stays as it is.")
                    .foregroundStyle(.secondary)
            }
            if let problem = center.undoProblem { ServerWarning(problem.whileUndoing) }
            Button("Show Details") { page = .details }
                .fontWeight(.semibold)
        }
    }
}

extension View {
    /// Asks before all that came is taken back: it goes to every device.
    func undoConfirmation(isPresented: Binding<Bool>, question: String) -> some View {
        confirmationDialog("Take back what came from other devices?", isPresented: isPresented, titleVisibility: .visible) {
            Button("Undo", role: .destructive) {
                Task { await ServerCenter.shared.undo() }
            }
        } message: {
            Text(question)
        }
    }
}
