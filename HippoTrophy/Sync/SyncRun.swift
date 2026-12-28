import Foundation
import SwiftData

/// Brings this device and the server to the same state: fetches, merges,
/// writes into the store, writes to the server. What is decided on the way
/// is decided in `SyncPlan` and `SyncAnchor`; here it is done, in an order
/// that can be broken off anywhere.
///
/// What happens to the store happens in one go on the main actor — look at
/// it, merge, write, look again — so nothing the user does falls in between.
/// Only fetching, sending and loading photos take their time.
@MainActor
final class SyncRun {
    enum Outcome: Equatable {
        /// Both hold the same now.
        case synced
        /// A workout is being trained, or something edited that rests on what
        /// the store says: nothing is looked at, fetched or sent.
        case resting
        /// Both this device and the server have data, and neither began with
        /// the other's: whose stand is the user's to say.
        case needsChoice
        /// More would go than goes by accident: the user says yes first.
        case needsConfirmation(DeletionBrake.Deletions)
        /// Another device wrote a newer format: an update first.
        case needsUpdate
        /// The server has too much to do, or others keep writing: again in a
        /// while.
        case later
        case alreadyRunning
    }

    /// What the user is asked, with what they have to know for the answer.
    enum Question: Equatable {
        /// Both have data, and one of the two has to give way.
        case whoseData(here: SyncStand, onServer: SyncStand)
        /// A lot would be deleted.
        case deletions(DeletionBrake.Deletions, here: DeletionList, onServer: DeletionList)
    }

    enum Problem: Error, Equatable {
        /// What came as a photo is not the photo asked for.
        case wrongPhoto(String)
        /// The server asks for photos this device does not have either.
        case photosMissing(Set<String>)
        /// The server says the document is the one known here, and none is.
        case unaskedAnswer
    }

    /// The end of the app, as the tests have it come: nothing is put in order
    /// after it.
    protocol Interruption: Error {}

    /// What a run has just done, each a place where it may end: the app is
    /// quit, the network goes. For the tests, which end it at every one.
    enum Step: CaseIterable {
        case fetched, stamped, gotPhoto, keptNext, wroteStore, savedStore, keptAnchor, told, sentPhoto, sentDocument, confirmed
    }

    private let context: ModelContext
    private let server: any SyncServer
    private let files: SyncFiles
    private let device: SyncID
    private let build: Int
    private let calendar: () -> Calendar
    private let isResting: @MainActor () -> Bool
    private let withHealthData: @MainActor () -> Bool
    private let now: () -> Date
    private let pause: (Duration) async throws -> Void
    private let tell: (SyncNews) -> Void
    private let brings: () -> Void
    private let after: (Step) throws -> Void
    private let save: () throws -> Void

    private var isRunning = false
    /// What a run stopped for, until it is answered or a later one gets past
    /// it. One that does not even get there leaves it open.
    private(set) var question: Question?
    /// The server's document that was asked about.
    private var asked: SyncDocument?
    /// What the user may want to know about, until they closed it, and to
    /// look up until there is something new.
    var notice: SyncNotice? {
        try? loadNotice()
        return told.notice
    }
    /// What Apple Health is yet to hear of.
    var healthNews: HealthNews {
        try? loadNotice()
        return told.health
    }
    /// As in their files, once they were read.
    private var told = Told()
    private var isNoticeLoaded = false
    /// Whether the notice is in its file as it is here.
    private var isNoticeKept = true
    /// As it is in the file, once it was read.
    private var anchor: SyncAnchor?
    private var isLoaded = false
    /// Whether nothing is left of a run that did not get to its end, in this
    /// life of the app or the one before: no next anchor, nothing untold.
    private var isSettled = false
    /// Whether the store was saved and `anchor` is the next one already, for
    /// certain, whatever its file says.
    private var isSaved = false
    /// Whether the file says what `anchor` does: not where it could not be
    /// written.
    private var isKept = true

    /// How often a run starts over because somebody else wrote: at once, and
    /// then with a pause before each.
    private static let quickRounds = 3
    private static let rounds = 6

