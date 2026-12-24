import SwiftUI

/// What pulling a list down came to, above the tab bar until it is closed or
/// a later run gets through.
struct PullNoteBanner: View {
    private enum Page: String, Identifiable {
        case server, backup

        var id: String { rawValue }
    }

    private let pull = PullToSync.shared
    @State private var page: Page?

    var body: some View {
        VStack(spacing: 0) {
            switch pull.note {
            case .workoutRuns:
                NoticeCard(title: "Sync Waits", systemImage: "arrow.triangle.2.circlepath", close: pull.close) {
                } content: {
                    Text("Nothing is synced while you train. It goes on once you finish your workout.")
                }
            case .failed(let server, _):
                NoticeCard(title: "Could Not Sync", systemImage: "arrow.triangle.2.circlepath", close: pull.close) {
                    Button("Open") { page = server == nil ? .backup : .server }
                } content: {
                    ForEach(pull.note?.warnings ?? [], id: \.self) { ServerWarning($0) }
                }
            case nil:
                EmptyView()
            }
        }
        // As the other cards: larger letters would leave nothing of the page.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .sheet(item: $page) { page in
            NavigationStack {
                Group {
                    switch page {
                    case .server: ServerSettingsView()
                    case .backup: SyncSettingsView()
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
}
