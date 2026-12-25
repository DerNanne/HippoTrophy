import Foundation

/// What a record is called where the user reads it.
nonisolated struct SyncLabel: Codable, Equatable {
    var name: String
    /// When it was, for a workout: there are many of one name.
    var date: Date?

    /// Workouts newest first, the others by name.
    static func comesFirst(_ one: (label: SyncLabel, record: SyncRecord), _ other: (label: SyncLabel, record: SyncRecord)) -> Bool {
        if let date = one.label.date, let otherDate = other.label.date, date != otherDate { return date > otherDate }
        let order = one.label.name.localizedStandardCompare(other.label.name)
        return order == .orderedSame ? one.record < other.record : order == .orderedAscending
    }
}

/// A workout as a line names it: its name and day — "Push of Nov 13" —
/// or "the workout of Nov 13" when it has no name.
nonisolated func workoutLabel(_ name: String, _ date: Date) -> String {
    let day = date.formatted(.dateTime.month(.abbreviated).day())
    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? "the workout of \(day)" : "\(trimmed) of \(day)"
}

nonisolated extension SyncDocument {
    /// Nil for a record that is not in here, and for the order of the shelf,
    /// which has no name. What was measured goes by its workout's.
    func label(of record: SyncRecord) -> SyncLabel? {
        let id = SyncID(record.id)
        switch record.kind {
        case .workouts, .measurements:
            return id.flatMap { workouts[$0] }.map { SyncLabel(name: $0.name.isEmpty ? "Workout" : $0.name, date: $0.date) }
        case .templates: return id.flatMap { templates[$0] }.map { SyncLabel(name: $0.name) }
        case .exercises: return id.flatMap { exercises[$0] }.map { SyncLabel(name: $0.name) }
        case .machines: return id.flatMap { machines[$0] }.map { SyncLabel(name: $0.name) }
        case .gyms: return id.flatMap { gyms[$0] }.map { SyncLabel(name: $0.name) }
        case .catalogSettings: return SyncLabel(name: catalog.exercises[record.id]?.name ?? record.id)
        case .templateOrder: return nil
        }
    }
}

nonisolated extension SyncRecord.Kind {
    /// The kinds in the order the user would miss them in.
    private static let order: [Self] = [.workouts, .templates, .exercises, .machines, .gyms, .catalogSettings, .measurements, .templateOrder]

    var rank: Int { Self.order.firstIndex(of: self) ?? Self.order.count }

    /// "1 workout", "10 workouts".
    func counted(_ count: Int) -> String {
        switch self {
        case .workouts: CountFormat.text(count, "workout", "workouts")
        case .templates: CountFormat.text(count, "template", "templates")
        case .exercises: CountFormat.text(count, "exercise of your own", "exercises of your own")
        case .machines: CountFormat.text(count, "machine", "machines")
        case .gyms: CountFormat.text(count, "gym", "gyms")
        case .catalogSettings: CountFormat.text(count, "catalog exercise's settings", "catalog exercises' settings")
        case .measurements: CountFormat.text(count, "workout's measurements", "workouts' measurements")
        case .templateOrder: "the order of the templates"
        }
    }

    /// Over a list of them.
    var title: String {
        switch self {
        case .workouts: "Workouts"
        case .templates: "Templates"
        case .exercises: "My Exercises"
        case .machines: "Machines"
        case .gyms: "Gyms"
        case .catalogSettings: "Settings of Catalog Exercises"
        case .measurements: "Heart Rate and Calories"
        case .templateOrder: "Order of the Templates"
        }
    }
}

nonisolated extension Sequence where Element == String {
    /// "a", "a and b", "a, b and c".
    var inWords: String {
        let parts = Array(self)
        guard let last = parts.last, parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " and " + last
    }
}
