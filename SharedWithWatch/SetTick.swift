import Foundation

/// Where a set's tick stands. In `UnilateralMode.oneSided` a row stands for
/// two sides logged once, so its tick takes two taps, one per side. Which side
/// came first does not matter and is not kept. One side done is not done: the
/// set stays planned, and nothing counts it until the second tap.
nonisolated enum SetTick: Equatable {
    case open
    case oneSideDone
    case done

    /// `oneSideDone` only means something in the mode that has two taps: a set
    /// whose exercise was switched over meanwhile has one tick again.
    init(isDone: Bool, oneSideDone: Bool, mode: UnilateralMode) {
        if isDone {
            self = .done
        } else if oneSideDone, mode == .oneSided {
            self = .oneSideDone
        } else {
            self = .open
        }
    }

    /// What a tap on the tick makes of it. From done it goes back to open in
    /// one tap, so taking a tick out does not ask for two.
    func tapped(mode: UnilateralMode) -> SetTick {
        switch self {
        case .open: return mode == .oneSided ? .oneSideDone : .done
        case .oneSideDone: return .done
        case .done: return .open
        }
    }
}
