import Foundation

/// What Apple Health should hold of the workouts finished, changed or removed
/// lately, until it does. Kept for a few days and compared again whenever
/// something moves: the watch's own entry may arrive long after the workout
/// was finished here, and a locked iPhone does not let anyone look.
///
/// Decides only; `HealthKeeper` carries out.
nonisolated struct HealthLedger: Codable, Equatable {
    enum Target: Codable, Equatable {
        /// The entry, known in full.
        case entry(HealthEntry)
        /// An entry that may be there, after its workout was changed. What
        /// it was is only known once it was looked up.
        case following(kind: WorkoutKind, date: Date, seconds: TimeInterval?)
        case gone
    }

    struct Wish: Codable, Equatable {
        var target: Target
        /// Whether to save one where there is none. Off once one was there:
        /// taken away in the Health app, it does not come back.
        var creates: Bool
        var isMeasured: Bool
        var notedAt: Date
        /// The last version written for this, which is left alone however it
        /// reads.
        var writtenVersion: Int?
    }

    enum Step: Equatable {
        case save(HealthEntry, of: UUID, version: Int, isMeasured: Bool)
        case remove(UUID)
    }

    private(set) var wishes: [UUID: Wish] = [:]

    /// The version of an entry the iPhone saves first. The watch counts from
    /// the time it saves at, so what was measured wins, whichever came first.
    static let firstVersion = 1
    static let keptFor: TimeInterval = 3 * 24 * 60 * 60

    /// A workout was finished, or is to be in Health after all.
    mutating func want(_ entry: HealthEntry, of id: UUID, creates: Bool, isMeasured: Bool, at now: Date) {
        wishes[id] = Wish(target: .entry(entry), creates: creates || owesEntry(id), isMeasured: isMeasured, notedAt: now)
    }

    /// A workout was changed: its entry goes along, if there is one.
    mutating func follow(_ id: UUID, kind: WorkoutKind, date: Date, seconds: TimeInterval?, isMeasured: Bool, at now: Date) {
        let target: Target = switch wishes[id]?.target {
        case .entry(let entry): .entry(entry.following(kind: kind, date: date, seconds: seconds))
        case .gone: .gone
        case .following, nil: .following(kind: kind, date: date, seconds: seconds)
        }
        wishes[id] = Wish(target: target, creates: owesEntry(id), isMeasured: isMeasured, notedAt: now)
    }

    /// Kept for a while too: the watch's entry may still be on its way.
    mutating func wantGone(_ id: UUID, at now: Date) {
        wishes[id] = Wish(target: .gone, creates: false, isMeasured: false, notedAt: now)
    }

    /// The watch handed over what it measured.
    mutating func measured(_ id: UUID) {
        wishes[id]?.isMeasured = true
    }

    /// The workout is gone and its entry stays as it is.
    mutating func forget(_ id: UUID) {
        wishes[id] = nil
    }

    mutating func forgetOld(at now: Date) {
        wishes = wishes.filter { now.timeIntervalSince($0.value.notedAt) < Self.keptFor }
    }

    private func owesEntry(_ id: UUID) -> Bool {
        wishes[id].map { $0.creates && $0.target != .gone } ?? false
    }

    /// Whether the workout counts as in Health, going by what was found there.
    func holds(_ id: UUID, found: Bool) -> Bool {
        wishes[id]?.target == .gone ? false : found
    }

    /// What is to be done, given what Health holds now.
    mutating func steps(found: [UUID: StoredHealthEntry]) -> [Step] {
        wishes.keys.sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            guard var wish = wishes[id] else { return nil }
            defer { wishes[id] = wish }
            guard let stored = found[id] else {
                guard wish.creates, case .entry(let entry) = wish.target, entry.seconds > 0 else { return nil }
                return .save(entry, of: id, version: Self.firstVersion, isMeasured: wish.isMeasured)
            }
            wish.creates = false
            let wanted: HealthEntry
            switch wish.target {
            case .gone:
                return .remove(id)
            case .entry(let entry):
                wanted = entry
            case .following(let kind, let date, let seconds):
                wanted = stored.entry.following(kind: kind, date: date, seconds: seconds)
                wish.target = .entry(wanted)
            }
            guard stored.version != wish.writtenVersion, !stored.entry.matches(wanted), wanted.seconds > 0 else { return nil }
            return .save(wanted, of: id, version: stored.version + 1, isMeasured: stored.isMeasured || wish.isMeasured)
        }
    }

    /// `entry` was saved. Where something else is wanted by now, that is
    /// still to be done.
    mutating func wrote(_ entry: HealthEntry, of id: UUID, version: Int) {
        guard wishes[id]?.target == .entry(entry) else { return }
        wishes[id]?.writtenVersion = version
        wishes[id]?.creates = false
    }
}
