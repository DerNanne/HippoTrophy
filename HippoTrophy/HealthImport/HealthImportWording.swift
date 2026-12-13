import Foundation

// What the import's page says about what was found.

extension HealthImportCandidate {
    /// `52 min · 21.4 km · 455 kcal · Ride Log`. A few metres are the walk to
    /// the rack, not a distance.
    func details(withCalories: Bool) -> String {
        let parts = [
            Duration.seconds(trainedSeconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)),
            kilometers.flatMap { $0 < 0.05 ? nil : "\($0.formatted(.number.precision(.fractionLength(1)))) km" },
            energy.flatMap { withCalories ? "\($0.active.formatted()) kcal" : nil },
            source,
        ]
        return parts.compactMap(\.self).joined(separator: " · ")
    }
}

extension HealthImportWorkout {
    /// `Push, Nov 24 at 18:00`
    var title: String {
        "\(name.isEmpty ? "Workout" : name), \(date.formatted(.dateTime.month(.abbreviated).day().hour().minute()))"
    }
}

extension HealthImportPlan {
    /// What the import does, and why Select All leaves some out.
    func note(for filter: Filter) -> String {
        let copied = "Copied once, with heart rate and calories. Nothing in Apple Health changes."
        guard filter == .all, rows.contains(where: \.bringsNothingLogged) else { return copied }
        return copied + " Strength training you did not log here would come in without exercises, so Select All leaves it out. Show only Strength Training to select it all."
    }
}

extension HealthImportPlan.Filter {
    var title: String {
        switch self {
        case .all: "All"
        case .activity(let activity): activity.title
        case .unsupported: "Not Supported Yet"
        }
    }
}

extension HealthImporter.Outcome {
    /// `3 workouts added, 1 workout updated.`
    var text: String {
        let parts = [
            created > 0 ? "\(CountFormat.text(created, "workout", "workouts")) added" : nil,
            updated > 0 ? "\(CountFormat.text(updated, "workout", "workouts")) updated" : nil,
        ]
        return parts.compactMap(\.self).joined(separator: ", ") + "."
    }
}
