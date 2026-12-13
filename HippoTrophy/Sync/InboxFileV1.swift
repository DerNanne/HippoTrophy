import Foundation

/// Version 1 of the sync format, frozen when version 2 gave templates a trash
/// in place of the archive. Read only to be brought forward. Never edit.
///
/// Only templates read differently. The other operations are still the ones
/// of version 2 and are read by its type; the version that changes one of
/// them gives this one its own.
nonisolated struct InboxFileV1: Decodable {
    var createdAt: Date
    var operations: [Operation]

    enum Operation: Decodable {
        case putTemplate(template: Template, base: Template?)
        case deleteTemplate(id: UUID, base: Template)
        case other(SyncOperation)

        private enum CodingKeys: String, CodingKey {
            case op, template, base, id
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            switch try container.decode(String.self, forKey: .op) {
            case "putTemplate":
                self = .putTemplate(
                    template: try container.decode(Template.self, forKey: .template),
                    base: try container.decodeIfPresent(Template.self, forKey: .base)
                )
            case "deleteTemplate":
                self = .deleteTemplate(id: try container.decode(UUID.self, forKey: .id), base: try container.decode(Template.self, forKey: .base))
            default:
                self = .other(try SyncOperation(from: decoder))
            }
        }
    }

    struct Template: Decodable {
        var id: UUID
        var name: String
        var notes: String
        var archived: Bool
        var plannedFor: Date?
        var gym: String?
        var exercises: [SyncEntry]
    }

    /// Goes by what the store and a backup do with the archive, see
    /// `AppMigrationPlan.v22ToV23`: a template kept for good is simply there,
    /// a day variant archived is deleted, from when the change was made.
    /// Deleting stays deleting for good, which is what was confirmed.
    func upgraded() -> InboxFile {
        func brought(_ template: Template) -> SyncTemplate {
            SyncTemplate(
                id: template.id, name: template.name, notes: template.notes,
                deletedAt: template.archived && template.plannedFor != nil ? createdAt : nil,
                plannedFor: template.plannedFor, gym: template.gym, exercises: template.exercises
            )
        }
        return InboxFile(syncFormat: SyncFormat.current, createdAt: createdAt, operations: operations.map { operation in
            switch operation {
            case .putTemplate(let template, let base): .putTemplate(template: brought(template), base: base.map(brought))
            case .deleteTemplate(let id, let base): .deleteTemplate(id: id, base: brought(base))
            case .other(let operation): operation
            }
        })
    }
}
