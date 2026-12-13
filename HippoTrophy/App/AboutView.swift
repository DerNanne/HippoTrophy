import SwiftUI
import UIKit

/// Settings → About: which version this is, for a message to support or to
/// tell two builds apart, and the pages that go with the app.
struct AboutView: View {
    private let build = AppBuild.current
    private let link = WatchLink.shared
    @State private var copiedCount = 0
    @State private var showsCopied = false

    /// Only of a watch paired now.
    private var watch: AppBuild? { link.isPaired ? link.watchBuild : nil }

    var body: some View {
        List {
            Section {
                Button(action: copy) {
                    VStack(alignment: .leading, spacing: 10) {
                        row("Version", build.text)
                        if let revision = build.revision {
                            row("Development Version", revision.text)
                            row("Built", revision.date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Copies the version")
                if let watch {
                    VStack(alignment: .leading, spacing: 10) {
                        row("Apple Watch", watch.text)
                        if let revision = watch.revision {
                            row("Development Version", revision.text)
                            row("Built", revision.date.formatted(date: .abbreviated, time: .shortened))
                        }
                        if !watch.isSame(as: build) {
                            Label("Not the version on this iPhone", systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .symbolRenderingMode(.multicolor)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(showsCopied ? "Copied." : "Tap the version to copy it.")
                    if watch != nil {
                        Text("The watch says which version it has when you open HippoTrophy there.")
                    }
                }
            }

            Section {
                page("Support", "lifepreserver", "https://dernanne.github.io/hippotrophy-web/support.html")
                page("Privacy Policy (German)", "hand.raised", "https://dernanne.github.io/hippotrophy-web/datenschutz.html")
                page("Source Code", "chevron.left.forwardslash.chevron.right", "https://github.com/DerNanne/HippoTrophy")
            } footer: {
                Text("HippoTrophy is open source, under the GNU Affero General Public License 3.0. These pages open in your browser.")
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: copiedCount)
        .task(id: copiedCount) {
            guard copiedCount > 0 else { return }
            showsCopied = true
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            showsCopied = false
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent {
            Text(value).monospacedDigit()
        } label: {
            Text(title)
        }
    }

    @ViewBuilder private func page(_ title: String, _ symbol: String, _ address: String) -> some View {
        if let url = URL(string: address) {
            Link(destination: url) {
                Label(title, systemImage: symbol)
            }
        }
    }

    private func copy() {
        UIPasteboard.general.string = Self.copyText(of: build, watch: watch)
        copiedCount += 1
    }

    /// What a message to support needs, in one line per device.
    nonisolated static func copyText(of build: AppBuild, watch: AppBuild?) -> String {
        func line(_ name: String, _ build: AppBuild) -> String {
            ["\(name) \(build.text)", build.revision?.text].compactMap { $0 }.joined(separator: " · ")
        }
        return ([line("HippoTrophy", build)] + (watch.map { [line("Apple Watch", $0)] } ?? [])).joined(separator: "\n")
    }
}

#Preview {
    NavigationStack { AboutView() }
}
