import SwiftUI
import SwiftData

/// Settings → Server: signing in on the user's own HippoTrophy server, what
/// the last run did, what it waits for, and leaving it again.
struct ServerSettingsView: View {
    private let center = ServerCenter.shared

    var body: some View {
        List {
            if let connection = center.connection {
                ServerConnectedSections(center: center, connection: connection)
            } else {
                ServerSetupSections(center: center)
            }
        }
        .navigationTitle("Server")
        .navigationBarTitleDisplayMode(.inline)
        .looksAfterSync()
    }
}

/// A line with the sign for what is wrong or waits for the user.
struct ServerWarning: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
        }
    }
}

/// A button that shows it is at work, and cannot be tapped meanwhile.
struct WorkingButton: View {
    let title: LocalizedStringKey
    var role: ButtonRole?
    let isWorking: Bool
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            HStack {
                Text(title)
                if isWorking {
                    Spacer()
                    ProgressView()
                }
            }
        }
        .disabled(isWorking)
    }
}

// MARK: - No server yet

private struct ServerSetupSections: View {
    let center: ServerCenter

    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var problem: ServerProblem?

    var body: some View {
        Section {
            // Verbatim: as a localized key it would be drawn as a link.
            TextField(text: $address, prompt: Text(verbatim: "https://hippotrophy.example.com")) {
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
            Text("Your HippoTrophy Server")
        } footer: {
            Text("Keeps this iPhone and your other devices the same, over a server of your own. Nothing is sent anywhere else. The password is not kept on this iPhone.")
        }
        // A warning about what was typed goes once it is typed anew.
        .onChange(of: [address, user, password]) { problem = nil }

        Section {
            WorkingButton(title: "Connect", isWorking: isConnecting) {
                Task { await connect() }
            }
            .disabled(address.isEmpty || user.isEmpty || password.isEmpty)
        } footer: {
            if let problem {
                ServerWarning(problem.whileSigningIn)
            }
        }
    }

    private func connect() async {
        isConnecting = true
        problem = nil
        let found = await center.connect(address: address, user: user, password: password)
        isConnecting = false
        problem = found
        if found == nil { await center.sync() }
    }
}

// MARK: - Connected

private struct ServerConnectedSections: View {
    let center: ServerCenter
    let connection: ServerCenter.Connection

    @AppStorage(SettingsKey.syncsHealthData) private var syncsHealthData = true
    @State private var confirmsDisconnect = false
    @State private var isDisconnecting = false

    var body: some View {
        Section("Your HippoTrophy Server") {
            LabeledContent("Address", value: connection.address.text)
            LabeledContent("User Name", value: connection.user)
        }

        if center.state.isSignedOut {
            ServerSignInSection(center: center)
        }
        switch center.question {
        case .whoseData(let here, let onServer):
            ServerChoiceSection(center: center, here: here, onServer: onServer)
        case .deletions(let deletions, let here, let onServer):
            ServerDeletionsSection(center: center, deletions: deletions, here: here, onServer: onServer)
        case nil:
            EmptyView()
        }

        Section {
            LabeledContent("Last Sync") {
                if let date = center.state.lastSync {
                    Text(date, format: .relative(presentation: .named))
                } else {
                    Text("Not yet")
                }
            }
            // Being signed out is said once, in its own section.
            if let error = center.state.lastError, !center.state.isSignedOut {
                ServerWarning(error)
            }
            WorkingButton(title: "Sync Now", isWorking: center.isSyncing) {
                Task { await center.sync() }
            }
            .disabled(center.waitsForUser)
            if let notice = center.notice {
                NavigationLink {
                    ServerNoticeView()
                        .looksAfterSync()
                } label: {
                    LabeledContent(ServerNoticeView.title, value: "\(notice.items.count)")
                }
            }
        } footer: {
            Text("Syncs when you open the app, when you leave it and when you finish a workout. While you train or edit something, it waits.")
        }

        Section {
            Toggle("Include Health Data", isOn: $syncsHealthData)
        } footer: {
            Text("The heart rate and calories measured in a workout. Off, this iPhone neither sends them nor takes those of your other devices. What is on the server already stays there. WebDAV Backup goes by the same switch.")
        }

        Section {
            WorkingButton(title: "Disconnect", role: .destructive, isWorking: isDisconnecting) {
                confirmsDisconnect = true
            }
            .confirmationDialog("Disconnect from the server?", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) {
                    Task {
                        isDisconnecting = true
                        await center.disconnect()
                        isDisconnecting = false
                    }
                }
            } message: {
                Text("What is on this iPhone stays, and so does what is on the server. They no longer follow each other. To connect again, you choose which of the two stands.")
            }
        }
    }
}

private struct ServerSignInSection: View {
    let center: ServerCenter

    @State private var password = ""
    @State private var isSigningIn = false
    @State private var problem: ServerProblem?

    var body: some View {
        Section("Signed Out") {
            ServerWarning(ServerProblem.signedOut.localizedDescription)
            SecureField("Password", text: $password)
                .textContentType(.password)
                .onChange(of: password) { problem = nil }
            if let problem {
                ServerWarning(problem.whileSigningIn)
            }
            WorkingButton(title: "Sign In", isWorking: isSigningIn) {
                Task { await signIn() }
            }
            .disabled(password.isEmpty)
        }
    }

    private func signIn() async {
        isSigningIn = true
        problem = nil
        let found = await center.signInAgain(password: password)
        isSigningIn = false
        problem = found
        if found == nil { await center.sync() }
    }
}

#Preview {
    NavigationStack {
        ServerSettingsView()
    }
    .modelContainer(for: AppSchema.models, inMemory: true)
}