    /// - Parameters:
    ///   - files: the sync's own folder, for this store alone.
    ///   - device: what this device goes by, kept where a backup does not
    ///     carry it to another one.
    ///   - tell: for the tests: what a merge did to the store, once that is
    ///     saved and in the notice.
    ///   - brings: workouts, templates or exercises are about to come into
    ///     the store.
    ///   - after: for the tests — see `Step` and `Interruption`.
    ///   - save: for the tests, where a save fails.
    init(
        context: ModelContext,
        server: any SyncServer,
        files: SyncFiles,
        device: SyncID,
        build: Int,
        calendar: @escaping () -> Calendar = { .current },
        isResting: @escaping @MainActor () -> Bool,
        withHealthData: @escaping @MainActor () -> Bool,
        now: @escaping () -> Date = { .now },
        pause: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        tell: @escaping (SyncNews) -> Void = { _ in },
        brings: @escaping () -> Void = {},
        after: @escaping (Step) throws -> Void = { _ in },
        save: (() throws -> Void)? = nil
    ) {
        self.context = context
        self.server = server
        self.files = files
        self.device = device
        self.build = build
        self.calendar = calendar
        self.isResting = isResting
        self.withHealthData = withHealthData
        self.now = now
        self.pause = pause
        self.tell = tell
        self.brings = brings
        self.after = after
        self.save = save ?? { try context.save() }
    }

    // MARK: - From outside

    /// Finds out how far a run got that did not get to its end, and goes on
    /// from there. The first thing after the store is open. It changes
    /// nothing in the store: what did not get there, the next run brings.
    /// Where this fails it is done with the next run or stamp.
    ///
    /// Where every run got to its end, nothing is even read: this is part of
    /// every launch.
    func recover() throws {
        guard files.hasOpenEnds else { return }
        try load()
    }

    /// Notes what changed here, without the server: at the end of a workout
    /// and when the app goes away, so that a change carries about the time it
    /// was made.
    func stamp() throws {
        guard !isResting() else { return }
        try load()
        guard var anchor else { return }
        let look = try look()
        anchor.stamp(look.document, withHealthData: withHealthData(), at: now())
        anchor.mark = look.mark
        try keep(anchor)
    }

    /// The user's yes to what a run stopped for. The next one goes on.
    func confirm(_ deletions: DeletionBrake.Deletions) throws {
        try load()
        guard var anchor else { return }
        anchor.confirmed = deletions
        try keep(anchor)
        (question, asked) = (nil, nil)
    }

    /// The user's no: the next run brings back what would have gone.
    func refuse(_ deletions: DeletionBrake.Deletions) throws {
        try load()
        // Nothing was asked, or it has settled itself since.
        guard var anchor, let asked else { return }
        anchor.refuse(deletions, server: asked)
        try keep(anchor)
        (question, self.asked) = (nil, nil)
    }

    // MARK: The notice

    /// The user has seen it.
    func closeNotice() throws {
        guard var notice else { return }
        notice.isClosed = true
        try keep(notice)
    }

    /// Apple Health still has these, though another device deleted them.
    func foundInHealth(_ workouts: Set<SyncID>) throws {
        guard var notice, !workouts.isEmpty else { return }
        notice.foundInHealth(workouts)
        try keep(notice)
    }

    func tookOutOfHealth(_ workouts: Set<SyncID>) throws {
        guard var notice else { return }
        notice.tookOutOfHealth(workouts)
        try keep(notice)
    }

    func heardInHealth(_ heard: HealthNews) throws {
        var news = healthNews
        news.subtract(heard)
        try keep(news)
    }

