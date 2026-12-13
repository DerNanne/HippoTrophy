import SwiftUI
import SwiftData

/// Settings → Sync: connecting a WebDAV server of the user's own, what the
/// last upload did, and turning it off again.
struct SyncSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    private let center = SyncCenter.shared

    @AppStorage(SettingsKey.syncsHealthData) private var syncsHealthData = true
    @AppStorage(SettingsKey.measuresHeartRate) private var measuresHeartRate = false
    @Query(filter: #Predicate<WorkoutSession> { $0.heartRateData != nil || $0.energyData != nil }) private var measured: [WorkoutSession]
    private var hasMeasured: Bool { !measured.isEmpty }

    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var connectProblem: SyncProblem?
    /// What Sync Now came to, until the next run.
    @State private var syncNote: String?
    @State private var confirmReplace = false
    @State private var confirmTurnOff = false
    @State private var incoming: IncomingBackup?
    @State private var isDownloading = false
    @State private var downloadProblem: SyncProblem?

    var body: some View {
        List {
            if let connection = center.connection {
                connected(connection)
            } else {
                setup
            }
        }
        .navigationTitle("Sync")
        .navigationBarTitleDisplayMode(.inline)
        // A warning about what was typed goes once it is typed anew.
        .onChange(of: [address, user, password]) { connectProblem = nil }
        .backupImport($incoming)
    }

    // MARK: - Not connected

    @ViewBuilder private var setup: some View {
        Section {
            // Verbatim: as a localized key, the URL would be read as a
            // Markdown link and drawn blue, like a value already entered.
            TextField(text: $address, prompt: Text(verbatim: "https://cloud.example.com/remote.php/dav/files/alex/")) {
                Text("Address")
            }
                .keyboardType(.URL)
                .textContentType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("User Name", text: $user)
                .textContentType(.username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("Password", text: $password)
                .textContentType(.password)
        } header: {
            Text("Your WebDAV Server")
        } footer: {
            Text("Sync puts a backup of everything on a server of your own — a Nextcloud, or a small WebDAV server in Docker — when you finish a workout and when you leave the app after a change. It goes nowhere else. The app makes a folder called HippoTrophy at this address and writes only there. HTTPS only; the FAQ explains how to use a certificate of your own.")
        }

        Section {
            Button {
                Task { await connect() }
            } label: {
                HStack {
                    Text("Connect")
                    if isConnecting {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isConnecting || address.isEmpty || user.isEmpty || password.isEmpty)
        } footer: {
            if let connectProblem {
                warning(connectProblem.localizedDescription)
            }
        }
    }

    private func connect() async {
        isConnecting = true
        connectProblem = nil
        let problem = await center.connect(address: address, user: user, password: password)
        isConnecting = false
        guard problem == nil else {
            connectProblem = problem
            return
        }
        password = ""
        if !center.state.foreignBackupOnServer {
            await run(.manual)
        }
    }

    // MARK: - Connected

    @ViewBuilder private func connected(_ connection: SyncCenter.Connection) -> some View {
        Section {
            LabeledContent("Folder", value: connection.layout.folder.absoluteString)
            LabeledContent("User Name", value: connection.user)
        } header: {
            Text("Your WebDAV Server")
        }

        if center.state.foreignBackupOnServer {
            Section {
                warning(SyncProblem.foreignBackup.localizedDescription)
                Button {
                    Task { await importFromServer() }
                } label: {
                    HStack {
                        Text("Import It onto This iPhone")
                        if isDownloading {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isDownloading)
                if let downloadProblem {
                    warning(downloadProblem.localizedDescription)
                }
                Button("Replace It with This iPhone's Data", role: .destructive) {
                    confirmReplace = true
                }
                .confirmationDialog("Replace the backup on the server?", isPresented: $confirmReplace, titleVisibility: .visible) {
                    Button("Replace", role: .destructive) {
                        Task { await run(.replaceServer) }
                    }
                } message: {
                    Text("The backup on the server is written over with what is on this iPhone. The copies in history/ stay.")
                }
            } header: {
                Text("Another Backup on the Server")
            } footer: {
                Text("Import goes as any import does: you pick what to bring in, and your workouts are added to it or replaced. After that, this iPhone writes to the server — with what it has now, both.")
            }
        }

        Section {
            LabeledContent("Last Upload") {
                if let date = center.state.lastUpload {
                    Text(date, format: .relative(presentation: .named))
                } else {
                    Text("Not yet")
                }
            }
            // Waiting for the user is said once, in its own section.
            if let error = center.state.lastError, !center.state.foreignBackupOnServer {
                warning(error)
            }
            Button {
                Task { await run(.manual) }
            } label: {
                HStack {
                    Text("Sync Now")
                    if center.isSyncing {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(center.isSyncing || center.state.foreignBackupOnServer)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let syncNote {
                    Text(syncNote)
                }
                Text("The app uploads when you finish a workout and when you leave it after a change, never while a workout is running. On the server are backup.zip, the newest, and in history/ a copy for each of the last 14 days you trained or changed something.")
            }
        }

        if measuresHeartRate || hasMeasured {
            Section {
                Toggle("Include Health Data", isOn: $syncsHealthData)
            } footer: {
                Text("The heart rate your watch measured in a workout. Off, the next upload leaves it out of backup.zip; copies already in history/ keep it until they are replaced. An average that stands in an exercise's Heart Rate field belongs to the workout and is always in it.")
            }
        }

        Section {
            Button("Turn Off Sync", role: .destructive) {
                confirmTurnOff = true
            }
            .confirmationDialog("Turn off sync?", isPresented: $confirmTurnOff, titleVisibility: .visible) {
                Button("Turn Off", role: .destructive) {
                    center.disconnect()
                    syncNote = nil
                }
            } message: {
                Text("The address and password are removed from this iPhone. What is on the server stays there.")
            }
        }
    }

    private func importFromServer() async {
        isDownloading = true
        downloadProblem = nil
        defer { isDownloading = false }
        switch await center.downloadBackup() {
        case .success(let backup):
            incoming = IncomingBackup(data: backup.data, source: .server(etag: backup.etag))
        case .failure(let problem):
            downloadProblem = problem
        }
    }

    private func run(_ trigger: SyncTrigger) async {
        syncNote = nil
        switch await center.sync(trigger, in: modelContext) {
        case .uploaded: syncNote = "Uploaded."
        case .unchanged: syncNote = nil
        case .workoutRunning: syncNote = "A workout is running. The app uploads once it is finished."
        case .waitingForDecision, .failed, .off: syncNote = nil
        }
    }

    private func warning(_ text: String) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        }
    }
}

#Preview {
    NavigationStack {
        SyncSettingsView()
    }
    .modelContainer(for: AppSchema.models, inMemory: true)
}
