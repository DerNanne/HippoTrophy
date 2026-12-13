import SwiftUI

/// The day a workout is planned for, on its card and in Recently Deleted.
struct PlannedDayBadge: View {
    let day: Date
    /// Read so that coming back to the app draws it anew: past midnight,
    /// Tomorrow is Today.
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let _ = scenePhase
        Label(PlannedWorkouts.label(for: day), systemImage: "calendar")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.tint.opacity(0.15), in: .capsule)
            .accessibilityLabel("Planned for \(PlannedWorkouts.longLabel(for: day))")
    }
}