    /// Takes back what came, one item or all of it, as a change made here:
    /// the next run brings it to the others. Needs the server only for a
    /// photo nobody has here. Nil where a run is going on, or there is
    /// nothing to take back.
    /// - Parameter check: throws where this is no time for it.
    func undo(
        _ item: SyncRecord? = nil, evenIfChanged: Bool = false, check: () throws -> Void = {}
    ) async throws -> SyncNotice.Undo? {
        guard !isRunning else { return nil }
        isRunning = true
        defer { isRunning = false }
        try await loadAside()
        while true {
            // Once more after every photo: the user goes on meanwhile.
            try check()
            try load()
            guard let notice, var anchor else { return nil }
            var store = try look().document
            store.redirects = anchor.own.redirects
            let undo = try notice.undoing(item, evenIfChanged: evenIfChanged, in: store)
            let photos = try photosToFetch(for: undo.target, from: store, on: .replaced)
            guard photos.isEmpty else {
                for hash in photos.sorted() { try await fetchPhoto(hash, to: .replaced) }
                continue
            }
            // What is given up now may be wanted back next.
            try keepReplaced(undo.givenUp)
            sayWhatComes(from: store, to: undo.target)
            _ = try DocumentApplier.apply(undo.target, from: store, in: context, calendar: calendar()) { files.photo($0, on: .replaced) }
            // Until here nothing is remembered: ended now, it is a change of
            // the user's like any other.
            let since = try look()
            anchor.own.redirects = undo.target.redirects
            anchor.stamp(since.document, withHealthData: withHealthData(), at: now())
            anchor.mark = since.mark
            // They were asked already.
            anchor.confirmed.onServer.formUnion(DeletionBrake.deletions(from: store, to: undo.target))
            try keep(anchor)
            var health = healthNews
            health.add(undo, removed: notice.removedFromHealth)
            try keep(health)
            try keep(notice.having(undo, in: since.document))
            return undo
        }
    }

    /// - Parameter choice: the user's answer to `needsChoice`; looked at only
    ///   where the question still stands.
    func run(choosing choice: SyncAnchor.Choice? = nil) async throws -> Outcome {
        guard !isRunning else { return .alreadyRunning }
        isRunning = true
        defer { isRunning = false }
        do {
            return try await rounds(choice)
        } catch SyncServerError.busy {
            return .later
        } catch SyncDocument.ReadError.tooNew {
            return .needsUpdate
        }
    }

    // MARK: - One run

    private func rounds(_ choice: SyncAnchor.Choice?) async throws -> Outcome {
        for round in 0..<Self.rounds {
            if round >= Self.quickRounds { try await pause(.seconds(2)) }
            guard !isResting() else { return .resting }
            try await loadAside()
            try load()
            let state = try await fetch()
            try after(.fetched)
            switch try await bringIn(state, choice) {
            case .ended(let outcome):
                return outcome
            case .toSend(let document, let datasetId, let etag, let known):
                if let outcome = try await send(document, in: datasetId, over: etag, known: known) { return outcome }
            }
        }
        return .later
    }

    private struct Fetched {
        var datasetId: SyncID
        var etag: String?
        /// Nil where the server has none.
        var document: SyncDocument?
        var isUnchanged = false
    }

    private func fetch() async throws -> Fetched {
        let state = try await server.fetch(unless: anchor?.etag)
        switch state.content {
        case .empty:
            return Fetched(datasetId: state.datasetId)
        case .document(let data, let etag):
            let document = try await Task.detached(priority: .userInitiated) { try SyncDocument.read(from: data) }.value
            return Fetched(datasetId: state.datasetId, etag: etag, document: document)
        case .unchanged:
            guard let anchor, let etag = anchor.etag else { throw Problem.unaskedAnswer }
            return Fetched(datasetId: state.datasetId, etag: etag, document: anchor.base, isUnchanged: true)
        }
    }

    private enum Next {
        case ended(Outcome)
        /// - known: the photos the server has for certain.
        case toSend(SyncDocument, datasetId: SyncID, etag: String?, known: Set<String>)
    }

    /// Merges and writes into the store, getting the photos that takes
    /// first. With each that had to be fetched time has passed, so it begins
    /// anew.
    private func bringIn(_ state: Fetched, _ choice: SyncAnchor.Choice?) async throws -> Next {
        while true {
            guard !isResting() else { return .ended(.resting) }
            let store = try look()
            let server = state.document ?? SyncDocument()
            guard var anchor = begin(with: state, store: store, choice) else {
                ask(.whoseData(here: SyncStand(of: store.document), onServer: SyncStand(of: server)), over: server)
                return .ended(.needsChoice)
            }
            // Before anything is kept: where the two cannot be merged, the
            // user's choice was none.
            let isSame = state.isUnchanged && !anchor.hasNews && anchor.withheld.isEmpty
            let plan = isSame ? nil : try SyncPlan(anchor, server: server, etag: state.etag, withHealthData: withHealthData())
            // From here on it is as the user chose, or nobody asks any more,
            // wherever the run ends.
            if let plan, let deletions = plan.question {
                ask(.deletions(
                    deletions, here: DeletionList(deletions.here, in: plan.held), onServer: DeletionList(deletions.onServer, in: server)
                ), over: server)
            } else {
                (question, asked) = (nil, nil)
            }
            try keep(anchor)
            try after(.stamped)

            if let plan {
                if let deletions = plan.question { return .ended(.needsConfirmation(deletions)) }
                let photos = try photosToFetch(for: plan.target, from: plan.held, on: .coming)
                guard photos.isEmpty else {
                    for hash in photos.sorted() where !isResting() { try await fetchPhoto(hash, to: .coming) }
                    continue
                }
                anchor = try carryOut(plan)
            }
            guard anchor.hasNews else { return .ended(.synced) }
            return .toSend(anchor.own, datasetId: state.datasetId, etag: state.etag, known: server.photoHashes)
        }
    }

