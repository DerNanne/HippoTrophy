import Foundation
import SwiftData
import Testing
@testable import HippoTrophy

/// A planned workout trained on one device while another one changes it: what
/// was trained is a workout, and what was changed stays a plan.
@MainActor
struct PlanSyncTests {
    typealias Device = SyncTestDevice

    let server = MemorySyncServer()
    let clock = SyncTestClock()
    private let defaults = UserDefaults(suiteName: "PlanSyncTests-\(UUID())") ?? .standard

    private func pair() async throws -> (Device, Device) {
        try await Device.pair(on: server, clock: clock) { device in
            let plan = try device.addTemplate("Push")
            plan.plannedFor = WebExport.calendar.startOfDay(for: clock.now)
        }
    }

    private func sync(_ devices: Device..., sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for device in devices {
            #expect(try await device.run.run() == .synced, sourceLocation: sourceLocation)
            clock.advance()
        }
    }

    /// On both devices one workout, and the plan with these notes, if any.
    private func expect(_ devices: Device..., plan: String?, sourceLocation: SourceLocation = #_sourceLocation) throws {
        for device in devices {
            #expect(try device.templates.map(\.notes) == (plan.map { [$0] } ?? []), sourceLocation: sourceLocation)
            #expect(try device.workouts.map(\.name) == ["Push"], sourceLocation: sourceLocation)
        }
    }

    // MARK: Trained on the iPhone

    /// Nothing comes in while it is trained, and the plan it used up is back
    /// with what the other device did to it.
    @Test(arguments: [true, false]) func trainedHereAPlanChangedThereStays(isChanged: Bool) async throws {
        let (one, other) = try await pair()
        let running = RunningWorkoutCenter(defaults: defaults)
        let plan = try other.templates[0]
        let workout = plan.copy(dated: clock.now)
        other.context.insert(workout)
        try other.save()
        running.start(workout.id, at: clock.now, usesUpID: plan.id, initialSnapshot: nil)
        other.isTraining = true

        if isChanged { try one.templates[0].notes = "Go easy" }
        try await sync(one)
        #expect(try await other.run.run() == .resting)
        #expect(try other.templates.map(\.notes) == [""])

        clock.advance()
        TrainingEnd.finish(workout, at: clock.now, running: running, in: other.context)
        try other.save()
        other.isTraining = false
        try await sync(other, one)
        try expect(one, other, plan: isChanged ? "Go easy" : nil)
        #expect(other.run.notice?.items.map(\.remark) == (isChanged ? [.kept(deletedBy: .own)] : nil))
    }

    // MARK: Trained on the watch

    /// The iPhone has the change already when it hears of the workout, and
    /// the watch started from the plan as it was.
    @Test(arguments: [true, false]) func trainedOnTheWatchAPlanChangedThereStays(isChanged: Bool) async throws {
        let (one, other) = try await pair()
        var log = WatchLog()
        log.receive(try WatchContextBuilder(context: other.context, defaults: defaults).make(running: nil, watchWorkoutID: nil, applied: [:]))

        if isChanged { try one.templates[0].notes = "Go easy" }
        try await sync(one, other)
        #expect(try other.templates.map(\.notes) == [isChanged ? "Go easy" : ""])

        log.start(try #require(log.templates.first), at: clock.now)
        clock.advance()
        log.finish(openSets: .markDone, at: clock.now)
        let operations = WatchOperations(context: other.context, running: RunningWorkoutCenter(defaults: defaults), defaults: defaults) { _ in }
        _ = try #require(operations.apply(log.pending, after: [:]))
        try await sync(other, one)
        try expect(one, other, plan: isChanged ? "Go easy" : nil)
    }
}
