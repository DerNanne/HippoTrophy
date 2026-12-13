import SwiftUI

/// What the small activity graph and the full-screen one draw alike.
enum ActivityShading {
    /// Built-in categories bring their own colour; a custom one and "No
    /// Category" are grey, as their badge is.
    static func tint(of category: CategoryFilter.Option) -> Color {
        category?.tint ?? .secondary
    }

    static func color(forLevel level: Int, tint: Color) -> Color {
        switch level {
        case 1: return tint.opacity(0.25)
        case 2: return tint.opacity(0.45)
        case 3: return tint.opacity(0.7)
        case 4: return tint
        default: return Color(.tertiarySystemFill)
        }
    }

    /// The weekday names in the same order the cells are stacked, which starts
    /// at the locale's first weekday rather than a fixed Monday.
    static var weekdayNames: [String] {
        let calendar = Calendar.current
        let symbols = calendar.shortWeekdaySymbols
        let first = calendar.firstWeekday - 1
        return (0..<7).map { symbols[(first + $0) % symbols.count] }
    }
}

/// Less to more, in the five shades.
struct ActivityLegend: View {
    let tint: Color

    var body: some View {
        HStack(spacing: 3) {
            Spacer()
            Text("Less")
            ForEach(0...QuartileLevel.highest, id: \.self) { level in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(ActivityShading.color(forLevel: level, tint: tint))
                    .frame(width: 12, height: 12)
            }
            Text("More")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}
