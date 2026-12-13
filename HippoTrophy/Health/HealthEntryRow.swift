import SwiftUI

/// On a workout's page: whether it is in Apple Health, and the way to take it
/// out or put it in. Nothing for someone who does not save workouts there, and
/// no way in for one that came from there.
struct HealthEntryRow: View {
    let session: WorkoutSession
    private let keeper = HealthKeeper.shared
    /// Nil until Health has answered.
    @Binding var isInHealth: Bool?
    @State private var isRefused = false

    var body: some View {
        Group {
            if isInHealth == true {
                Menu {
                    Button("Remove from Apple Health", systemImage: "heart.slash", role: .destructive) {
                        isInHealth = false
                        keeper.remove([session.id])
                    }
                } label: {
                    HStack {
                        Label {
                            Text("In Apple Health")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: "heart.fill")
                                .foregroundStyle(.pink)
                        }
                        Spacer()
                        Image(systemName: "ellipsis")
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
            } else if isInHealth == false, session.durationSeconds != nil, session.healthImport == nil, HealthKeeper.savesWorkouts(.standard) {
                Button(action: add) {
                    Label("Add to Apple Health", systemImage: "heart")
                }
            }
        }
        .alert("Apple Health", isPresented: $isRefused) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Apple Health does not let HippoTrophy save workouts. \(HealthRefusedLabel.remedy)")
        }
    }

    private func add() {
        Task {
            guard await HealthAccess.request(measuring: session.heartRate != nil) else {
                isRefused = true
                return
            }
            keeper.add(session)
        }
    }
}
