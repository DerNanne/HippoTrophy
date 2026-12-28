import Foundation

/// What an import did, for the one alert that reports it.
struct ImportSummary {
    var exercisesAdded = 0
    var exercisesUpdated = 0
    var exercisesMerged = 0
    var exercisesRenamed = 0
    /// Own exercises of the file that are the catalog's here: their workouts
    /// are logged under it.
    var exercisesMatchedToCatalog = 0
    var exercisesUnchanged = 0
    var workoutsAdded = 0
    var workoutsSkipped = 0
    var templatesAdded = 0
    var templatesSkipped = 0
    var gymsAdded = 0
    var machinesAdded = 0
    var unknownMuscles: [String] = []
    var photosAdded = 0
    /// Photos the file names that were not there or were no pictures.
    var photosMissing = 0
    /// The own exercises the user has just said are theirs and not the
    /// catalog's: the review of My Exercises need not ask again.
    var keptAsOwn: Set<UUID> = []

    var message: String {
        var lines: [String] = []
        var added: [String] = []
        if exercisesAdded > 0 { added.append(CountFormat.text(exercisesAdded, "exercise", "exercises")) }
        if workoutsAdded > 0 { added.append(CountFormat.text(workoutsAdded, "workout", "workouts")) }
        if templatesAdded > 0 { added.append(CountFormat.text(templatesAdded, "template", "templates")) }
        if gymsAdded > 0 { added.append(CountFormat.text(gymsAdded, "gym", "gyms")) }
        if machinesAdded > 0 { added.append(CountFormat.text(machinesAdded, "machine", "machines")) }
        if photosAdded > 0 { added.append(CountFormat.text(photosAdded, "photo", "photos")) }
        lines.append(added.isEmpty ? "Nothing was added." : "Added \(ListFormat.text(added)).")

        var changed: [String] = []
        if exercisesUpdated > 0 { changed.append("\(CountFormat.text(exercisesUpdated, "exercise", "exercises")) took the file's details") }
        if exercisesMerged > 0 { changed.append("\(CountFormat.text(exercisesMerged, "exercise was", "exercises were")) merged into yours") }
        if exercisesRenamed > 0 { changed.append("\(CountFormat.text(exercisesRenamed, "exercise was", "exercises were")) imported under another name") }
        if !changed.isEmpty { lines.append(changed.joined(separator: ", ").capitalizedFirst + ".") }

        if exercisesMatchedToCatalog > 0 {
            lines.append("\(CountFormat.text(exercisesMatchedToCatalog, "exercise is", "exercises are")) the catalog's here; the workouts use those.")
        }

        var skipped: [String] = []
        if exercisesUnchanged > 0 { skipped.append("\(CountFormat.text(exercisesUnchanged, "exercise", "exercises")) already here") }
        if workoutsSkipped > 0 { skipped.append("\(CountFormat.text(workoutsSkipped, "workout", "workouts")) already here") }
        if templatesSkipped > 0 { skipped.append("\(CountFormat.text(templatesSkipped, "template", "templates")) already here") }
        if !skipped.isEmpty { lines.append("Skipped \(skipped.joined(separator: ", ")).") }

        if !unknownMuscles.isEmpty {
            let quoted = unknownMuscles.prefix(4).map { "\"\($0)\"" }.joined(separator: ", ")
            let rest = unknownMuscles.count - 4
            lines.append("⚠️ Dropped \(CountFormat.text(unknownMuscles.count, "muscle group", "muscle groups")) the app does not know: \(rest > 0 ? "\(quoted) and \(rest) more" : quoted).")
        }
        if photosMissing > 0 {
            lines.append("⚠️ \(CountFormat.text(photosMissing, "photo", "photos")) named in the file could not be read, so \(photosMissing == 1 ? "its exercise or machine has" : "their exercises or machines have") none.")
        }
        return lines.joined(separator: "\n\n")
    }
}

private extension String {
    var capitalizedFirst: String {
        prefix(1).uppercased() + dropFirst()
    }
}
