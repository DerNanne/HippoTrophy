import ActivityKit

extension ActivityState {
    /// Whether a Live Activity in this state is still there to show something
    /// new on. One past its stale date is: it stays on the lock screen until
    /// it is ended, and beginning another would put a second one beside it.
    /// Where there is none left, another one is begun.
    var takesUpdates: Bool {
        switch self {
        case .active, .stale: true
        // Pending is one asked for ahead of time, which the app never does.
        case .pending, .ended, .dismissed: false
        @unknown default: false
        }
    }
}
