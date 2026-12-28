import HealthKit
import SwiftUI
import SwiftData

/// Keys for user preferences stored in `UserDefaults`, so the settings screen and
/// the views that honour a preference cannot drift apart on a spelling.
nonisolated enum SettingsKey {
    static let collapseOtherExercises = "collapseOtherExercises"
    /// Whether the editor shows the last logged sets under an exercise's name.
    static let showLastPerformance = "showLastPerformance"
    /// Whether the editor shows an exercise's instructions and note under
    /// its name. On until it is turned off.
    static let showExerciseTexts = "showExerciseTexts"
    /// Whether an exercise that tracks sets arrives in a workout with a first
    /// set already there.
    static let startWithOneSet = "startWithOneSet"
    /// Whether a workout being trained guides through its sets: the set to
    /// do highlighted, Next on the keyboard, and the next set's first field
    /// once a rest is over. On until it is turned off.
    static let guideThroughWorkout = "guideThroughWorkout"
    /// Whether a workout being trained times rests at all. Off, none starts,
    /// not even for an exercise with a rest of its own, and the editor shows
    /// nothing of them; the rests themselves stay as they were set. On until
    /// it is turned off.
    static let usesRestTimer = "usesRestTimer"
    /// A `TickOff` raw value: which workouts have a tick on their sets. Unset
    /// means `TickOff.standard`.
    static let tickOff = "tickOff"
    /// Whether sets of cardio and isometrics offer Start. On until it is turned
    /// off. The key is from when only cardio was timed.
    static let timesSets = "timesCardio"
    /// The rest after a set, in seconds, for an exercise without one of its
    /// own; 0 is no rest timer. Unset means `RestDuration.defaultSeconds`.
    static let defaultRestSeconds = "defaultRestSeconds"
    /// How long to rest between the two sides of a Same Weight set; 0 is no
    /// timer. Unset means `RestDuration.defaultBetweenSidesSeconds`.
    static let betweenSidesRestSeconds = "betweenSidesRestSeconds"
    /// A `SideLayout` raw value: how the editor shows an exercise logged left
    /// and right apart. Unset means `SideLayout.standard`.
    static let sideLayout = "sideLayout"
    /// A `WatchEffortLayout` raw value: how the watch offers a set's ratings.
    /// Unset means `WatchEffortLayout.standard`.
    static let watchEffortLayout = "watchEffortLayout"
    /// Whether the watch measures the heart rate in a workout. Off until it
    /// is turned on; unset also means nobody was asked, and the watch does.
    static let measuresHeartRate = "measuresHeartRate"
    /// Whether finished workouts are kept in Apple Health too. Unset they are
    /// where the watch measures; see `HealthKeeper.savesWorkouts`.
    static let savesToHealth = "savesToHealth"
    /// Whether a workout's page shows its calories, where it has any. They are
    /// kept either way. On until it is turned off.
    static let showsCalories = "showsCalories"
    /// Whether the backup on the user's server carries what was measured. On
    /// until it is turned off; an export to a file asks each time.
    static let syncsHealthData = "syncsHealthData"
    static let showActivityGraph = "showActivityGraph"
    static let showActivityWeekdays = "showActivityWeekdays"
    static let showActivityLegend = "showActivityLegend"
    static let historyPeriod = "historyPeriod"
    /// The custom range's bounds as reference-date intervals; 0 means unset,
    /// which on the end side stands for "up to today".
    static let historyCustomStart = "historyCustomStart"
    static let historyCustomEnd = "historyCustomEnd"
    /// A `WeightUnit` raw value. Unset means kilograms — the unit everything is
    /// stored in, and the one the app has always shown.
    static let weightUnit = "weightUnit"
    /// A `MuscleFilter.stored` value: the muscle the picker is narrowed to.
    /// Only the picker's is kept: it opens anew for every exercise of a workout.
    static let pickerMuscleFilter = "pickerMuscleFilter"
    /// Whether exercises show as big pictures rather than a list, in the
    /// Exercises tab and in the picker alike. Unset means the list.
    static let exercisesAsGrid = "exercisesAsGrid"
    /// An `EffortScale` raw value: the scale a newly added exercise is rated
    /// on. Unset means easy, normal, hard.
    static let effortScale = "effortScale"
    /// A `BodyFigure` raw value: the figure the muscle heat map is drawn on.
    /// Unset means male.
    static let bodyFigure = "bodyFigure"
    /// A `HeatMapPeriod` raw value: how far back the heat map looks. Unset
    /// means the last month.
    static let heatMapPeriod = "heatMapPeriod"
    /// A `GymsTab.Part` raw value: whether the Gyms tab shows the gyms or the
    /// machines. Unset means the gyms.
    static let gymsTabPart = "gymsTabPart"
    /// A `ProgressMetric` raw value: the number an exercise's progress graph
    /// was last switched to. Unset means the estimated one-rep max.
    static let progressMetric = "progressMetric"
    /// A `CategoryFilter.stored` value: the categories the heat map counts.
    /// Unset means Strength alone.
    static let heatMapCategories = "heatMapCategories"
    /// An `ActivityGraphs.stored` value: the categories of the activity
    /// graphs, in order. Unset means Strength, then Cardio.
    static let activityGraphs = "activityGraphs"
    /// The build whose "What's New" was last closed, or the newest build
    /// launched when there was nothing to show. Unset (0) means none was ever
    /// remembered — see `WhatsNew`.
    static let whatsNewSeenBuild = "whatsNewSeenBuild"
    /// A `KeptOwnExercises.stored` value: the own exercises the review of
    /// My Exercises was told to keep, so it does not bring them up again.
    static let keptOwnExercises = "keptOwnExercises"
    /// Set once `SidesSettlement` has run: the step after the update that
    /// brought bilateral and unilateral happens a single time.
    static let sidesSettled = "sidesSettled"
    /// Set once `SidesSettlement.dropUnusedOnce` has run, with build 22.
    static let unusedDropped = "unusedDropped"
    /// Set while no workout can hold a value its exercise has no field for —
    /// see `ExtraValues`. Unset after the update that brought it.
    static let extraValuesSettled = "extraValuesSettled"
    /// The WebDAV address the backup goes to, as `SyncLayout` cleaned it up.
    /// Unset means there is none. The password is in the keychain.
    static let syncServer = "syncServer"
    static let syncUser = "syncUser"
    /// The address of the user's HippoTrophy server. Unset means there is
    /// none. What it gave for the password is in the keychain.
    static let server = "server"
    static let serverUser = "serverUser"
}

