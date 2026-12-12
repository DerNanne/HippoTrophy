import SwiftUI
import SwiftData

/// Puts the sides assistant in front of the user at launch while an own
/// exercise is still undecided — after What's New, never on top of it. It
/// cannot be skipped.
///
/// It also comes after an import that brought undecided exercises in — a
/// backup saved from the assistant itself, say — instead of waiting for the
/// next launch.
struct SidesAssistantAtLaunch: ViewModifier {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SettingsKey.whatsNewSeenBuild) private var whatsNewSeen = 0
    /// Whether this launch is settled: nothing was undecided, or it has been
    /// decided since. An import opens the question again.
    @State private var asked = false
    @State private var showSides = false

    func body(content: Content) -> some View {
        content
            .task {
                // What's New decides the same way at the same moment; while it
                // has something to show, this waits for it to close.
                let whatsNew = WhatsNew(
                    notes: .bundled,
                    currentBuild: Bundle.main.buildNumber,
                    lastSeen: whatsNewSeen == 0 ? nil : whatsNewSeen
                )
                if whatsNew.builds.isEmpty {
                    await ask()
                }
            }
            .onChange(of: whatsNewSeen) { _, _ in
                Task { await ask() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .backupImported)) { _ in
                guard !showSides else { return }
                asked = false
                Task { await ask() }
            }
            .fullScreenCover(isPresented: $showSides) {
                SidesAssistantView {
                    asked = true
                    showSides = false
                }
            }
    }

    private func ask() async {
        guard !asked else { return }
        guard SidesAssistant.isNeeded(in: modelContext) else {
            asked = true
            return
        }
        // A sheet or message that has just closed is still leaving; a cover
        // presented on top of that does not appear.
        try? await Task.sleep(for: .milliseconds(700))
        showSides = true
    }
}

extension View {
    func sidesAssistantAtLaunch() -> some View {
        modifier(SidesAssistantAtLaunch())
    }
}
