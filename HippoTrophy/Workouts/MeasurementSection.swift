import Charts
import SwiftUI

/// What was measured in a workout, on its page: the heart rate with its
/// course, and the calories below it. Nothing where nobody measured.
struct MeasurementSection: View {
    let heartRate: HeartRate?
    let energy: BurnedEnergy?

    var body: some View {
        if heartRate != nil || energy != nil {
            Section(heartRate == nil ? "Calories" : "Heart Rate") {
                if let heartRate { HeartRateCurve(heartRate: heartRate) }
                if let energy { EnergyLine(energy: energy) }
            }
        }
    }
}

private struct EnergyLine: View {
    let energy: BurnedEnergy

    var body: some View {
        Label {
            Text(energy.text)
                .font(.subheadline.monospacedDigit())
        } icon: {
            Image(systemName: "flame.fill")
                .foregroundStyle(.orange)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(energy.active) active calories" + (energy.total.map { ", \($0) in total" } ?? ""))
    }
}

/// Average and highest in a line, and the course below it.
private struct HeartRateCurve: View {
    let heartRate: HeartRate

    var body: some View {
        let points = HeartRateCourse.points(of: heartRate)
        let range = HeartRateCourse.range(of: heartRate)
        let length = max(points.last?.minute ?? 1, 1)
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