    private func ask(_ question: Question, over server: SyncDocument) {
        (self.question, asked) = (question, server)
    }

    /// What this run goes on from: the anchor with what changed here since,
    /// or the first one; nil where that takes the user's word.
    private func begin(with state: Fetched, store: Look, _ choice: SyncAnchor.Choice?) -> SyncAnchor? {
        var next = SyncAnchor.begin(
            from: anchor, datasetId: state.datasetId, etag: state.etag, document: state.document, isKnown: state.isUnchanged,
            store: store.document, withHealthData: withHealthData(), choice: choice, at: now()
        )
        next?.mark = store.mark
        next?.become(device)
        return next
    }

    // MARK: The store

    private struct Look {
        var document: SyncDocument
        var mark: StoreMark?
    }

    /// Saved first: what is looked at is what is there after the app was
    /// quit, too. Read only where something was saved since the last time;
    /// otherwise it says what it said.
    private func look() throws -> Look {
        if context.hasChanges { try save() }
        let mark = try mark()
        if let anchor, let mark, anchor.mark == mark { return Look(document: anchor.reading, mark: mark) }
        return Look(document: try read(), mark: mark)
    }

    private func read() throws -> SyncDocument {
        try DocumentReader.read(context, build: build, calendar: calendar())
    }

    private func mark() throws -> StoreMark? {
        try StoreMark(context, build: build, calendar: calendar(), withHealthData: withHealthData())
    }

    /// Writes the plan into the store and the anchor that goes with it. The
    /// next anchor is in its file before the store is saved, and only takes
    /// the place of the other after that: so whoever finds both knows that a
    /// run was broken off, and sees in the store how far it got.
    ///
    /// The photos have to be there. Nothing is rolled back — see
    /// `DocumentApplier`. Should the save fail, what came stays in the context
    /// and is saved with what the user does next.
    private func carryOut(_ plan: SyncPlan) throws -> SyncAnchor {
        var next = plan.anchor(withHealthData: withHealthData())
        (isSettled, isSaved) = (false, false)
        let unseen = try measuredUnseen(goingWith: plan)
        if let news = plan.news(with: next, unseen: unseen) {
            try keepReplaced(news.other)
            try files.keep(news)
        }
        if plan.changesStore {
            // Before the first object is touched: what can fail fails here.
            try files.keepNext(next)
            sayWhatComes(from: plan.held, to: plan.target)
            try after(.keptNext)
            _ = try DocumentApplier.apply(plan.target, from: plan.held, in: context, calendar: calendar()) { files.photo($0, on: .coming) }
            try after(.wroteStore)
            // What the store spells its own way is no change of the user's.
            let reads = plan.anchor(reading: try read(), withHealthData: withHealthData())
            if reads != next {
                try files.keepNext(reads)
                if let news = plan.news(with: reads, unseen: unseen) { try files.keep(news) }
            }
            next = reads
            if context.hasChanges { try save() }
            anchor = next
            isSaved = true
            try after(.savedStore)
        } else {
            try keep(next)
            try after(.keptAnchor)
        }
        try settle()
        if plan.changesStore {
            // Only known now, and not worth writing the file for once more:
            // it goes along with the next time.
            next.mark = try mark()
            (anchor, isKept) = (next, false)
        }
        return next
    }

