import ActivityKit
import Testing
@testable import HippoTrophy

struct LiveActivityStateTests {
    @Test func oneThatRunsTakesWhatIsNew() {
        #expect(ActivityState.active.takesUpdates)
    }

    /// "Next Up" goes on past its goal, and is stale from there. It is still
    /// on the lock screen, so the rest after the next set belongs on it:
    /// build 38 began a second one, and both stood there.
    @Test func onePastItsStaleDateTakesWhatIsNew() {
        #expect(ActivityState.stale.takesUpdates)
    }

    @Test func oneThatIsGoneDoesNot() {
        #expect(!ActivityState.ended.takesUpdates)
        #expect(!ActivityState.dismissed.takesUpdates)
    }
}
