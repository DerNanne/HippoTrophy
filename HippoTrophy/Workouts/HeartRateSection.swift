import Charts
import SwiftUI

/// What the watch measured, on a workout's page: average and highest in a
/// line, and the course below it.
struct HeartRateSection: View {
    let heartRate: HeartRate

    var body: some View {
        let points = HeartRateCourse.points(of: heartRate)
        let range = HeartRateCourse.range(of: heartRate)
        let length = max(points.last?.minute ?? 1, 1)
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
                .chartXScale(domain: 0...length)
                .chartXAxis {
                    AxisMarks(values: HeartRateCourse.marks(upTo: length)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            // The unit once: the last mark may stand right at the
                            // end, with no room for it.
                            if let minute = value.as(Int.self) {
                                Text(minute == 0 ? "0 min" : "\(minute)").fixedSize()
                            }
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