    private func sayWhatComes(from held: SyncDocument, to target: SyncDocument) {
        if held.workouts != target.workouts || held.templates != target.templates || held.exercises != target.exercises { brings() }
    }

    /// What was measured over the workouts a run deletes, where the sync does
    /// not read it: nobody else has it.
    private func measuredUnseen(goingWith plan: SyncPlan) throws -> SyncAnchor.Versions {
        guard !withHealthData() else { return SyncAnchor.Versions() }
        let gone = Set(plan.held.workouts.keys).subtracting(plan.target.workouts.keys)
        guard !gone.isEmpty else { return SyncAnchor.Versions() }
        var document = SyncDocument()
        for session in try context.fetch(FetchDescriptor<WorkoutSession>()) where gone.contains(SyncID(session.id)) {
            document.measurements[SyncID(session.id)] = DocumentReader.measurements(of: session)
        }
        return SyncAnchor.Versions(of: Set(gone.map { SyncRecord(.measurements, $0) }), in: document)
    }

    // MARK: The files

    /// The file is three times everything the user has: read and taken apart
    /// beside the main actor, where there is time for it.
    private func loadAside() async throws {
        await loadNoticeAside()
        guard !isLoaded else { return }
        let files = files
        let anchor = try await Task.detached(priority: .userInitiated) { try files.anchor() }.value
        // Somebody may have needed it meanwhile, and gone on with it.
        guard !isLoaded else { return }
        (self.anchor, isLoaded) = (anchor, true)
    }

    private func load() throws {
        try loadNotice()
        if !isLoaded {
            anchor = try files.anchor()
            isLoaded = true
        }
        try settle()
        if var anchor, anchor.device != device {
            anchor.become(device)
            try keep(anchor)
        }
    }

    /// Brings to its end what a run left open, however far it got.
    private func settle() throws {
        guard !isSettled else { return }
        if let next = try files.next() {
            if isSaved {
                try files.takeNext()
                try after(.keptAnchor)
            } else if let known = anchor, let reached = next.reached(from: known, in: try look().document, withHealthData: withHealthData()) {
                if reached != next { try files.keepNext(reached) }
                try files.takeNext()
                anchor = reached
                try after(.keptAnchor)
            } else {
                try files.dropNext()
            }
        }
        if isSaved { try files.dropPhotos(on: .coming) }
        try tellNews()
        isSettled = true
    }

    /// Once the anchor says so. What was not told by the end of the app is
    /// told at the next start, and at worst twice.
    private func tellNews() throws {
        if let news = try files.news(), news.turn == anchor?.turn {
            var health = healthNews
            health.add(news, removed: notice?.removedFromHealth ?? [])
            try keep(health)
            try keep(SyncNotice.after(news, notice))
            tell(news)
        }
        guard files.hasNews else { return }
        try files.dropNews()
        try after(.told)
    }

    private struct Told {
        var notice: SyncNotice?
        var health = HealthNews()

        init() {}

        init(in files: SyncFiles) throws {
            (notice, health) = (try files.notice(), try files.healthNews() ?? HealthNews())
        }
    }

    private func loadNotice() throws {
        guard !isNoticeLoaded else { return }
        (told, isNoticeLoaded) = (try Told(in: files), true)
    }

    /// After a lot came the notice is large: read beside the main actor,
    /// where there is time for it.
    func loadNoticeAside() async {
        guard !isNoticeLoaded else { return }
        let files = files
        let told = try? await Task.detached(priority: .userInitiated) { try Told(in: files) }.value
        guard !isNoticeLoaded, let told else { return }
        (self.told, isNoticeLoaded) = (told, true)
    }

    private func keep(_ notice: SyncNotice?) throws {
        try loadNotice()
        guard notice != told.notice || !isNoticeKept else { return }
        // As with the anchor: shown even if the file cannot be written.
        (told.notice, isNoticeKept) = (notice, false)
        if let notice { try files.keep(notice) } else { try files.dropNotice() }
        isNoticeKept = true
        try files.dropPhotos(on: .replaced, but: notice?.photoHashes ?? [])
    }

    private func keep(_ news: HealthNews) throws {
        try loadNotice()
        guard news != told.health else { return }
        try files.keep(news)
        told.health = news
    }

