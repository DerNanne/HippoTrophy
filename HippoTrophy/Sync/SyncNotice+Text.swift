import Foundation

nonisolated extension SyncNotice.Item {
    /// What it is, with its name: "Push of Nov 13", "Template Pull".
    var title: String {
        switch id.kind {
        case .workouts, .measurements:
            guard let date = label.date else { return label.name }
            return workoutLabel(label.name, date)
        case .templates: return "Template \(label.name)"
        case .exercises: return "Exercise \(label.name)"
        case .machines: return "Machine \(label.name)"
        case .gyms: return "Gym \(label.name)"
        case .catalogSettings: return "Your settings of \(label.name)"
        case .templateOrder: return "The order of the templates"
        }
    }

    /// The whole of it in a line.
    var text: String {
        switch remark {
        case .clashed(let side):
            "\(title) was changed here and on another device. \(side == .own ? "This iPhone's version stands." : "The other device's version stands.")"
        case .kept(deletedBy: .own): "\(title) was deleted here and changed on another device, so it is back."
        case .kept(deletedBy: .server): "\(title) was deleted on another device and changed here, so it stays."
        case .merged(let name, let into) where name.exerciseKey == into.exerciseKey: "\(title) was there twice and is one now."
        case .merged(_, let into): "\(title) was merged into \(into)."
        case .renamed: "\(title) got its number because another exercise of that name logs something else."
        case .tookIn, .follows, nil: "\(title) \(verb)."
        }
    }

    /// What the button says.
    var actionTitle: String? {
        switch action {
        case .useOther: "Use the Other Version"
        case .bringBack: "Bring Back"
        case .undo: "Undo"
        case .delete: "Delete"
        case nil: nil
        }
    }

    private var verb: String {
        let isPlural = id.kind == .catalogSettings
        return switch change {
        case .added: isPlural ? "were added" : "was added"
        case .changed: isPlural ? "were changed" : "was changed"
        case .deleted: isPlural ? "were deleted" : "was deleted"
        }
    }
}

nonisolated extension SyncNotice {
    /// The notice in a few lines: each item by itself while they are few,
    /// otherwise counted. What was set aside is always said by itself, as far
    /// as there is room.
    struct Summary: Equatable {
        var warnings: [String] = []
        var lines: [String] = []
    }

    func summary(upTo most: Int = 4) -> Summary {
        let items = items
        let (warnings, others) = (items.filter(\.isWarning), items.filter { !$0.isWarning })
        var summary = Summary(warnings: warnings.prefix(most).map(\.text))
        if warnings.count > most {
            let more = warnings.count - most + 1
            summary.warnings = warnings.prefix(most - 1).map(\.text)
                + [most > 1 ? "\(more) more were changed on both sides." : "\(more) things were changed on both sides."]
        }
        guard others.count + warnings.count > most else {
            summary.lines = others.map(\.text)
            return summary
        }
        for change in [Change.deleted, .changed, .added] {
            let kinds = Dictionary(grouping: others.filter { $0.change == change }, by: \.id.kind)
            guard !kinds.isEmpty else { continue }
            let what = kinds.sorted { $0.key.rank < $1.key.rank }.map { $0.key.counted($0.value.count) }.inWords
            let verb = switch change {
            case .deleted: "Deleted"
            case .changed: "Changed"
            case .added: "Added"
            }
            summary.lines.append("\(verb): \(what)")
        }
        return summary
    }

    /// What taking back all that came would do, for the question before it;
    /// nil where there is nothing to take back. What is known to have changed
    /// here since stays.
    var undoQuestion: String? {
        let came = items.filter { $0.cameHere && !$0.isOvertaken }
        guard !came.isEmpty else { return nil }
        let (deleted, changed, added) = (
            came.count { $0.change == .deleted }, came.count { $0.change == .changed }, came.count { $0.change == .added }
        )
        var parts: [String] = []
        if deleted > 0 { parts.append("\(deleted) deleted \(deleted == 1 ? "item comes" : "items come") back") }
        if changed > 0 { parts.append("\(changed) changed \(changed == 1 ? "item goes back to how it was" : "items go back to how they were")") }
        if added > 0 { parts.append("\(added) added \(added == 1 ? "item is" : "items are") deleted") }
        return parts.inWords.sentence + ". This goes to your other devices too."
    }
}

nonisolated extension String {
    /// With a capital at its beginning.
    var sentence: String { prefix(1).uppercased() + dropFirst() }
}
