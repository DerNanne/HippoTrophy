import SwiftUI
import SwiftData

/// The four places the app is made of. Each tab keeps its own navigation, so
/// leaving one for another and coming back finds it where it was.
struct RootView: View {
    private enum Tab {
        case workouts, exercises, gyms, statistics
    }

    @State private var tab = Tab.workouts
    @State private var showRunningWorkout = false

    var body: some View {
        TabView(selection: $tab) {
            WorkoutsView(showRunningWorkout: $showRunningWorkout)
                .tabItem { Label("Workouts", systemImage: "house") }
                .tag(Tab.workouts)

            ExercisesTab(openRunningWorkout: openRunningWorkout)
                .tabItem { Label("Exercises", systemImage: "dumbbell") }
                .tag(Tab.exercises)

            GymsTab(openRunningWorkout: openRunningWorkout)
                .tabItem { Label("Gyms", image: "GymMachines") }
                .tag(Tab.gyms)

            NavigationStack {
                MuscleGroupsView()
                    .safeAreaInset(edge: .top) {
                        RunningWorkoutSlot(open: openRunningWorkout)
                    }
            }
            .tabItem { Label("Statistics", systemImage: "chart.bar") }
            .tag(Tab.statistics)
        }
        // Finished or discarded on the watch: an editor still open on it would
        // go on with a workout that is over.
        .onChange(of: RunningWorkoutCenter.shared.running?.sessionID) { _, running in
            if running == nil { showRunningWorkout = false }
        }
        // The bottom of the screen belongs to the rest timer there.
        .onChange(of: showRunningWorkout) { _, isShown in
            if isShown { PullToSync.shared.close() }
        }
        .alert("Still Training?", isPresented: Binding(get: { IdleWorkoutCenter.shared.isAsking }, set: { _ in })) {
            Button("Still Training") { IdleWorkoutCenter.shared.goOn() }
            Button("Finish Workout") { IdleWorkoutCenter.shared.finish() }
        } message: {
            Text("Nothing has changed in your workout for an hour. Finish ends it with your last set; sets not done stay as planned.")
        }
        .modifier(SetClockQuestion())
        .environment(\.resumeWorkout) { session in
            RunningWorkoutCenter.shared.resume(session.id, after: session.durationSeconds)
            openRunningWorkout()
        }
        // What came from elsewhere shows over whichever tab is open.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                InboxNoticeBanner()
                ServerNoticeBanner()
                PullNoteBanner()
            }
            .padding(.bottom, 49)
        }
        .animation(.default, value: SyncCenter.shared.inboxNotice != nil)
        .animation(.default, value: ServerCenter.shared.notice?.isClosed == false)
        .animation(.default, value: ServerCenter.shared.reminder != nil)
        .animation(.default, value: PullToSync.shared.note)
    }

    /// The workout lives on the Workouts tab's stack, so going back into it
    /// from another tab goes there first.
    private func openRunningWorkout() {
        tab = .workouts
        showRunningWorkout = true
    }
}

extension EnvironmentValues {
    /// Goes on with a finished workout and opens it, from wherever it is seen.
    @Entry var resumeWorkout: (WorkoutSession) -> Void = { _ in }
}

#Preview {
    RootView()
        .modelContainer(for: AppSchema.models, inMemory: true)
}