/// The first page of Settings: short, with whatever takes more than a row on a
/// page of its own. What needs more than a line to explain is in the FAQ.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(SettingsKey.showActivityGraph) private var showActivityGraph = true
    @AppStorage(SettingsKey.weightUnit) private var weightUnit = WeightUnit.kilograms
    @AppStorage(SettingsKey.bodyFigure) private var bodyFigure = BodyFigure.male
    @AppStorage(SettingsKey.measuresHeartRate) private var measuresHeartRate = false
    /// Nil until somebody said; see `HealthKeeper.savesWorkouts`.
    @AppStorage(SettingsKey.savesToHealth) private var savesToHealthChoice: Bool?
    /// Whether Apple Health refuses. The page that says what to do about it
    /// is a tap away, so the row leading there shows a sign.
    @State private var healthRefuses = false

    private var savesToHealth: Bool { savesToHealthChoice ?? measuresHeartRate }

    /// Off, On, or waiting for the user over a backup that is not this
    /// device's.
    private var backupStatus: String {
        let center = SyncCenter.shared
        guard center.isOn else { return "Off" }
        return center.state.foreignBackupOnServer ? "Waiting for You" : "On"
    }

    private var serverStatus: String {
        let center = ServerCenter.shared
        guard center.isOn else { return "Off" }
        if center.state.isSignedOut { return "Signed Out" }
        return center.waitsForUser ? "Waiting for You" : "On"
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Training") {
                    NavigationLink {
                        WorkoutEditorSettingsView()
                    } label: {
                        Label("Workout Editor", systemImage: "slider.horizontal.3")
                    }
                }

                Section("Display") {
                    Picker("Weight Unit", selection: $weightUnit) {
                        ForEach(WeightUnit.allCases) { unit in
                            Text(unit.name).tag(unit)
                        }
                    }
                    Picker("Heat Map Figure", selection: $bodyFigure) {
                        ForEach(BodyFigure.allCases) { figure in
                            Text(figure.name).tag(figure)
                        }
                    }
                    NavigationLink {
                        ActivityGraphSettingsView()
                    } label: {
                        LabeledContent("Activity Graph", value: showActivityGraph ? "On" : "Off")
                    }
                }

                Section("Connections") {
                    // Nothing to set for someone without a watch.
                    if WatchLink.shared.isPaired {
                        NavigationLink {
                            WatchSettingsView()
                        } label: {
                            connection("Apple Watch", systemImage: "applewatch", warns: measuresHeartRate && healthRefuses)
                        }
                    }
                    if HealthAccess.isAvailable {
                        NavigationLink {
                            HealthSettingsView()
                        } label: {
                            connection(
                                "Apple Health", systemImage: "heart",
                                status: savesToHealth ? "On" : "Off", warns: savesToHealth && healthRefuses
                            )
                        }
                    }
                    NavigationLink {
                        ServerSettingsView()
                    } label: {
                        connection("Server", systemImage: "server.rack", status: serverStatus)
                    }
                    NavigationLink {
                        SyncSettingsView()
                    } label: {
                        connection("WebDAV Backup", systemImage: "externaldrive", status: backupStatus)
                    }
                }

                Section("Help") {
                    NavigationLink {
                        FAQView()
                    } label: {
                        Label("FAQ", systemImage: "questionmark.circle")
                    }
                    NavigationLink {
                        ReleaseNotesView(notes: .bundled)
                    } label: {
                        Label("What's New", systemImage: "sparkles")
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        LabeledContent {
                            Text(AppBuild.current.text)
                        } label: {
                            Label("About", systemImage: "info.circle")
                        }
                    }
                }
            }
            // Coming back from one of the pages, where it may have been asked,
            // and from the Health app, where it may have been changed.
            .onAppear(perform: checkHealth)
            .onChange(of: scenePhase) { checkHealth() }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
                #if DEBUG
                // On every build made from the project, on none from TestFlight
                // or the App Store.
                ToolbarItem(placement: .largeTitle) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Settings").font(.largeTitle.bold())
                        Spacer(minLength: 8)
                        Text("Development Version")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    .accessibilityElement(children: .combine)
                }
                #endif
            }
        }
    }

    private func checkHealth() {
        healthRefuses = HealthAccess.isAvailable && HealthAccess.status == .sharingDenied
    }

    /// A row leading to a connection's page. A warning takes the place of the
    /// status: On would not be true.
    private func connection(
        _ title: LocalizedStringKey, systemImage: String, status: String? = nil, warns: Bool = false
    ) -> some View {
        LabeledContent {
            if warns {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                    .accessibilityLabel("Not Allowed in Apple Health")
            } else if let status {
                Text(status)
            }
        } label: {
            Label(title, systemImage: systemImage)
        }
    }
}

#Preview {
    SettingsView()
        .modelContainer(
            for: AppSchema.models,
            inMemory: true
        )
}
