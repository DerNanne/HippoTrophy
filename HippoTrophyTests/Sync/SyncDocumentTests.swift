import Foundation
import Testing
@testable import HippoTrophy

/// The document's own spelling: ids, days, references, versions.
struct SyncDocumentTests {
    private static let id = SyncID(UUID(uuidString: "0C0FFEE0-0000-4000-8000-00000000ABCD")!)

    private static func json(_ value: some Encodable) throws -> String {
        String(decoding: try SyncDocument.encoder.encode(value), as: UTF8.self)
    }

    private static func read<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try SyncDocument.decoder.decode(type, from: Data(json.utf8))
    }

    private static func date(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    private static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    // MARK: Ids

    @Test func anIDIsWrittenInLowerCase() throws {
        #expect(try Self.json([Self.id]) == #"["0c0ffee0-0000-4000-8000-00000000abcd"]"#)
    }

    @Test func anIDIsReadInEitherCase() throws {
        let read = try Self.read([SyncID].self, #"["0C0FFEE0-0000-4000-8000-00000000ABCD","0c0ffee0-0000-4000-8000-00000000abcd"]"#)
        #expect(read == [Self.id, Self.id])
    }

    @Test func whatIsNoIDIsNotRead() {
        #expect(throws: DecodingError.self) { try Self.read([SyncID].self, #"["bench press"]"#) }
    }

    /// A table is an object with the ids as its keys, not a list of pairs:
    /// the web app looks a record up by its id.
    @Test func aTableIsKeyedByItsIDs() throws {
        let table = [Self.id: SyncDocument.Machine(name: "Cable Tower")]
        #expect(try Self.json(table) == #"{"0c0ffee0-0000-4000-8000-00000000abcd":{"name":"Cable Tower"}}"#)
        #expect(try Self.read([SyncID: SyncDocument.Machine].self, #"{"0C0FFEE0-0000-4000-8000-00000000ABCD":{"name":"Cable Tower"}}"#) == table)
    }

    @Test func idsSortAsTheirText() {
        let low = SyncID(UUID(uuidString: "00000001-0000-4000-8000-000000000002")!)
        let high = SyncID(UUID(uuidString: "00000001-0000-4000-8000-00000000000A")!)
        #expect([high, low].sorted() == [low, high])
    }

    // MARK: Days

    @Test func aDayIsWrittenAsADay() throws {
        #expect(try Self.json([SyncDay(year: 2026, month: 3, day: 9)]) == #"["2026-03-09"]"#)
        #expect(try Self.read([SyncDay].self, #"["2026-03-09"]"#) == [SyncDay(year: 2026, month: 3, day: 9)])
    }

    /// Midnight in Berlin is still the evening before in UTC: which day a
    /// stored moment is depends on where the device is at home.
    @Test func aDayIsTheDayWhereTheCalendarIsAtHome() {
        let midnightInBerlin = Self.date("2026-10-02T22:00:00Z")
        #expect(SyncDay(midnightInBerlin, calendar: Self.calendar("Europe/Berlin")) == SyncDay(year: 2026, month: 10, day: 3))
        #expect(SyncDay(midnightInBerlin, calendar: Self.calendar("UTC")) == SyncDay(year: 2026, month: 10, day: 2))
    }

    @Test func aDayBeginsWhereTheCalendarIsAtHome() {
        let day = SyncDay(year: 2026, month: 10, day: 3)
        #expect(day.start(calendar: Self.calendar("Europe/Berlin")) == Self.date("2026-10-02T22:00:00Z"))
        #expect(day.start(calendar: Self.calendar("UTC")) == Self.date("2026-10-03T00:00:00Z"))
    }

    /// A device that counts its years otherwise still writes the day the
    /// others read.
    @Test func aDayIsGregorianWhateverTheDeviceCounts() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = TimeZone(identifier: "UTC")!
        #expect(SyncDay(Self.date("2026-10-03T12:00:00Z"), calendar: buddhist).description == "2026-10-03")
    }

    @Test(arguments: ["2026-13-01", "2026-00-10", "2026-10-32", "26-10-03", "2026-1-3", "2026-10-03T00:00:00Z", "tomorrow"])
    func whatIsNoDayIsNotRead(text: String) {
        #expect(SyncDay(text) == nil)
        #expect(throws: DecodingError.self) { try Self.read([SyncDay].self, "[\"\(text)\"]") }
    }

    // MARK: Exercise references

    @Test func anExerciseIsTheUsersOwnOrTheCatalogs() throws {
        #expect(try Self.json(ExerciseRef.own(Self.id)) == #"{"own":"0c0ffee0-0000-4000-8000-00000000abcd"}"#)
        #expect(try Self.json(ExerciseRef.catalog("back-squat")) == #"{"catalog":"back-squat"}"#)
        #expect(try Self.read(ExerciseRef.self, #"{"own":"0c0ffee0-0000-4000-8000-00000000abcd"}"#) == .own(Self.id))
        #expect(try Self.read(ExerciseRef.self, #"{"catalog":"back-squat"}"#) == .catalog("back-squat"))
    }

    @Test func anExerciseThatIsBothOrNeitherIsNotRead() {
        #expect(throws: DecodingError.self) {
            try Self.read(ExerciseRef.self, #"{"own":"0c0ffee0-0000-4000-8000-00000000abcd","catalog":"back-squat"}"#)
        }
        #expect(throws: DecodingError.self) { try Self.read(ExerciseRef.self, "{}") }
    }

    // MARK: The file

    private static var sample: SyncDocument {
        var document = SyncDocument()
        document.catalog.writtenByBuild = 40
        document.machines[id] = SyncDocument.Machine(name: "Cable Tower")
        document.templates[id] = SyncDocument.Template(
            name: "Pull", notes: "", gym: nil, plannedFor: SyncDay(year: 2026, month: 12, day: 16), deletedAt: nil,
            exercises: [SyncDocument.Entry(
                id: id, exercise: .catalog("lat-pulldown"), name: "Lat Pulldown", notes: "", instructions: "",
                mode: "bilateral", assistance: "unassisted", effortScale: "off", superset: nil, machine: id, startSide: nil,
                sets: [SyncDocument.LoggedSet(
                    id: id, side: "both", effort: nil, supersetPosition: nil, sideOrder: nil, done: false, doneAt: nil, timing: nil,
                    values: [SyncDocument.Value(key: "weight", label: "Weight", type: "weight", text: nil, number: 42.5)]
                )]
            )]
        )
        document.templateOrder = [id]
        document.stamps.templates[id] = date("2026-12-14T08:00:00Z")
        return document
    }

    @Test func aDocumentComesBackAsItWasWritten() throws {
        let read = try SyncDocument.read(from: Self.sample.encoded())
        #expect(read == Self.sample)
    }

    @Test func whatIsNotThereIsNotWritten() throws {
        let text = String(decoding: try Self.sample.encoded(), as: UTF8.self)
        #expect(!text.contains("null"))
        #expect(!text.contains("deletedAt"))
        #expect(text.contains(#""plannedFor":"2026-12-16""#))
    }

    /// Written in a format this app does not know yet: left alone until the
    /// app is updated.
    @Test func aNewerDocumentIsNotHalfRead() throws {
        var newer = Self.sample
        newer.syncFormat = 4
        #expect(throws: SyncDocument.ReadError.tooNew(4)) { try SyncDocument.read(from: newer.encoded()) }
    }

    /// Format 2 was the inbox, read by `InboxFile`: nothing here reads it as
    /// a document.
    @Test func anOlderFormatIsNoDocument() throws {
        var older = Self.sample
        older.syncFormat = 2
        #expect(throws: SyncDocument.ReadError.unreadable) { try SyncDocument.read(from: older.encoded()) }
    }

    @Test func whatIsNoDocumentIsUnreadable() {
        #expect(throws: SyncDocument.ReadError.unreadable) { try SyncDocument.read(from: Data("backup".utf8)) }
        #expect(throws: SyncDocument.ReadError.unreadable) { try SyncDocument.read(from: Data(#"{"syncFormat":3}"#.utf8)) }
    }

    /// The file carries whole seconds. A reading taken to the fraction would
    /// differ from the same reading kept in a file, and every run would see
    /// a change that is none.
    @Test func momentsAreCarriedToTheSecond() throws {
        var document = SyncDocument()
        document.workouts[Self.id] = SyncDocument.Workout(
            name: "Legs", date: Self.date("2026-12-14T08:00:00Z").addingTimeInterval(0.4), notes: "",
            durationSeconds: nil, gym: nil, healthImport: nil, exercises: []
        )
        let canonical = try document.canonical()
        #expect(canonical != document)
        #expect(canonical.workouts[Self.id]?.date == Self.date("2026-12-14T08:00:00Z"))
        #expect(try canonical.canonical() == canonical)
    }
}
