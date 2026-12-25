import SwiftUI

/// After the last set there is nothing left to do but finish. No rest runs,
/// so the last set is rated here, and a tap goes back to it.
struct AllSetsDonePage: View {
    private let store = WatchStore.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.green)
                    .accessibilityHidden(true)
                Text("All Sets Done")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                HeartRateLine()
                Button {
                    store.update { $0.finish(openSets: .keep, at: .now) }
                } label: {
                    Label("Finish", systemImage: "flag.checkered")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                if let last = store.log.currentSet {
                    Button {
                        store.update { $0.select(last.id) }
                    } label: {
                        Label("Back to Last Set", systemImage: "arrow.uturn.backward")
                            .font(.footnote)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    EffortChoices(set: last)
                }
            }
        }
    }
}
