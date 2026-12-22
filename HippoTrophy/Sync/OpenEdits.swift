import Combine
import SwiftData
import SwiftUI
import UIKit

/// Whether the user is in the middle of something that rests on what the
/// store says: an editor whose Cancel puts back what was, a dialog about one
/// workout, a list of what an import will do. The sync to the server waits
/// until it is closed: what another device changed would be written over, or
/// half of what is being typed here sent around.
///
/// Anything shown over the app counts, whatever it is, so that nobody has to
/// think of the sync when adding a sheet. Only a page that is pushed and
/// writes back what it was opened with has to say so — see `holdsSync`.
@MainActor
final class OpenEdits {
    static let shared = OpenEdits()

    private var holders: Set<UUID> = []
    /// The server's own pages. They lie over the app too, and ask for a run
    /// themselves.
    private var serverPages: Set<UUID> = []

    private let isCovered: @MainActor () -> Bool

    init(isCovered: @escaping @MainActor () -> Bool = OpenEdits.isSomethingPresented) {
        self.isCovered = isCovered
    }

    /// Whether a page is open that writes back what it was opened with.
    var isHeld: Bool { !holders.isEmpty }

    var areThere: Bool {
        isHeld || (serverPages.isEmpty && isCovered())
    }

    func hold(_ id: UUID) { holders.insert(id) }
    func release(_ id: UUID) { holders.remove(id) }

    func serverPageAppeared(_ id: UUID) { serverPages.insert(id) }
    func serverPageDisappeared(_ id: UUID) { serverPages.remove(id) }

    /// Sheets, covers, alerts and dialogs, up to the end of their way out:
    /// what was chosen in one is often done only then. A search that is open
    /// is one to UIKit as well, and holds nothing.
    static func isSomethingPresented() -> Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .compactMap(\.rootViewController)
            .contains(where: presents)
    }

    private static func presents(_ controller: UIViewController) -> Bool {
        if let shown = controller.presentedViewController, !(shown is UISearchController) { return true }
        return controller.children.contains(where: presents)
    }
}

extension View {
    /// For a page that writes back what it was opened with once it is left:
    /// the sync waits that long.
    func holdsSync() -> some View {
        modifier(WhileShown(appeared: OpenEdits.shared.hold, disappeared: OpenEdits.shared.release))
    }

    /// For the page the sync is looked after from.
    func looksAfterSync() -> some View {
        modifier(WhileShown(appeared: OpenEdits.shared.serverPageAppeared, disappeared: OpenEdits.shared.serverPageDisappeared))
    }

    /// Leaves the page once what it shows is gone: deleted on another device
    /// while it was open here.
    func leavesOnceGone(_ model: any PersistentModel) -> some View {
        modifier(LeavesOnceGone(model: model))
    }
}

private struct WhileShown: ViewModifier {
    let appeared: (UUID) -> Void
    let disappeared: (UUID) -> Void
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { appeared(id) }
            .onDisappear { disappeared(id) }
    }
}

private struct LeavesOnceGone: ViewModifier {
    let model: any PersistentModel
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        content
            // Also after its tab was not the one shown.
            .onAppear(perform: leaveIfGone)
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: DispatchQueue.main)) { _ in
                leaveIfGone()
            }
    }

    private func leaveIfGone() {
        if model.modelContext == nil { dismiss() }
    }
}
