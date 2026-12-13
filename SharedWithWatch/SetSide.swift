import Foundation

enum SetSide: String, CaseIterable {
    case both
    case left
    case right

    /// The side in words, nil for a set that is both.
    var title: String? {
        switch self {
        case .both: return nil
        case .left: return "Left"
        case .right: return "Right"
        }
    }
}
