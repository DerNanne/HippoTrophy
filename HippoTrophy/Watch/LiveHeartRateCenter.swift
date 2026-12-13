import Foundation
import Observation
import SwiftUI
import WatchConnectivity

/// The heart rate of the workout being trained, as the watch reads it, for as
/// long as something on the screen shows it.
@MainActor
@Observable
final class LiveHeartRateCenter {
    static let shared = LiveHeartRateCenter()

    /// Nil while there is none to show: nothing is measured, or the watch has
    /// not been heard of for a while.
    private(set) var beatsPerMinute: Int?

    @ObservationIgnored private var staleTask: Task<Void, Never>?
    /// How many places show it: the editor covers the banner, and both may
    /// stand there for a moment.
    @ObservationIgnored private var watchers = 0

    /// Asks the watch for its readings until the task is cancelled. A watch
    /// out of reach is asked again, so it joins in once it is back.
    func follow() async {
        watchers += 1
        defer {
            watchers -= 1
            if watchers == 0 { tell(false) }
        }
        while !Task.isCancelled {
            tell(true)
            try? await Task.sleep(for: beatsPerMinute == nil
                ? LiveHeartRateDemand.asksAgainWithoutReadingAfter
                : LiveHeartRateDemand.asksAgainAfter)
        }
    }

    func receive(_ reading: LiveHeartRate, at now: Date = .now) {
        guard let until = reading.freshUntil(receivedAt: now) else { return }
        beatsPerMinute = reading.beatsPerMinute
        staleTask?.cancel()
        staleTask = Task {
            try? await Task.sleep(for: .seconds(until.timeIntervalSince(now)))
            guard !Task.isCancelled else { return }
            beatsPerMinute = nil
        }
    }

    private func tell(_ isShown: Bool) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage([WatchWire.showsHeartRateKey: isShown], replyHandler: nil)
    }
}

/// The heart rate now, small, under the clock of a workout: nothing without
/// one.
struct LiveHeartRateLabel: View {
    private let center = LiveHeartRateCenter.shared

    var body: some View {
        if let beats = center.beatsPerMinute {
            HStack(spacing: 3) {
                Image(systemName: "heart.fill")
                    .foregroundStyle(.red)
                    .imageScale(.small)
                Text("\(beats)")
                    .monospacedDigit()
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Heart rate \(beats)")
        }
    }
}

private struct FollowsHeartRate: ViewModifier {
    let isActive: Bool
    @AppStorage(SettingsKey.measuresHeartRate) private var measuresHeartRate = false
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        let follows = isActive && measuresHeartRate && scenePhase == .active
        content.task(id: follows) {
            guard follows else { return }
            await LiveHeartRateCenter.shared.follow()
        }
    }
}

extension View {
    /// Has the watch send its readings while this is on the screen, for the
    /// `LiveHeartRateLabel` in it.
    func followsHeartRate(while isActive: Bool = true) -> some View {
        modifier(FollowsHeartRate(isActive: isActive))
    }
}
