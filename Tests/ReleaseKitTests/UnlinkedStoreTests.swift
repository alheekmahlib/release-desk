import Foundation
import Testing
@testable import ReleaseKit

private let sample = UnlinkedStoreApp(storeID: " 9nblggh4r315 ", name: #"قرآن "Pro""#, identityName: "123Pub.App",
                                      publisher: "CN=11111111-2222-3333-4444-555555555555", publisherDisplayName: "Some One")

@Test func unlinkedAppValuesAreChecked() {
    #expect(sample.storeID == "9NBLGGH4R315" && sample.appID == "msstore:9NBLGGH4R315")
    #expect(sample.problem == nil)
    func with(_ change: (inout UnlinkedStoreApp) -> Void) -> String? { var a = sample; change(&a); return a.problem }
    #expect(with { $0.storeID = "123" } != nil)
    #expect(with { $0.identityName = "has space" } != nil)
    #expect(with { $0.publisher = "1111" } != nil)
    #expect(with { $0.publisherDisplayName = "" } != nil)
}

@Test func unlinkedTeamsStayReadableByEarlierVersions() throws {
    var team = Team(name: "Store", teamID: nil, credential: .unlinkedPartnerCenter)
    team.unlinkedApps = [sample]
    let data = try JSONEncoder().encode(team)
    #expect(try JSONDecoder().decode(Team.self, from: data) == team)
    #expect(team.credential.isUnlinked && team.credential.store == .microsoft)
    #expect(!Credential.partnerCenter(tenantID: "t", clientID: "c", sellerID: "s").isUnlinked)
    // Earlier versions know only this case, so the credential has to use it.
    #expect(String(decoding: data, as: UTF8.self).contains("\"partnerCenter\""))
    // A team saved before this mode has no unlinkedApps.
    let old = try JSONEncoder().encode(Team(name: "Old", teamID: nil, credential: .agcClient(clientID: "1")))
    #expect(try JSONDecoder().decode(Team.self, from: old).unlinkedApps == nil)
}

@Test func msixConfigIsAddedToAPlainPubspec() throws {
    let before = "name: app\nversion: 1.2.0+3\n\ndev_dependencies:\n  # lints\n  flutter_lints: ^5.0.0\n\nflutter:\n  uses-material-design: true\n"
    #expect(MSIXConfig.problems(in: before, for: sample) == ["the msix package is not in dev_dependencies", "there is no msix_config"])
    let after = try MSIXConfig.adding(sample, to: before)
    #expect(MSIXConfig.problems(in: after, for: sample).isEmpty)
    #expect(after.contains("dev_dependencies:\n  msix: ^3.18.0\n  # lints\n  flutter_lints: ^5.0.0"))
    #expect(after.contains("flutter:\n  uses-material-design: true\n\nmsix_config:\n"))
    #expect(MSIXConfig.value("display_name", in: after) == #"قرآن "Pro""#)
    #expect(MSIXConfig.value("store", in: after) == "true")
    // Writing twice changes nothing more.
    #expect(try MSIXConfig.adding(sample, to: after) == after)
}

@Test func msixConfigKeepsWhatTheProjectSet() throws {
    let before = """
    name: app
    dev_dependencies:
        msix: ^3.16.0
    msix_config:
        display_name: My App # shown in Start
        logo_path: assets/logo.png
        identity_name: com.old.name
        startup_task:
            store: nested

        # capabilities
        capabilities: internetClient
    flutter:
        generate: true
    """
    let after = try MSIXConfig.adding(sample, to: before)
    #expect(MSIXConfig.problems(in: after, for: sample).isEmpty)
    #expect(after.contains("msix: ^3.16.0") && !after.contains("msix: ^3.18.0"))
    #expect(after.contains("    display_name: My App # shown in Start"))
    #expect(MSIXConfig.value("display_name", in: after) == "My App")
    #expect(MSIXConfig.value("identity_name", in: after) == "123Pub.App")
    #expect(!after.contains("com.old.name"))
    #expect(after.contains("    logo_path: assets/logo.png") && after.contains("        store: nested") && after.contains("    capabilities: internetClient"))
    #expect(MSIXConfig.value("store", in: after) == "true")
    #expect(after.hasSuffix("flutter:\n    generate: true"))
}

@Test func msixConfigKeepsWindowsLineEndings() throws {
    let after = try MSIXConfig.adding(sample, to: "name: app\r\ndev_dependencies:\r\n  test: any\r\n")
    #expect(!after.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
    #expect(MSIXConfig.problems(in: after, for: sample).isEmpty)
}

@Test func msixConfigOnOneLineIsLeftAlone() {
    #expect(throws: ReleaseError.self) { try MSIXConfig.adding(sample, to: "name: a\ndev_dependencies: {}\n") }
}

