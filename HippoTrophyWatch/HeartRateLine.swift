import SwiftUI

/// The heart rate now, small, where there is a moment to look: nothing while
/// nothing is measured, a dash while the sensor still looks for it.
struct HeartRateLine: View {
    /// On the page of a running clock, where it is half of what there is.
    var isLarge = false
    /// The heart rate to train at, beside the one there is, or alone while
    /// nothing is measured.
    var target: Int?
    private let meter = WatchStore.shared.meter

    var body: some View {
        if meter.isMeasuring || target != nil {
            HStack(spacing: 3) {
                Image(systemName: meter.isMeasuring ? "heart.fill" : "heart")
                    .foregroundStyle(.red)
                if meter.isMeasuring {
                    Text(meter.beatsPerMinute.map(String.init) ?? "–")
                        .contentTransition(.numericText())
                }
                if let target {
                    Text(meter.isMeasuring ? "/ \(target)" : "\(target)")
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(1)
            // Smaller than the line beside it: on the set's page it stands
            // right under the clock.
            .font(.system(size: isLarge ? 20 : 12, weight: .semibold, design: .rounded).monospacedDigit())
            .imageScale(.small)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenText)
        }
    }

    private var spokenText: String {
        let measured = meter.isMeasuring ? meter.beatsPerMinute.map { "Heart rate \($0)" } ?? "Measuring heart rate" : nil
        return [measured, target.map { "target \($0)" }].compactMap(\.self).joined(separator: ", ")
    }
}
