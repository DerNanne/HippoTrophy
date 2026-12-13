import Foundation
import Testing
@testable import HippoTrophy

struct LiveHeartRateTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aReadingIsShownForHalfAMinute() {
        let reading = LiveHeartRate(beatsPerMinute: 124, at: now)
        #expect(reading.freshUntil(receivedAt: now) == now.addingTimeInterval(30))
        #expect(reading.freshUntil(receivedAt: now.addingTimeInterval(10)) == now.addingTimeInterval(30))
        #expect(reading.freshUntil(receivedAt: now.addingTimeInterval(30)) == nil)
    }

    @Test func aWatchWithItsClockAheadDoesNotKeepAReadingAlive() {
        let reading = LiveHeartRate(beatsPerMinute: 124, at: now.addingTimeInterval(300))
        #expect(reading.freshUntil(receivedAt: now) == now.addingTimeInterval(30))
    }

    @Test func theWatchSendsOnlyWhileTheIPhoneKeepsAsking() {
        var demand = LiveHeartRateDemand()
        #expect(!demand.isOpen(at: now))
        demand.asked(at: now)
        #expect(demand.isOpen(at: now.addingTimeInterval(59)))
        #expect(!demand.isOpen(at: now.addingTimeInterval(60)))
        demand.asked(at: now.addingTimeInterval(40))
        #expect(demand.isOpen(at: now.addingTimeInterval(90)))
        demand.ended()
        #expect(!demand.isOpen(at: now.addingTimeInterval(41)))
    }

    /// One question lost on the way leaves no gap.
    @Test func theIPhoneAsksTwiceBeforeTheWatchGivesUp() {
        #expect(LiveHeartRateDemand.asksAgainAfter * 2 < .seconds(LiveHeartRateDemand.lasts))
    }

    @Test func aReadingSurvivesTheWay() throws {
        let reading = LiveHeartRate(beatsPerMinute: 124, at: now)
        #expect(try WatchWire.decode(LiveHeartRate.self, from: WatchWire.encode(reading)) == reading)
    }
}
