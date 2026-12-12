import SwiftUI

/// The ratings on offer for a set, as its exercise rates them, one to a row
/// with what each means: the colours and words of the iPhone's picker. The
/// same one again takes it back. Nothing where the exercise rates nothing.
struct EffortChoices: View {
    let set: WatchSet
    var showsTitle = true
    /// A choice was made; the sheet this is in closes.
    var onPick: () -> Void = {}
    private let store = WatchStore.shared
    @State private var askingToSwitch = false

    private var scale: EffortScale {
        store.log.workout?.exercise(of: set)?.effortScale ?? .off
    }

    /// The set as it stands, which the one passed in was a moment ago.
    private var effortValue: Double? {
        store.log.workout?.sets.first { $0.id == set.id }?.effortValue
    }

    var body: some View {
        if scale != .off {
            VStack(alignment: .leading, spacing: 4) {
                if showsTitle {
                    Text(scale == .rir ? "Reps in Reserve" : "Effort")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                switch store.log.effortLayout {
                case .list:
                    ForEach(scale.choices, id: \.self, content: row)
                case .grid:
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                        ForEach(scale.choices, id: \.self, content: cell)
                    }
                    if let chosen = scale.effort(storedAs: effortValue), scale == .rir {
                        Text(meaning(of: chosen))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                switchButton
            }
        }
    }

    /// The other of the two scales there are to rate on.
    private var otherScale: EffortScale { scale == .rir ? .levels : .rir }

    /// Rates the exercise the other way from here on, without going back to
    /// the iPhone. Asks first where ratings would be lost, like the editor.
    private var switchButton: some View {
        let discarded = store.log.ratingsDiscarded(bySwitchingScaleOf: set.exerciseID)
        return Button {
            if discarded > 0 { askingToSwitch = true } else { switchScale() }
        } label: {
            Label(otherScale == .rir ? "Rate in RIR" : "Rate Easy to Hard", systemImage: "arrow.left.arrow.right")
                .font(.footnote)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
        }
        .controlSize(.small)
        .padding(.top, 4)
        .confirmationDialog("Change how this exercise is rated?", isPresented: $askingToSwitch) {
            Button("Remove \(CountFormat.text(discarded, "Rating", "Ratings"))", role: .destructive, action: switchScale)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A rating does not carry over to the other scale.")
        }
    }

    private func switchScale() {
        let scale = otherScale
        store.update { $0.switchEffortScale(of: set.exerciseID, to: scale) }
    }

    /// A rating on its colour, with no more than its name. The white line says
    /// which one it is now.
    private func cell(_ effort: SetEffort) -> some View {
        Button {
            pick(effort)
        } label: {
            Text(cellTitle(of: effort))
                .font(scale == .rir ? .title3.weight(.semibold).monospacedDigit() : .caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(textColor(of: effort))
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(RoundedRectangle(cornerRadius: 10).fill(color(of: effort)))
                .overlay {
                    if effortValue == effort.storedValue {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(.white, lineWidth: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityHint(meaning(of: effort))
    }

    private func cellTitle(of effort: SetEffort) -> String {
        presetLabel(of: effort) ?? meaning(of: effort)
    }

    private func color(of effort: SetEffort) -> Color {
        switch effort {
        case .level(let level): return level.color
        case .rir(let rir): return RIRBand.containing(rir).color
        }
    }

    private func textColor(of effort: SetEffort) -> Color {
        switch effort {
        case .level(let level): return level.textColor
        case .rir(let rir): return RIRBand.containing(rir).textColor
        }
    }

    private func pick(_ effort: SetEffort) {
        store.update { $0.rate(set.id, effort) }
        onPick()
    }

    private func row(_ effort: SetEffort) -> some View {
        let isChosen = effortValue == effort.storedValue
        return Button {
            pick(effort)
        } label: {
            HStack(spacing: 8) {
                EffortMark(scale: scale, value: effort.storedValue, label: presetLabel(of: effort))
                    .frame(width: 34, height: 26)
                Text(meaning(of: effort))
                    .font(.footnote)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if isChosen {
                    Image(systemName: "checkmark")
                        .font(.footnote.weight(.bold))
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(isChosen ? 0.28 : 0.12)))
        }
        .buttonStyle(.plain)
    }

    private func presetLabel(of effort: SetEffort) -> String? {
        if case .rir(let rir) = effort { return RIRBand.containing(rir).presetLabel }
        return nil
    }

    private func meaning(of effort: SetEffort) -> String {
        switch effort {
        case .level(let level): return level.label
        case .rir(let rir): return RIRBand.containing(rir).meaning
        }
    }
}

/// A rating as the iPhone draws it: reps in reserve as the number on its
/// band's colour, a level as the three-bar gauge. Without a rating, the
/// scale's empty form, which asks for one.
struct EffortMark: View {
    let scale: EffortScale
    let value: Double?
    /// What to print instead of the number: "4+" on the preset's row.
    var label: String?

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 7) }

    var body: some View {
        switch scale.effort(storedAs: value) {
        case .rir(let rir):
            let band = RIRBand.containing(rir)
            Text(label ?? RIRBand.format(rir))
                .font(.footnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(band.textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(shape.fill(band.color))
        case .level(let level):
            EffortGaugeIcon(level: level, size: 22)
        case nil:
            if scale == .rir {
                Text("–")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 1))
            } else {
                EffortGaugeIcon(level: nil, size: 22)
            }
        }
    }
}
