import SwiftUI

/// The heart rate now, small, where there is a moment to look: nothing while
/// nothing is measured, a dash while the sensor still looks for it.
struct HeartRateLine: View {
    /// On the page of a running clock, where it is half of what there is.
    var isLarge = false
    private let meter = WatchStore.shared.meter

    var body: some View {
        if meter.isMeasuring {
            HStack(spacing: 3) {
                Image(systemName: "heart.fill")
                    .foregroundStyle(.red)
                Text(meter.beatsPerMinute.map(String.init) ?? "–")
                    .contentTransition(.numericText())
            }
            // Smaller than the line beside it: on the set's page it stands
            // right under the clock.
            .font(.system(size: isLarge ? 20 : 12, weight: .semibold, design: .rounded).monospacedDigit())
            .imageScale(.small)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(meter.beatsPerMinute.map { "Heart rate \($0)" } ?? "Measuring heart rate")
        }
    }
}
