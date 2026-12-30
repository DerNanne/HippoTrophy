import SwiftUI

extension IntervalPhase {
    /// From blue at the ends over green to purple, the way the effort's
    /// colors go. A word the app does not know is gray.
    var color: Color { Self.color(of: intensity) }

    static func color(of intensity: String) -> Color {
        switch IntervalIntensity(text: intensity) {
        case .warmUp, .coolDown: return .blue
        case .easy: return .green
        case .medium: return .yellow
        case .hard: return .orange
        case .allOut: return .purple
        case nil: return .gray
        }
    }
}
