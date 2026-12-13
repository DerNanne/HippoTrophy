import Foundation
import Testing
@testable import HippoTrophy

/// What Settings → About says of a build.
struct AppBuildTests {
    private func revision(_ branch: String = "feature-230/time-cardio", commit: String = "d07335e", changes: Bool = false, builtAt: Int = 1_797_159_000) -> AppBuild.Revision {
        AppBuild.Revision(branch: branch, commit: commit, hasChanges: changes, builtAt: builtAt)
    }

    @Test func aRevisionNamesTheFeatureAndTheCommit() {
        #expect(revision().text == "feature-230 · d07335e")
        #expect(revision("main").text == "main · d07335e")
        #expect(revision("").text == "d07335e")
        #expect(revision(changes: true).text == "feature-230 · d07335e + changes")
    }

    /// As `Config/write-revision.sh` writes it.
    @Test func readsWhatTheScriptWrites() throws {
        let json = #"{"branch":"feature-230/time-cardio","commit":"d07335e","hasChanges":true,"builtAt":1797159000}"#
        #expect(try JSONDecoder().decode(AppBuild.Revision.self, from: Data(json.utf8)) == revision(changes: true))
    }

    /// iPhone and watch are built one after the other.
    @Test func theSameCodeBuiltLaterIsTheSame() {
        let iPhone = AppBuild(version: "1.1.1", build: "34", revision: revision())
        #expect(iPhone.isSame(as: AppBuild(version: "1.1.1", build: "34", revision: revision(builtAt: 1_797_159_900))))
        #expect(!iPhone.isSame(as: AppBuild(version: "1.1.1", build: "34", revision: revision(commit: "f3c6ba3"))))
        #expect(!iPhone.isSame(as: AppBuild(version: "1.1.1", build: "34")))
        #expect(!iPhone.isSame(as: AppBuild(version: "1.1.1", build: "33", revision: revision())))
    }

    @Test func copiedThereIsALineForEachDevice() {
        let iPhone = AppBuild(version: "1.1.1", build: "34")
        #expect(AboutView.copyText(of: iPhone, watch: nil) == "HippoTrophy 1.1.1 (34)")
        let watch = AppBuild(version: "1.1.1", build: "34", revision: revision())
        #expect(AboutView.copyText(of: iPhone, watch: watch) == "HippoTrophy 1.1.1 (34)\nApple Watch 1.1.1 (34) · feature-230 · d07335e")
    }

    @Test func aBuildSurvivesTheWayFromTheWatch() throws {
        let build = AppBuild(version: "1.1.1", build: "34", revision: revision())
        #expect(try WatchWire.decode(AppBuild.self, from: WatchWire.encode(build)) == build)
    }

    @Test func theRunningAppKnowsItsVersion() {
        #expect(AppBuild.current.build == String(Bundle.main.buildNumber))
        #expect(AppBuild.current.version.contains("."))
    }
}
