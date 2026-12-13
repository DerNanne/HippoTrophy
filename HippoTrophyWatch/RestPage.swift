import SwiftUI

/// The rest after a set: how long is left, what comes next, and below it the
/// rating of the set just done, which is the moment one knows. On the way to
/// another exercise it is how long it has been, and Ready ends it.
struct RestPage: View {
    private let store = WatchStore.shared

    private var restedSet: WatchSet? {
        store.log.workout?.sets.first { $0.id == store.log.rest?.setID }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 4) {
                if let rest = store.log.rest, rest.countsUp {
                    SinceLastSet(rest: rest)
                } else if let rest = store.log.rest {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(DurationFormat.text(forSeconds: Int(rest.remaining(at: context.date).rounded(.up))))
                            .font(.system(size: 40, weight: .semibold, design: .rounded).monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(.yellow)
                    }
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) { HeartRateLine().padding(.trailing, 8) }
                }
                if let next = store.log.nextSet {
                    NextSetCard(next: next)
                }
                if store.log.rest?.countsUp == true {
                    restButton("Ready") { $0.endRest() }
                        .tint(.green)
                } else {
                    // In one row, so that the next set fits on the screen above.
                    HStack(spacing: 4) {
                        restButton("−15") { $0.adjustRest(by: -RestTimer.step, at: .now) }
                            .accessibilityLabel("15 seconds less")
                        restButton("+15") { $0.adjustRest(by: RestTimer.step, at: .now) }
                            .accessibilityLabel("15 seconds more")
                        restButton("Skip") { $0.endRest() }
                            .tint(.green)
                    }
                }
                if let restedSet {
                    EffortChoices(set: restedSet)
                }
            }
            // Up to the line with the time of day, so that Skip is whole on
            // the small watch too.
            .padding(.top, -12)
        }
        // Beside the time of day, where it takes nothing from the rest.
        .toolbar {
            if let kind = store.log.rest?.kind {
                ToolbarItem(placement: .topBarLeading) {
                    Text(kind.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
        }
    }

    private func restButton(_ title: String, _ change: @escaping (inout WatchLog) -> Void) -> some View {
        Button {
            store.update(change)
        } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 26)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .buttonBorderShape(.roundedRectangle(radius: 10))
    }
}

/// How long it has been since the last set, and how far that is to the rest
/// there would be. Past it the color changes and it goes on.
private struct SinceLastSet: View {
    let rest: RestTimer

    /// The smallest watch has no room for words above Ready; there the number,
    /// the bar and the color have to say it.
    private static let hasRoomForWords = WKInterfaceDevice.current().screenBounds.height > 200

    var body: some View {
        TimelineView(.periodic(from: rest.startedAt, by: 1)) { context in
            let isOver = rest.isOver(at: context.date)
            let goal = DurationFormat.text(forSeconds: rest.totalSeconds)
            VStack(spacing: 3) {
                Text(DurationFormat.text(forSeconds: rest.elapsedSeconds(at: context.date)))
                    .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(isOver ? .orange : .cyan)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, -3)
                    .overlay(alignment: .trailing) { HeartRateLine().padding(.trailing, 8) }
                bar(1 - rest.fractionLeft(at: context.date), isOver ? .orange : .cyan)
                if Self.hasRoomForWords {
                    Text(isOver ? "Rested \(goal), time to start" : "Since last set, goal \(goal)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.vertical, -1)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Since your last set")
            .accessibilityValue("\(DurationFormat.text(forSeconds: rest.elapsedSeconds(at: context.date))) of \(goal)")
        }
    }

    /// Thinner than the system's, which takes the room of a line.
    private func bar(_ fraction: Double, _ color: Color) -> some View {
        GeometryReader { proxy in
            Capsule().fill(color.opacity(0.3))
            Capsule().fill(color).frame(width: proxy.size.width * fraction)
        }
        .frame(height: 4)
        .padding(.horizontal, 8)
    }
}

/// Where to go and what to load there.
private struct NextSetCard: View {
    let next: NextSet

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(next.exerciseName)
                    .font(.footnote.weight(.semibold))
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if let side = next.side { SideBadge(title: side) }
            }
            if let machine = next.machineName {
                Text(machine)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if let load = next.load {
                    Text(load)
                        .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                        .minimumScaleFactor(0.7)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                }
                if let place = next.place {
                    Text(place)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .minimumScaleFactor(0.8)
                }
            }
            if let details = next.details {
                Text(details)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.12)))
        .accessibilityElement(children: .combine)
    }
}
