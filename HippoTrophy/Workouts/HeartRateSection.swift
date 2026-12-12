import Charts
import SwiftUI

/// What the watch measured, on a workout's page: average and highest in a
/// line, and the course below it.
struct HeartRateSection: View {
    let heartRate: HeartRate

    var body: some View {
        let points = HeartRateCourse.points(of: heartRate)
        let range = HeartRateCourse.range(of: heartRate)
        Section("Heart Rate") {
            VStack(alignment: .leading, spacing: 10) {
                Label {
                    Text("Ø \(heartRate.average) · Max \(heartRate.maximum) bpm")
                        .font(.subheadline.monospacedDigit())
                } icon: {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.red)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Average \(heartRate.average), highest \(heartRate.maximum) beats per minute")
                Chart(points) { point in
                    LineMark(
                        x: .value("Minute", point.minute),
                        y: .value("Heart Rate", point.beatsPerMinute),
                        series: .value("Part", point.line)
                    )
                    .foregroundStyle(.red)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, lineJoin: .round))
                    .interpolationMethod(.monotone)
                }
                .chartYScale(domain: range)
                .chartXScale(domain: 0...max(points.last?.minute ?? 1, 1))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let minute = value.as(Double.self) { Text("\(Int(minute)) min") }
                        }
                    }
                }
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .frame(height: 130)
                .accessibilityLabel("Heart rate over the workout")
            }
            .padding(.vertical, 4)
        }
    }
}
