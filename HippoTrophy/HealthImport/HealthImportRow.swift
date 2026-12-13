import SwiftUI

/// A workout found in Apple Health: what it was, and what it will be here. A
/// tap picks it, the menu sends it elsewhere.
struct HealthImportRow: View {
    let row: HealthImportPlan.Row
    let model: HealthImportModel

    private var candidate: HealthImportCandidate { row.candidate }
    private var isPicked: Bool { model.picked.contains(row.id) }

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.toggle(row.id)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isPicked ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    VStack(alignment: .leading, spacing: 2) {
                        Label(candidate.activity.title, systemImage: candidate.activity.symbolName)
                            .font(.headline)
                            .labelStyle(RowLabelStyle())
                        Text(candidate.start.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline)
                        Text(details)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        destination
                            .font(.footnote)
                            .labelStyle(RowLabelStyle())
                            .padding(.top, 1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            if row.destination != nil { menu }
        }
        .disabled(row.destination == nil)
        .opacity(row.destination == nil ? 0.5 : 1)
    }

    /// `52 min · 21.4 km · 455 kcal · Ride Log`
    private var details: String {
        let parts = [
            Duration.seconds(candidate.trainedSeconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)),
            candidate.kilometers.flatMap { $0 < 0.05 ? nil : "\($0.formatted(.number.precision(.fractionLength(1)))) km" },
            candidate.energy.map { "\($0.active.formatted()) kcal" },
            candidate.source,
        ]
        return parts.compactMap(\.self).joined(separator: " · ")
    }

    @ViewBuilder private var destination: some View {
        switch row.destination {
        case nil:
            Text("Not supported yet")
        case .newWorkout:
            if let other = model.plan.otherSource(of: row) {
                Label("New workout, one with the recording from \(other)", systemImage: "plus")
            } else {
                Label(row.bringsNothingLogged ? "New workout without exercises" : "New workout", systemImage: "plus")
            }
        case .workout(let id, let match):
            let name = model.plan.workout(id).map(Self.name) ?? "a workout"
            if match == .day {
                // A guess, which the user had better look at.
                Label {
                    Text("Adds to \(name)? Only the day matches.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                }
            } else {
                Label("Adds to \(name)", systemImage: "arrow.turn.down.right")
            }
        }
    }

    private var menu: some View {
        Menu {
            Section("Import As") {
                Button {
                    model.send(row.id, to: .newWorkout)
                } label: {
                    choice("New Workout", isChosen: row.destination == .newWorkout)
                }
            }
            let choices = model.plan.choices(for: candidate)
            if !choices.isEmpty {
                Section("Add To") {
                    ForEach(choices) { workout in
                        Button {
                            model.send(row.id, to: .workout(workout.id, .chosen))
                        } label: {
                            choice(Self.name(workout), isChosen: isGoing(to: workout.id))
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .frame(minWidth: 32, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.tint)
        .accessibilityLabel("Change where this goes")
    }

    @ViewBuilder private func choice(_ title: String, isChosen: Bool) -> some View {
        if isChosen {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private func isGoing(to id: UUID) -> Bool {
        if case .workout(id, _) = row.destination { true } else { false }
    }

    /// Icon and words at the left edge of the lines between them. A list
    /// gives a label's icon a column of its own, which pushes the words in.
    private struct RowLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                configuration.icon.foregroundStyle(.tint)
                configuration.title
            }
        }
    }

    private static func name(_ workout: HealthImportWorkout) -> String {
        "\(workout.name.isEmpty ? "Workout" : workout.name), \(workout.date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))"
    }
}
