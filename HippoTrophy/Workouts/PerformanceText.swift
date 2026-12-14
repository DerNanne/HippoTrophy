import SwiftUI

/// What was done the last time as a line of text, the weights standing out:
/// they are what the line is looked at for. A line breaks between two weights,
/// never inside `60 kg × 8`.
struct PerformanceText: View {
    let performance: LastPerformance
    let unit: WeightUnit
    /// Says when it was too; a list under the date does not need it.
    var showsAge = false

    var body: some View {
        Text(line)
            .accessibilityLabel(showsAge ? performance.spokenSummary(unit: unit) : performance.spokenPerformance(unit: unit))
    }

    private var line: AttributedString {
        var line = AttributedString(Self.unbroken(showsAge ? performance.summary(unit: unit) : performance.performance(unit: unit)))
        // In the order they stand in, so a load that repeats is found again.
        var rest = line.startIndex
        for load in performance.loads(unit: unit) {
            guard let range = line[rest...].range(of: Self.unbroken(load)) else { continue }
            line[range].inlinePresentationIntent = .stronglyEmphasized
            line[range].foregroundColor = .primary
            rest = range.upperBound
        }
        return line
    }

    private static func unbroken(_ text: String) -> String {
        WeightUnit.allCases.reduce(text.replacing(" × ", with: "\u{00A0}×\u{00A0}")) {
            $0.replacing(" \($1.symbol)", with: "\u{00A0}\($1.symbol)")
        }
    }
}
