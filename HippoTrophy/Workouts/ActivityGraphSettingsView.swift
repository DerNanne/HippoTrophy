import SwiftUI

/// Settings → Activity Graph: whether the workout list shows it, and what is
/// written around it.
struct ActivityGraphSettingsView: View {
    @AppStorage(SettingsKey.showActivityGraph) private var showActivityGraph = true
    @AppStorage(SettingsKey.showActivityWeekdays) private var showActivityWeekdays = true
    @AppStorage(SettingsKey.showActivityLegend) private var showActivityLegend = false

    var body: some View {
        List {
            Section {
                Toggle("Show Activity Graph", isOn: $showActivityGraph)
                if showActivityGraph {
                    Toggle("Show Weekdays", isOn: $showActivityWeekdays)
                    Toggle("Show Legend", isOn: $showActivityLegend)
                }
            } footer: {
                Text("Your last twelve months, on the workout list. Swipe across its title for the next category; its menu picks them. The arrows show every year on the whole screen.")
            }
        }
        .navigationTitle("Activity Graph")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack {
        ActivityGraphSettingsView()
    }
}
