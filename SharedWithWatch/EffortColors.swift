import SwiftUI

extension RIRBand {
    /// From purple at failure, past red, to green; the band beyond takes the
    /// app's blue — easy, not a warning of anything.
    var color: Color {
        switch self {
        case .failure: return .purple
        case .halfRep: return .red
        case .oneRep: return .orange
        case .twoReps: return .yellow
        case .threeReps: return .green
        case .fourOrMore: return .blue
        }
    }

    /// Dark on the light colours, white on the deep ones, so the number stays
    /// readable on every band.
    var textColor: Color {
        switch self {
        case .oneRep, .twoReps, .threeReps: return .black.opacity(0.8)
        case .failure, .halfRep, .fourOrMore: return .white
        }
    }
}

extension EffortLevel {
    /// Green for easy, the app's blue for the everyday case, orange for
    /// hard. Orange rather than red: a hard set is often the point of the
    /// session, and red reads as something having gone wrong.
    var color: Color {
        switch self {
        case .easy: return .green
        // Spelled out: the accent colour is blue on the iPhone only.
        case .normal: return .blue
        case .hard: return .orange
        }
    }

    /// Dark on the light colours, white on the app's blue.
    var textColor: Color {
        self == .normal ? .white : .black.opacity(0.8)
    }
}
