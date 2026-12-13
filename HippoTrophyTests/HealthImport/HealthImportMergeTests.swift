import Foundation
import HealthKit
import Testing
@testable import HippoTrophy

/// What a workout takes from Apple Health and what it keeps.
struct HealthImportMergeTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func beats(_ average: Int, at minute: Int, minutes: Int = 10) -> HeartRate {
        HeartRate(average: average, maximum: average + 20, parts: [
            HeartRatePart(startedAt: start + TimeInterval(minute * 60), secondsPerValue: 10, values: Array(repeating: average, count: minutes * 6)),
        ])
    }

    private func find(
        at minute: Int, minutes: Int, trained: Int? = nil, beats average: Int? = nil, active: Int? = nil, resting: Int? = nil,
        source: String = "Apple Watch"
    ) -> HealthImportFind {
        let from = start + TimeInterval(minute * 60)
        return HealthImportFind(
            candidate: HealthImportCandidate(
                id: UUID(), activityRawValue: Int(HKWorkoutActivityType.cycling.rawValue), source: source,
                start: from, end: from + TimeInterval(minutes * 60), trainedSeconds: (trained ?? minutes) * 60,
                energy: active.map { BurnedEnergy(active: $0, resting: resting) }
            ),
            heartRate: average.map { beats($0, at: minute, minutes: minutes) }
        )
    }

    @Test func aNewWorkoutIsWhatWasRecorded() {
        let result = HealthImportMeasurement().adding([find(at: 0, minutes: 55, trained: 50, beats: 130, active: 400, resting: 70)], creating: true)
        #expect(result.date == start)
        #expect(result.durationSeconds == 50 * 60)
        #expect(result.heartRate?.average == 130)
        #expect(result.energy?.total == 470)
        #expect(result.healthImport?.createdWorkout == true)
        #expect(result.healthImport?.entries.map(\.seconds) == [55 * 60])
    }

    @Test func aWorkoutWithoutATimeTakesIt() {
        let here = HealthImportMeasurement(date: start + 1200)
        let result = here.adding([find(at: 0, minutes: 60, beats: 110)], creating: false)
        #expect(result.date == start)
        #expect(result.durationSeconds == 3600)
        #expect(result.healthImport?.createdWorkout == false)
    }

    @Test func aTimedWorkoutKeepsItsTime() {
        let here = HealthImportMeasurement(date: start + 60, durationSeconds: 3000)
        let result = here.adding([find(at: 0, minutes: 60, beats: 110, active: 300)], creating: false)
        #expect(result.date == start + 60)
        #expect(result.durationSeconds == 3000)
        #expect(result.heartRate?.average == 110)
        #expect(result.energy == BurnedEnergy(active: 300))
    }

    @Test func whatWasMeasuredHereStays() {
        let own = beats(120, at: 0, minutes: 60)
        let here = HealthImportMeasurement(date: start, durationSeconds: 3600, heartRate: own, energy: BurnedEnergy(active: 350, resting: 90))
        let once = here.adding([find(at: 0, minutes: 30, beats: 140, active: 200)], creating: false)
        #expect(once.heartRate == own)
        #expect(once.energy == here.energy)
        // Nor does the next one slip in because something was imported before.
        let twice = once.adding([find(at: 70, minutes: 20, beats: 150, active: 100)], creating: false)
        #expect(twice.heartRate == own)
        #expect(twice.energy == here.energy)
        #expect(twice.healthImport?.entries.map(\.gaveHeartRate) == [false, false])
    }

    /// Measured before the app kept calories: those come from Apple, and the
    /// heart rate stays.
    @Test func onlyWhatIsMissingIsTaken() {
        let own = beats(120, at: 0, minutes: 60)
        let here = HealthImportMeasurement(date: start, durationSeconds: 3600, heartRate: own)
        let result = here
            .adding([find(at: 0, minutes: 60, beats: 140, active: 200)], creating: false)
            .adding([find(at: 61, minutes: 20, beats: 140, active: 100)], creating: false)
        #expect(result.heartRate == own)
        #expect(result.energy?.active == 300)
    }

    @Test func onePartAfterTheOtherAddsUp() {
        let here = HealthImportMeasurement(date: start)
        let strength = find(at: 0, minutes: 40, beats: 100, active: 200, resting: 50)
        let ride = find(at: 41, minutes: 20, beats: 130, active: 150, resting: 25)
        let result = here.adding([ride, strength], creating: false)
        #expect(result.date == start)
        #expect(result.durationSeconds == 3600)
        #expect(result.heartRate?.average == 110)
        #expect(result.energy == BurnedEnergy(active: 350, resting: 75))
        // The same in two goes, the first already here.
        var later = here.adding([strength], creating: false).adding([ride], creating: false)
        #expect(later.heartRate == result.heartRate)
        #expect(later.energy == result.energy)
        // The time is the workout's own by then.
        #expect(later.durationSeconds == 2400)
        later.durationSeconds = result.durationSeconds
        #expect(later == result)
    }

    /// Recorded by a watch and a phone at once: the fuller one counts.
    @Test func twoAtOnceCountOnce() {
        let phone = find(at: 0, minutes: 61, active: 500, source: "Ride Log")
        let watch = find(at: 1, minutes: 58, beats: 130, active: 420, resting: 70)
        let result = HealthImportMeasurement().adding([phone, watch], creating: true)
        #expect(result.energy == BurnedEnergy(active: 420, resting: 70))
        #expect(result.heartRate?.average == 130)
        #expect(result.durationSeconds == 58 * 60)
        #expect(result.healthImport?.entries.count == 2)
        // Brought in on another day, it changes nothing.
        let later = HealthImportMeasurement().adding([watch], creating: true).adding([phone], creating: false)
        #expect(later.energy == result.energy)
        #expect(later.healthImport == result.healthImport)
        #expect(later.healthImport?.entries.map(\.gaveEnergy) == [false, true])
    }

    @Test func whatIsMissingIsFilledInByTheOther() {
        let phone = find(at: 0, minutes: 60, active: 500)
        let strap = find(at: 0, minutes: 50, beats: 130)
        let result = HealthImportMeasurement().adding([phone, strap], creating: true)
        #expect(result.energy?.active == 500)
        #expect(result.heartRate?.average == 130)
        #expect(result.durationSeconds == 3600)
    }

    /// Worn for the last ten minutes only, the watch has more to say about
    /// them and nothing about the rest.
    @Test func aFullerPartIsNotTheWhole() {
        let phone = find(at: 0, minutes: 60, active: 500, source: "Ride Log")
        let watch = find(at: 50, minutes: 10, beats: 150, active: 90, resting: 15)
        let result = HealthImportMeasurement().adding([watch, phone], creating: true)
        #expect(result.date == start)
        #expect(result.durationSeconds == 3600)
        #expect(result.energy == BurnedEnergy(active: 500))
        #expect(result.heartRate?.average == 150)
    }

    @Test func theDistanceIsOfTheWholeWay() {
        func ride(at minute: Int, minutes: Int, beats: Int? = nil, kilometers: Double?) -> HealthImportFind {
            var find = find(at: minute, minutes: minutes, beats: beats)
            find.candidate.kilometers = kilometers
            return find
        }
        let halves = [ride(at: 0, minutes: 30, beats: 130, kilometers: 10), ride(at: 30, minutes: 30, beats: 140, kilometers: 11.004)]
        #expect(HealthImportFind.kilometers(of: halves + [ride(at: 0, minutes: 60, kilometers: 20.5)]) == 20.5)
        #expect(HealthImportFind.kilometers(of: halves + [ride(at: 0, minutes: 60, kilometers: nil)]) == 21)
        #expect(HealthImportFind.kilometers(of: [ride(at: 0, minutes: 60, kilometers: nil)]) == nil)
    }

    @Test func caloriesKnownInPartHaveNoTotal() {
        #expect(BurnedEnergy(active: 100, resting: 20).joined(with: BurnedEnergy(active: 50)) == BurnedEnergy(active: 150))
        #expect(BurnedEnergy(active: 320, resting: 90).text == "320 kcal active · 410 total")
        #expect(BurnedEnergy(active: 320).text == "320 kcal active")
    }

    /// Apple's recordings carry the name the owner gave the device.
    @Test func theOwnersNameStaysOutOfTheSource() {
        #expect(HealthSource.name(bundleID: "com.apple.health.0A1B", productType: "Watch7,17", name: "Sam’s Watch") == "Apple Watch")
        #expect(HealthSource.name(bundleID: "com.apple.health.0A1B", productType: "iPhone18,3", name: "Sam’s iPhone") == "iPhone")
        #expect(HealthSource.name(bundleID: "com.apple.Health", productType: "iPhone18,3", name: "Health") == "Health App")
        #expect(HealthSource.name(bundleID: "org.example.ridelog", productType: "Watch7,17", name: "Ride Log") == "Ride Log")
    }
}
