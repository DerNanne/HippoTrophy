import SwiftUI

/// The last times of the exercise to do, a line for each set: what weight it
/// was, and whether it was easy. During a rest that is the exercise after it,
/// which is when the next weight is chosen. The whole history is on the iPhone.
struct HistoryPage: View {
    private let store = WatchStore.shared

    var body: some View {
        if let exercise = store.log.currentExercise {
            let times = store.log.pastTimes(of: exercise)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 8)
                    if times.isEmpty {
                        Text("No History Yet")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                    }
                    ForEach(Array(times.enumerated()), id: \.offset) { _, time in
                        PastTimeCard(time: time)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Another exercise starts at its latest time again.
            .id(exercise.id)
        } else {
            Text("No History Yet")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct PastTimeCard: View {
    let time: WatchPastTime

    private var age: String {
        let text = DayAge.text(of: time.date, now: .now)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(age)
                .font(.caption2)
                .foregroundStyle(.secondary)
            ForEach(Array(time.sets.enumerated()), id: \.offset) { _, set in
                PastSetRow(set: set, scale: time.effortScale, showsEffort: time.sets.contains { $0.effortValue != nil })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.12)))
    }
}

private struct PastSetRow: View {
    let set: WatchPastSet
    let scale: EffortScale
    /// Whether any set that day was rated: one that was not keeps the place,
    /// so the numbers stay in their column.
    let showsEffort: Bool

    private var effort: SetEffort? { scale.effort(storedAs: set.effortValue) }

    private var spoken: String {
        [set.side.title, set.load == "—" ? nil : set.load, set.count, set.details, effort.map { "Effort \($0.label)" }]
            .compactMap(\.self)
            .joined(separator: ", ")
    }

    var body: some View {
        // A ride's level stands beside its time, where no reps do and as long
        // as it fits.
        ViewThatFits(in: .horizontal) {
            if set.count == nil, set.details != nil { row(detailsBeside: true) }
            row(detailsBeside: false)
        }
        .font(.footnote.monospacedDigit())
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func row(detailsBeside: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                if let side = set.side.title {
                    Text(side.prefix(1))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.blue)
                }
                if let load = set.load {
                    Text(load)
                        .fontWeight(.semibold)
                        .foregroundStyle(load == "—" ? .secondary : .primary)
                        .layoutPriority(1)
                }
                if detailsBeside, let details = set.details {
                    Text(details)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                Spacer(minLength: 2)
                if let count = set.count {
                    Text(count)
                }
                if showsEffort {
                    EffortMark(scale: scale, value: set.effortValue)
                        .frame(width: 24, height: 18)
                        .opacity(effort == nil ? 0 : 1)
                }
            }
            if !detailsBeside, let details = set.details {
                Text(details)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
    }
}
