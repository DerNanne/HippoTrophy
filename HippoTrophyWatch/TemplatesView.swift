import SwiftUI

/// Where the watch starts: the templates, as they were when the iPhone last
/// told. Works with the iPhone far away.
struct TemplatesView: View {
    private let store = WatchStore.shared

    var body: some View {
        NavigationStack {
            List {
                if store.log.startableTemplates.isEmpty {
                    Text("Open HippoTrophy on your iPhone to bring your templates here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
                ForEach(store.log.startableTemplates) { template in
                    NavigationLink(value: template) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(template.name.isEmpty ? "Template" : template.name)
                                .font(.headline)
                                .lineLimit(2)
                            Text(template.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if !store.log.pending.isEmpty {
                    WaitingForIPhoneLine(count: store.log.pending.count)
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle("Workouts")
            .navigationDestination(for: WatchWorkout.self) { template in
                TemplateStartView(template: template)
            }
        }
    }
}

extension WatchWorkout: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

/// A template looked at before it starts, as on the iPhone.
private struct TemplateStartView: View {
    let template: WatchWorkout
    private let store = WatchStore.shared

    var body: some View {
        List {
            Button {
                store.askForNotifications()
                store.update { $0.start(template, at: .now) }
            } label: {
                Label("Start", systemImage: "play.fill")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .listRowBackground(RoundedRectangle(cornerRadius: 12).fill(.green))
            .foregroundStyle(.black)

            ForEach(template.exercises) { exercise in
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name)
                        .font(.footnote)
                        .lineLimit(2)
                    Text(CountFormat.text(template.sets(of: exercise.id).count, "set", "sets"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(template.name)
    }
}

/// Says that what was logged is safe here and has not reached the iPhone yet.
struct WaitingForIPhoneLine: View {
    let count: Int

    var body: some View {
        Label("\(CountFormat.text(count, "change", "changes")) waiting for iPhone", systemImage: "iphone.slash")
            .font(.caption2)
            .foregroundStyle(.secondary)
    }
}
