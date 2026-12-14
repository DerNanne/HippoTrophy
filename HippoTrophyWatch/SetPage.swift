import SwiftUI
import WatchKit

/// The set to do, and what the watch is for: the numbers it is planned with,
/// the crown and two buttons to change them, and one big Done. Most sets go as
/// planned and take a single tap.
struct SetPage: View {
    /// Whether this is the page on screen, and the crown its own.
    let isShown: Bool
    private let store = WatchStore.shared

    @State private var selectedField: String?
    /// Counts the crown's notches. Only ever read as how far it moved, so the
    /// value it moves can hold any number, a quarter step included.
    @State private var crown = 0.0
    @State private var showEffort = false
    @FocusState private var crownIsHere: Bool

    private var currentSet: WatchSet? { store.log.currentSet }
    private var exercise: WatchExercise? { currentSet.flatMap { store.log.workout?.exercise(of: $0) } }
    private var unit: WeightUnit { store.log.weightUnit }

    private var numericFields: [WatchValue] {
        currentSet?.values.filter { $0.kind != .text } ?? []
    }

    /// The field the crown moves: the one tapped, or else the first.
    private var activeField: WatchValue? {
        numericFields.first { $0.fieldKey == selectedField } ?? numericFields.first
    }

    var body: some View {
        if let set = currentSet, let exercise {
            VStack(spacing: 4) {
                header(set, exercise)
                fields(set)
                if activeField != nil {
                    stepButtons(set)
                }
                HStack(spacing: 4) {
                    if store.log.workout?.offersStart(set) == true {
                        startButton(set)
                    }
                    doneButton(set, exercise)
                }
            }
            .focusable()
            .focused($crownIsHere)
            .digitalCrownRotation(detent: $crown, from: -10_000, through: 10_000, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            .onChange(of: crown) { old, new in
                guard let field = activeField else { return }
                store.update(settling: true) { $0.step(field.fieldKey, of: set.id, by: Int(new - old), .crown) }
            }
            .onChange(of: set.id) { _, _ in selectedField = nil }
            // A page that scrolls takes the crown and does not give it back,
            // and asked for while this one still slides in, it is refused.
            .task(id: isShown) {
                crownIsHere = false
                guard isShown else { return }
                try? await Task.sleep(for: .milliseconds(400))
                crownIsHere = !Task.isCancelled
            }
            .sheet(isPresented: $showEffort) {
                NavigationStack {
                    // The title beside the clock leaves room for one row more.
                    ScrollView { EffortChoices(set: set, showsTitle: false) { showEffort = false } }
                        .navigationTitle(exercise.effortScale == .rir ? "RIR" : "Effort")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
        } else {
            // Started on the iPhone, before anything was added to it.
            Text("No sets yet. Add exercises on your iPhone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Header

    /// Which exercise, which set of how many, and the last time's numbers. The
    /// name shares its line with the clock, so it stops short of it, and it
    /// starts clear of the screen's rounded corner.
    private func header(_ set: WatchSet, _ exercise: WatchExercise) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(exercise.name)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.leading, 8)
                .padding(.trailing, 50)
            HStack(spacing: 4) {
                if let side = set.side.title { SideBadge(title: side) }
                Text(setLine(set, exercise))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                HeartRateLine()
                    .layoutPriority(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func setLine(_ set: WatchSet, _ exercise: WatchExercise) -> String {
        [store.log.workout?.place(of: set), exercise.lastTime].compactMap(\.self).joined(separator: " · ")
    }

    // MARK: - Fields

    /// Two fit side by side; more scroll across.
    private func fields(_ set: WatchSet) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(set.values) { value in
                    if value.kind == .text {
                        textCell(value, of: set)
                    } else {
                        numberCell(value)
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .containerRelativeFrame(.horizontal)
    }

    private var screen: CGRect { WKInterfaceDevice.current().screenBounds }

    /// Half the screen, less what stands around and between the cells.
    private var cellWidth: CGFloat { (screen.width - 8) / 2 }

    /// The cells take what the bigger watch has more of: the numbers are what
    /// is read from a distance, the buttons only need to be hit.
    private var cellHeight: CGFloat { (screen.height * 0.3).rounded() }

    private func numberCell(_ value: WatchValue) -> some View {
        let isActive = value.fieldKey == activeField?.fieldKey
        return Button {
            selectedField = value.fieldKey
            crownIsHere = true
        } label: {
            VStack(spacing: 0) {
                Text(value.displayText(unit: unit) ?? "—")
                    .font(.system(size: (cellHeight * 0.56).rounded(), weight: .semibold, design: .rounded).monospacedDigit())
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    // Offered from the last time, not entered yet.
                    .foregroundStyle(value.number == nil ? Color.secondary : Color.primary)
                Text(value.caption(unit: unit))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: cellWidth, height: cellHeight)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isActive ? Color.blue : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }

    private func textCell(_ value: WatchValue, of set: WatchSet) -> some View {
        TextFieldLink(prompt: Text(value.label)) {
            VStack(spacing: 0) {
                Text(value.displayText(unit: unit) ?? "—")
                    .font(.footnote)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                Text(value.label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: cellWidth, height: cellHeight)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.12)))
        } onSubmit: { text in
            store.update { $0.setText(text, on: value.fieldKey, of: set.id) }
        }
        .buttonStyle(.plain)
    }

    /// Minus and plus, and the way to rate the set where a rating is on offer.
    private func stepButtons(_ set: WatchSet) -> some View {
        HStack(spacing: 4) {
            stepButton(set, by: -1, symbol: "minus")
            stepButton(set, by: 1, symbol: "plus")
            if exercise?.effortScale != .off {
                Button {
                    showEffort = true
                } label: {
                    EffortMark(scale: exercise?.effortScale ?? .off, value: set.effortValue)
                        .frame(width: 30, height: 26)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .buttonBorderShape(.roundedRectangle(radius: 10))
                .accessibilityLabel("Effort")
            }
        }
    }

    private func stepButton(_ set: WatchSet, by steps: Int, symbol: String) -> some View {
        Button {
            guard let field = activeField else { return }
            store.update(settling: true) { $0.step(field.fieldKey, of: set.id, by: steps, .button) }
        } label: {
            Image(systemName: symbol)
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity, minHeight: 26)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .buttonBorderShape(.roundedRectangle(radius: 10))
    }

    // MARK: - Done

    /// Times the set instead of only ticking it off: what it then shows is
    /// `ClockPage`.
    private func startButton(_ set: WatchSet) -> some View {
        Button {
            store.askForNotifications()
            store.update { $0.startClock(on: set.id, at: .now) }
            WKInterfaceDevice.current().play(.start)
        } label: {
            Label("Start", systemImage: "play.fill")
                .labelStyle(.titleOnly)
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 30)
        }
        .tint(.blue)
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 12))
    }

    private func doneButton(_ set: WatchSet, _ exercise: WatchExercise) -> some View {
        let tick = SetTick(isDone: set.isDone, oneSideDone: store.log.oneSideDone.contains(set.id), mode: exercise.mode)
        return Button {
            store.update { $0.tick(set.id, at: .now) }
            WKInterfaceDevice.current().play(.success)
        } label: {
            let title = tick.title(side: set.side, mode: exercise.mode)
            let symbol = tick == .done ? "arrow.uturn.backward" : "checkmark"
            // Beside Start there is no room for "Side Done": the checkmark
            // alone says it.
            ViewThatFits(in: .horizontal) {
                Label(title, systemImage: symbol)
                Image(systemName: symbol)
            }
            .fontWeight(.semibold)
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 30)
            .accessibilityElement()
            .accessibilityLabel(title)
        }
        .tint(tick == .done ? .gray : .green)
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 12))
    }
}

extension SetTick {
    /// What the button says a tap does, with or without a clock on the set.
    func title(side: SetSide, mode: UnilateralMode) -> String {
        switch self {
        case .open:
            if let side = side.title { return "\(side) Done" }
            return mode == .oneSided ? "Side Done" : "Done"
        case .oneSideDone: return "Other Side Done"
        case .done: return "Not Done"
        }
    }
}

/// Which side a set is for, said loudly enough to see at a glance: the two
/// sides of an exercise look the same otherwise.
struct SideBadge: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .background(Capsule().fill(.blue))
            .fixedSize()
    }
}
