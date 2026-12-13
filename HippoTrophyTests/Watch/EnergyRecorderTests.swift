import Foundation
import Testing
@testable import HippoTrophy

struct EnergyRecorderTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    @Test func nothingCountedIsNothing() {
        #expect(EnergyRecorder().energy() == nil)
        var recorder = EnergyRecorder()
        recorder.count(active: 0, resting: nil, at: start)
        #expect(recorder.energy() == nil)
    }

    @Test func theLastSumCounts() {
        var recorder = EnergyRecorder()
        for second in stride(from: 0, through: 605, by: 5) {
            recorder.count(active: Double(second) / 10, resting: Double(second) / 50, at: start + Double(second))
        }
        #expect(recorder.energy() == BurnedEnergy(active: 61, resting: 12))
        // In the middle of a minute, and before anything.
        #expect(recorder.energy(until: start + 330) == BurnedEnergy(active: 33, resting: 7))
        #expect(recorder.energy(until: start - 10) == nil)
    }

    /// The watch was restarted in the workout: it counts from nothing again.
    @Test func aMeasurementBegunAnewAddsToTheFirst() {
        var recorder = EnergyRecorder()
        recorder.count(active: 100, resting: 20, at: start)
        recorder.count(active: 3, resting: 1, at: start + 100)
        recorder.count(active: 50, resting: 10, at: start + 200)
        #expect(recorder.energy() == BurnedEnergy(active: 150, resting: 30))
    }

    @Test func withoutTheRestingPartThereIsNoTotal() {
        var recorder = EnergyRecorder()
        recorder.count(active: 100, resting: nil, at: start)
        #expect(recorder.energy()?.total == nil)
        #expect(recorder.energy()?.active == 100)
    }
}
