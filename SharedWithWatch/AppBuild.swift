import Foundation

/// Which HippoTrophy this is: version and build, and for a build that did not
/// come through TestFlight or the App Store, the commit it was made from. The
/// build number stands still between two uploads, so it cannot tell such
/// builds apart.
nonisolated struct AppBuild: Codable, Equatable {
    var version: String
    var build: String
    /// Nil in everything Apple hands out.
    var revision: Revision?

    /// Written by `Config/write-revision.sh` into a Debug build.
    struct Revision: Codable, Equatable {
        /// Empty when no branch was checked out.
        var branch: String
        var commit: String
        /// Built with changes nobody had committed yet.
        var hasChanges: Bool
        /// In seconds since 1970.
        var builtAt: Int

        var date: Date { Date(timeIntervalSince1970: TimeInterval(builtAt)) }

        /// `feature-230 · d07335e`: of a branch, what comes before the slash.
        var text: String {
            let name = branch.split(separator: "/").first.map(String.init) ?? ""
            return [name, commit + (hasChanges ? " + changes" : "")].filter { !$0.isEmpty }.joined(separator: " · ")
        }
    }

    /// `1.1.0 (33)`
    var text: String { "\(version) (\(build))" }

    /// The same code, whenever it was built.
    func isSame(as other: AppBuild) -> Bool {
        version == other.version && build == other.build
            && revision?.commit == other.revision?.commit && revision?.hasChanges == other.revision?.hasChanges
    }

    /// The app that is running.
    static let current = AppBuild(of: .main)

    init(version: String, build: String, revision: Revision? = nil) {
        self.version = version
        self.build = build
        self.revision = revision
    }

    init(of bundle: Bundle) {
        self.init(
            version: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?",
            build: bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        )
        #if DEBUG
        revision = bundle.url(forResource: "Revision", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(Revision.self, from: $0) }
        #endif
    }
}
