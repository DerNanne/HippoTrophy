import Foundation
import SwiftData

/// A point in the store's history, and how it was read there. As long as the
/// store is still there, it reads the same again — and reading all of it
/// takes long enough to be felt, while asking for this does not.
nonisolated struct StoreMark: Codable, Equatable {
    /// The last transaction: every save of a change is one, whoever made it.
    var token: DefaultHistoryToken
    /// What else decides what is read: the app, the time zone for what is
    /// planned, and whether what was measured is the sync's to see.
    var build: Int
    var timeZone: String
    var withHealthData: Bool

    /// Nil for a store without a history: then it is read every time.
    /// Nothing may be waiting in the context to be saved.
    @MainActor
    init?(_ context: ModelContext, build: Int, calendar: Calendar, withHealthData: Bool) throws {
        var last = HistoryDescriptor<DefaultHistoryTransaction>(sortBy: [SortDescriptor(\.transactionIdentifier, order: .reverse)])
        last.fetchLimit = 1
        guard let token = try context.fetchHistory(last).first?.token else { return nil }
        self.token = token
        self.build = build
        timeZone = calendar.timeZone.identifier
        self.withHealthData = withHealthData
    }
}