    private func keep(_ anchor: SyncAnchor) throws {
        guard anchor != self.anchor || !isKept else { return }
        // Remembered even if the file cannot be written: what the store says
        // by now is known, and the file is written with the next look at it.
        self.anchor = anchor
        isKept = false
        try files.keep(anchor)
        isKept = true
    }

    // MARK: Photos

    /// One the store has is kept beside it first. It may go from one record
    /// to another, and the one it was on be deleted; and where nobody sent it
    /// yet, the server does not have it.
    private func photosToFetch(for target: SyncDocument, from held: SyncDocument, on shelf: SyncFiles.PhotoShelf) throws -> Set<String> {
        try keepPhotos(DocumentApplier.photosNeeded(for: target, from: held, in: context).filter { files.photo($0, on: shelf) == nil }, on: shelf)
    }

    /// Puts those the store has beside it, and says which it does not have.
    @discardableResult
    private func keepPhotos(_ hashes: Set<String>, on shelf: SyncFiles.PhotoShelf) throws -> Set<String> {
        guard !hashes.isEmpty else { return [] }
        let here = try storedPhotos(hashes)
        for (hash, data) in here { try files.keepPhoto(data, hash: hash, on: shelf) }
        return hashes.subtracting(here.keys)
    }

    /// Before they go from the store: nobody else need have them.
    private func keepReplaced(_ versions: SyncAnchor.Versions) throws {
        try keepPhotos(versions.document.photoHashes.filter { files.photo($0, on: .replaced) == nil }, on: .replaced)
    }

    private func fetchPhoto(_ hash: String, to shelf: SyncFiles.PhotoShelf) async throws {
        let data = try await server.photo(hash)
        guard DocumentReader.hash(of: data) == hash else { throw Problem.wrongPhoto(hash) }
        try files.keepPhoto(data, hash: hash, on: shelf)
        try after(.gotPhoto)
    }

    private func sendPhotos(_ hashes: Set<String>) async throws {
        guard !hashes.isEmpty else { return }
        let photos = try storedPhotos(hashes)
        guard photos.count == hashes.count else { throw Problem.photosMissing(hashes.subtracting(photos.keys)) }
        for (hash, data) in photos.sorted(by: { $0.key < $1.key }) where !isResting() {
            try await server.putPhoto(data, hash: hash)
            try after(.sentPhoto)
        }
    }

    private func storedPhotos(_ hashes: Set<String>) throws -> [String: Data] {
        let holders: [any PhotoHolder] = try context.fetch(FetchDescriptor<ExerciseDefinition>()) + context.fetch(FetchDescriptor<Machine>())
        var photos: [String: Data] = [:]
        for data in holders.compactMap({ $0.storedPhoto?.data }) {
            let hash = DocumentReader.hash(of: data)
            if hashes.contains(hash) { photos[hash] = data }
        }
        return photos
    }

    // MARK: The server

    /// Nil where somebody else wrote since, and the run starts over.
    private func send(_ document: SyncDocument, in datasetId: SyncID, over etag: String?, known: Set<String>) async throws -> Outcome? {
        let new = document.photoHashes.subtracting(known)
        if !new.isEmpty {
            try await sendPhotos(new.subtracting(try await server.photos()))
        }
        let data = try await Task.detached(priority: .userInitiated) { try document.encoded() }.value
        let write = SyncWrite(
            datasetId: datasetId, syncFormat: document.syncFormat, etag: etag, photos: document.photoHashes.sorted(), document: data
        )
        var asked: Set<String> = []
        while true {
            guard !isResting() else { return .resting }
            let answer = try await server.write(write)
            try after(.sentDocument)
            switch answer {
            case .stored(let etag):
                // What changed here meanwhile was stamped, or will be: it
                // differs from what is the base now.
                guard var anchor, anchor.datasetId == datasetId else { return .synced }
                anchor.confirm(document, etag: etag)
                try keep(anchor)
                try after(.confirmed)
                return .synced
            case .outdated, .datasetChanged:
                return nil
            case .formatTooOld:
                return .needsUpdate
            case .photosMissing(let hashes):
                // One it had before: the server lost it.
                guard asked.isDisjoint(with: hashes) else { throw Problem.photosMissing(hashes) }
                asked.formUnion(hashes)
                try await sendPhotos(hashes)
            }
        }
    }
}
