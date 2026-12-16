import Foundation

/// An id in the document: a UUID, written in lower case — as a value and as
/// the key of a table — and read in either. Swift writes its UUIDs in upper
/// case and JavaScript in lower; a table keyed by text needs one spelling.
nonisolated struct SyncID: Hashable, Comparable, Codable, CodingKeyRepresentable, CustomStringConvertible {
    let uuid: UUID

    init(_ uuid: UUID) {
        self.uuid = uuid
    }

    init?(_ text: String) {
        guard let uuid = UUID(uuidString: text) else { return nil }
        self.uuid = uuid
    }

    var description: String { uuid.uuidString.lowercased() }

    static func < (lhs: SyncID, rhs: SyncID) -> Bool {
        lhs.description < rhs.description
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let id = SyncID(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an id: \(text)")
        }
        self = id
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }

    // As the key of a table.
    var codingKey: CodingKey { Key(stringValue: description) }

    init?<T: CodingKey>(codingKey: T) {
        self.init(codingKey.stringValue)
    }

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }

        init(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue: Int) {
            nil
        }
    }
}

/// A day of the calendar, `2026-12-16`, without a time and without a time
/// zone: what a workout is planned for. The store keeps the moment that day
/// began where it was planned, which is another day elsewhere.
nonisolated struct SyncDay: Hashable, Comparable, Codable, CustomStringConvertible {
    var year: Int
    var month: Int
    var day: Int

    init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// The day `date` falls on where `calendar` is at home, as the Gregorian
    /// calendar calls it, whatever years the device counts in.
    init(_ date: Date, calendar: Calendar) {
        let parts = Self.gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 0, month: parts.month ?? 0, day: parts.day ?? 0)
    }

    init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day)
        else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// The moment the day begins where `calendar` is at home.
    func start(calendar: Calendar) -> Date? {
        Self.gregorian(calendar).date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        return gregorian
    }

    var description: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func < (lhs: SyncDay, rhs: SyncDay) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let day = SyncDay(text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a day: \(text)")
        }
        self = day
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// `{ "own": "<id>" }` or `{ "catalog": "<key>" }`, exactly one of the two.
extension ExerciseRef: Codable {
    private enum CodingKeys: String, CodingKey {
        case own, catalog
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let own = try container.decodeIfPresent(SyncID.self, forKey: .own)
        let catalog = try container.decodeIfPresent(String.self, forKey: .catalog)
        switch (own, catalog) {
        case (let id?, nil): self = .own(id)
        case (nil, let key?): self = .catalog(key)
        default:
            throw DecodingError.dataCorrupted(DecodingError.Context(
                codingPath: decoder.codingPath, debugDescription: "An exercise is the user's own or the catalog's, one of the two."
            ))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .own(let id): try container.encode(id, forKey: .own)
        case .catalog(let key): try container.encode(key, forKey: .catalog)
        }
    }
}

nonisolated extension SyncDocument {
    /// One encoder and one decoder for the document, as for the backup: what
    /// is written and what is read cannot drift apart on a setting. Moments
    /// are written to the second.
    static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    enum ReadError: Error, Equatable {
        /// Written in a newer format than this app understands: left alone
        /// until the app is updated, never half-read.
        case tooNew(Int)
        case unreadable
    }

    /// The one way into a document. The version is read first, and each
    /// version by exactly one type; so far there is one.
    static func read(from data: Data) throws -> SyncDocument {
        struct Version: Decodable { var syncFormat: Int }
        guard let version = try? decoder.decode(Version.self, from: data).syncFormat else { throw ReadError.unreadable }
        guard version == currentFormat else {
            throw version > currentFormat ? ReadError.tooNew(version) : ReadError.unreadable
        }
        do {
            return try decoder.decode(SyncDocument.self, from: data)
        } catch {
            throw ReadError.unreadable
        }
    }

    func encoded() throws -> Data {
        try Self.encoder.encode(self)
    }

    /// As it reads after a trip through the format: moments to the second,
    /// as the file carries them. What a device read from its store compares
    /// with what it kept in a file, or got from the server, only so.
    func canonical() throws -> SyncDocument {
        try Self.decoder.decode(SyncDocument.self, from: encoded())
    }
}