@Test func storeVersions() {
    #expect(MSIXConfig.versionProblem("1.4.0") == nil)
    for bad in ["0.9.0", "1.4", "1.4.0.1", "1.4.x", "1.4.70000", "1..0", ""] { #expect(MSIXConfig.versionProblem(bad) != nil) }
}

@Test func windowsMSIXWorkflowNeedsNoStoreSecrets() {
    let y = CloudTarget.windowsMSIX.yaml(projectDir: "mobile", recipe: IOSRecipe(), teamID: nil, flutterVersion: "3.50.0")
    #expect(CloudTarget.windowsMSIX.workflowFile != CloudTarget.windows.workflowFile)
    #expect(CloudTarget.windowsMSIX.secretNames.isEmpty)
    #expect(y.components(separatedBy: "{{ secrets.").count == 2 && y.contains("{{ secrets.\(CloudTarget.dartDefinesSecret) }}"))
    #expect(y.contains("if: inputs.dart_defines == 'true'") && y.contains("--dart-define-from-file="))
    #expect(y.contains("runs-on: windows-latest"))
    #expect(y.contains("dart run msix:create --store --build-windows false --version \"${{ inputs.version }}.0\""))
    #expect(y.contains("name: \(CloudTarget.msixArtifact)"))
    #expect(y.contains("path: mobile/release-desk-msix/release-desk.msix"))
    #expect(CloudTarget.windowsMSIX.yaml(projectDir: ".", recipe: IOSRecipe(), teamID: nil, flutterVersion: nil).contains("path: release-desk-msix/release-desk.msix"))
    #expect(!y.contains("\t"))
}

@MainActor @Test func unlinkedRunsEndWithTheBuild() {
    let app = ASCApp(id: sample.appID, name: sample.name, bundleID: sample.identityName, sku: "", primaryLocale: "")
    var plan = ReleasePlan(app: app, projectRoot: FileManager.default.temporaryDirectory, version: "1.0.0", build: 1, recipe: IOSRecipe(),
                           teamID: nil, groups: [], whatsNew: [:], submitForReview: false, rehearsal: false)
    plan.platform = .windows
    plan.cloud = CloudBuild(repo: GitHubRepo(owner: "o", name: "r", projectDir: "."), target: .windowsMSIX)
    plan.unlinked = sample
    #expect(ReleaseRun(plan: plan).steps.map(\.id) == [.prepare, .cloudBuild])
}

@Test func outsidePathsSkipCommentsAndOtherKeys() {
    let text = """
    dependencies:
      a:
        path: ../a
      b:
        # path: ../b
        path: packages/b
      c:
        path: "../c" # local
    msix_config:
      logo_path: ../logo.png
    packages:
      a:
        description:
          path: "../a"
    """
    #expect(SiblingRepo.outsidePaths(in: text) == ["../a", "../c"])
    #expect(SiblingRepo.outsidePaths(in: "    path: ../w\r\n    path: ../x\r\n") == ["../w", "../x"])
}

@Test func siblingReposAreFoundNextToTheProject() async throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("rd-siblings-\(UUID().uuidString)").resolvingSymlinksInPath()
    defer { try? FileManager.default.removeItem(at: base) }
    func repo(_ folder: String, _ remote: String?) async throws {
        let url = base.appendingPathComponent(folder)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        _ = try await Shell.capture("/usr/bin/git", ["-C", url.path, "init", "-q"])
        if let remote { _ = try await Shell.capture("/usr/bin/git", ["-C", url.path, "remote", "add", "origin", remote]) }
    }
    try await repo("app", "https://github.com/me/app.git")
    try await repo("tour", "git@github.com:me/spotlight.git")
    try await repo("local", nil)
    let root = base.appendingPathComponent("app/mobile")
    for d in ["app/mobile", "app/shared", "tour/pkg"] {
        try FileManager.default.createDirectory(at: base.appendingPathComponent(d), withIntermediateDirectories: true)
    }
    let gh = try #require(await GitHubRepo.detect(root))
    #expect(gh.projectDir == "mobile")
    // ../shared is in the project's own repository.
    try "x:\n  path: ../shared\ny:\n  path: ../../tour/pkg\n".write(to: root.appendingPathComponent("pubspec.yaml"), atomically: true, encoding: .utf8)
    #expect(try await SiblingRepo.detect(root, repo: gh) == [SiblingRepo(fullName: "me/spotlight", folder: "tour")])
    for missing in ["../../local", "../../nowhere"] {
        try "x:\n  path: \(missing)\n".write(to: root.appendingPathComponent("pubspec.yaml"), atomically: true, encoding: .utf8)
        await #expect(throws: ReleaseError.self) { try await SiblingRepo.detect(root, repo: gh) }
    }
}

@Test func windowsMSIXWorkflowChecksOutSiblings() {
    let siblings = [SiblingRepo(fullName: "me/spotlight", folder: "tour")]
    let y = CloudTarget.windowsMSIX.yaml(projectDir: ".", recipe: IOSRecipe(), teamID: nil, flutterVersion: nil, siblings: siblings)
    #expect(y.contains("          path: app\n") && y.contains("working-directory: app\n"))
    #expect(y.contains("          repository: me/spotlight\n          path: \"tour\"\n"))
    #expect(y.contains("path: app/release-desk-msix/release-desk.msix"))
    let plain = CloudTarget.windowsMSIX.yaml(projectDir: ".", recipe: IOSRecipe(), teamID: nil, flutterVersion: nil)
    #expect(CloudWorkflow.msixProblem(y, siblings: siblings, dartDefines: true) == nil)
    #expect(CloudWorkflow.msixProblem(plain, siblings: siblings, dartDefines: false)?.contains("me/spotlight") == true)
    #expect(CloudWorkflow.msixProblem("name: old", siblings: [], dartDefines: true) != nil)
    #expect(CloudWorkflow.msixProblem("name: old", siblings: [], dartDefines: false) == nil)
}
