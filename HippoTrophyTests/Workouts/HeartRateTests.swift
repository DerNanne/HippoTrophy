import Foundation
import Testing
@testable import HippoTrophy

struct HeartRateRecorderTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func recorded(_ readings: [(second: Double, beats: Double)]) -> HeartRateRecorder {
        var recorder = HeartRateRecorder()
        for reading in readings { recorder.add(reading.beats, at: start + reading.second) }
        return recorder
    }

    @Test func tenSecondsBecomeTheirMean() throws {
        let rate = try #require(recorded([(0, 100), (4, 110), (8, 120), (12, 130)]).heartRate())
        #expect(rate.parts == [HeartRatePart(startedAt: start, secondsPerValue: 10, values: [110, 130])])
        #expect(rate.average == 120)
        #expect(rate.maximum == 130)
    }

    /// A short peak a mean would swallow.
    @Test func theHighestIsASingleReading() throws {
        let rate = try #require(recorded([(0, 100), (4, 180), (8, 110)]).heartRate())
        #expect(rate.maximum == 180)
        #expect(rate.parts[0].values == [130])
    }

    @Test func aShortGapIsBridgedAndALongOneIsAGap() throws {
        let rate = try #require(recorded([(0, 100), (30, 120), (300, 90)]).heartRate())
        #expect(rate.parts.map(\.values) == [[100, 100, 100, 120], [90]])
        #expect(rate.parts[1].startedAt == start + 300)
    }

    @Test func onlyWhatWasMeasuredBeforeTheEndCounts() throws {
        let recorder = recorded([(0, 100), (10, 120), (20, 180), (400, 60)])
        let rate = try #require(recorder.heartRate(until: start + 20))
        #expect(rate.parts.map(\.values) == [[100, 120]])
        #expect(rate.maximum == 120)
        #expect(recorder.heartRate(until: start - 5) == nil)
    }

    @Test func nothingMeasuredIsNoHeartRate() {
        #expect(HeartRateRecorder().heartRate() == nil)
        #expect(recorded([(0, 0)]).heartRate() == nil)
    }

    /// A backup keeps whole seconds, so nothing finer is kept at all.
    @Test func aPartStartsOnAWholeSecond() throws {
        let rate = try #require(recorded([(0.7, 100)]).heartRate())
        #expect(rate.parts[0].startedAt == start)
    }

    @Test func joinedByHowLongEachWasMeasured() {
        let long = HeartRate(average: 100, maximum: 130, parts: [HeartRatePart(startedAt: start + 600, secondsPerValue: 10, values: Array(repeating: 100, count: 30))])
        let short = HeartRate(average: 140, maximum: 160, parts: [HeartRatePart(startedAt: start, secondsPerValue: 10, values: Array(repeating: 140, count: 10))])
        let both = long.joined(with: short)
        #expect(both.average == 110)
        #expect(both.maximum == 160)
        #expect(both.parts.map(\.startedAt) == [start, start + 600])
    }
}

struct HeartRateCourseTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func rate(_ parts: [(second: Double, values: [Int])]) -> HeartRate {
        HeartRate(average: 100, maximum: 156, parts: parts.map { HeartRatePart(startedAt: start + $0.second, secondsPerValue: 10, values: $0.values) })
    }

    @Test func theCourseRunsInMinutes() {
        let points = HeartRateCourse.points(of: rate([(0, [90, 95, 100, 105, 110, 115, 120])]))
        #expect(points.first?.minute == 0)
        #expect(points.last?.minute == 1)
        #expect(Set(points.map(\.line)) == [0])
    }

    /// A strap loose for two minutes shows as that; a workout taken up again
    /// after an hour does not stretch the curve over it.
    @Test func aLongBreakIsShownShort() {
        let loose = HeartRateCourse.points(of: rate([(0, [90, 95]), (140, [100])]))
        #expect(loose.map(\.minute) == [0, 10.0 / 60, 140.0 / 60])
        #expect(loose.last?.line == 1)
        let resumed = HeartRateCourse.points(of: rate([(0, [90, 95]), (3620, [100])]))
        #expect(resumed.last?.minute == 80.0 / 60)
    }

    @Test(arguments: [(1.0, [0, 1]), (2.5, [0, 1, 2]), (4.9, [0, 1, 2, 3, 4]), (5, [0, 2, 4]), (69, [0, 15, 30, 45, 60]), (200, [0, 60, 120, 180]), (600, [0, 151, 302, 453])])
    func noMinuteIsNamedTwice(minutes: Double, marks: [Int]) {
        #expect(HeartRateCourse.marks(upTo: minutes) == marks)
    }

    @Test func theRangeLeavesRoomAroundTheCurve() {
        #expect(HeartRateCourse.range(of: rate([(0, [92, 134])])) == 80...160)
    }
}
