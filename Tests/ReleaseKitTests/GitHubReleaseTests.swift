import Foundation
import Testing
@testable import ReleaseKit

private func release(_ tag: String, assets: [String] = []) -> GitHubRelease {
    GitHubRelease(["id": 1, "tag_name": .string(tag), "assets": .array(assets.map { ["name": .string($0), "state": "uploaded"] })])
}

private func plan(_ platform: Platform, cloud: CloudTarget? = nil, release: Bool = true) -> ReleasePlan {
    let app = ASCApp(id: "1", name: "Demo", bundleID: "com.example.demo", sku: "demo", primaryLocale: "en-US")
    let repo = GitHubRepo(owner: "me", name: "demo", projectDir: ".")
    var p = ReleasePlan(app: app, projectRoot: URL(fileURLWithPath: "/tmp"), version: "5.7.0", build: 142, recipe: IOSRecipe(), teamID: nil,
                        groups: [], whatsNew: [:], submitForReview: false, rehearsal: false)
    p.platform = platform
    if let cloud { p.cloud = CloudBuild(repo: repo, target: cloud) }
    if platform == .android { p.play = PlayTarget(track: "internal", status: "completed", userFraction: nil) }
    if release { p.githubRelease = repo }
    return p
}

@Test func oneReleaseForEveryBuildOfAVersion() {
    #expect(GitHubRelease.matches("v5.7.0", version: "5.7.0"))
    #expect(GitHubRelease.matches("5.7.0", version: "5.7.0"))
    #expect(GitHubRelease.matches("v5.7.0+139", version: "5.7.0"))
    #expect(!GitHubRelease.matches("v5.7.01", version: "5.7.0"))
    #expect(!GitHubRelease.matches("v5.7.0-beta", version: "5.7.0"))
    #expect(!GitHubRelease.matches("", version: "5.7.0"))
    let list = [release("v5.6.0"), release("v5.7.0+139"), release("v5.7.0")]
    #expect(GitHubRelease.best(list, version: "5.7.0")?.tag == "v5.7.0")
    #expect(GitHubRelease.best(Array(list.prefix(2)), version: "5.7.0")?.tag == "v5.7.0+139")
    #expect(GitHubRelease.best(list, version: "5.8.0") == nil)
}

@Test func releaseTextHasEveryLanguageOnce() {
    #expect(GitHubRelease.body(from: ["en-US": "Fixes", "ar": "إصلاحات\n", "en-GB": "Fixes", "fr": " "]) == "إصلاحات\n\n---\n\nFixes")
    #expect(GitHubRelease.body(from: [:]).isEmpty)
}

@Test func releaseFilesAreTheInstallableOnes() {
    #expect(ReleaseFile.of(.android, cloud: nil)?.name(project: "demo") == "demo-android.apk")
    #expect(ReleaseFile.of(.android, cloud: .android) == .apk)
    #expect(ReleaseFile.of(.macos, cloud: nil)?.name(project: "demo", arch: "arm64") == "demo-macos-arm64.zip")
    #expect(ReleaseFile.of(.windows, cloud: .windowsMSIX)?.name(project: "demo") == "demo-windows-x64.zip")
    #expect(ReleaseFile.of(.windows, cloud: .windows) == nil)
    #expect(ReleaseFile.of(.ios, cloud: .ios) == nil)
}

@MainActor @Test func releaseStepOnlyWhenChosenAndPossible() {
    #expect(ReleaseRun(plan: plan(.android)).steps.last?.id == .githubRelease)
    #expect(ReleaseRun(plan: plan(.windows, cloud: .windowsMSIX)).steps.last?.id == .githubRelease)
    #expect(!ReleaseRun(plan: plan(.android, release: false)).steps.contains { $0.id == .githubRelease })
    #expect(!ReleaseRun(plan: plan(.windows, cloud: .windows)).steps.contains { $0.id == .githubRelease })
    #expect(!ReleaseRun(plan: plan(.ios, cloud: .ios)).steps.contains { $0.id == .githubRelease })
    let mac = ReleaseRun(plan: plan(.macos)).steps.map(\.id)
    #expect(mac.firstIndex(of: .githubRelease) == mac.firstIndex(of: .upload)! + 1)
}

@MainActor @Test func aGitHubOnlyRunTouchesNoStore() {
    func steps(_ platform: Platform, cloud: CloudTarget? = nil) -> [StepID] {
        var p = plan(platform, cloud: cloud)
        p.play = nil
        p.githubOnly = true
        return ReleaseRun(plan: p).steps.map(\.id)
    }
    #expect(steps(.android) == [.prepare, .githubRelease])
    #expect(steps(.android, cloud: .android) == [.prepare, .cloudBuild, .githubRelease])
    #expect(steps(.windows, cloud: .windowsMSIX) == [.prepare, .cloudBuild, .githubRelease])
    #expect(steps(.macos) == [.prepare, .archive, .githubRelease])
    #expect(steps(.ios) == [.prepare, .archive, .sign, .export, .githubRelease])
}

@MainActor @Test func aWaitingRunCanBeCancelled() {
    let run = ReleaseRun(plan: plan(.android))
    var finished = 0
    run.onFinish = { _ in finished += 1 }
    run.cancel()
    run.start()
    run.cancel()
    #expect(run.phase == .cancelled && finished == 1 && !run.uploadedToApple)
}

@Test func androidWorkflowChecksOutSiblingsAndBuildsAnAPK() {
    let siblings = [SiblingRepo(fullName: "me/tour", folder: "tour")]
    let y = CloudWorkflow.androidYAML(projectDir: ".", flutterVersion: "3.50.0", siblings: siblings, directDownload: true)
    #expect(y.contains("          repository: me/tour\n          path: \"tour\"\n\n      - name: Set up Java"))
    #expect(y.contains("working-directory: app\n"))
    #expect(y.contains("path: app/build/app/outputs/bundle/release/app-release.aab"))
    #expect(y.contains("path: app/build/app/outputs/flutter-apk/app-release.apk"))
    #expect(CloudWorkflow.problem(y, siblings: siblings, directDownload: true) == nil)
    let plain = CloudWorkflow.androidYAML(projectDir: ".", flutterVersion: nil)
    #expect(!plain.contains("direct_download"))
    #expect(CloudWorkflow.problem(plain, siblings: []) == nil)
    #expect(CloudWorkflow.problem(plain, siblings: siblings)?.contains("me/tour") == true)
    #expect(CloudWorkflow.problem(plain, siblings: [], directDownload: true) != nil)
    #expect(CloudWorkflow.problem(CloudWorkflow.windowsMSIXYAML(projectDir: ".", flutterVersion: nil), siblings: [], directDownload: true) == nil)
}

@Test func developerIDCertificateOfTheTeam() {
    let out = """
      1) \(String(repeating: "A", count: 40)) "Apple Development: Me (QQQQQQQQQQ)"
      2) \(String(repeating: "B", count: 40)) "Developer ID Application: Other (OTHERTEAM1)"
      3) \(String(repeating: "C", count: 40)) "Developer ID Application: Me (MYTEAM1234)"
         3 valid identities found
    """
    #expect(DeveloperID.identity(in: out, team: "MYTEAM1234") == String(repeating: "C", count: 40))
    #expect(DeveloperID.identity(in: out, team: "NOBODY") == nil)
    #expect(DeveloperID.identity(in: out, team: nil) == String(repeating: "B", count: 40))
}

@Test func entitlementsThatNeedAProfileAreLeftOut() {
    let r = DeveloperID.withoutProfile([
        "com.apple.application-identifier": "T.a", "com.apple.developer.team-identifier": "T", "com.apple.developer.aps-environment": "development",
        "com.apple.security.app-sandbox": true, "com.apple.security.application-groups": ["group.a"], "com.apple.security.get-task-allow": true,
        "keychain-access-groups": ["T.a"],
    ])
    #expect(r.kept.keys.sorted() == ["com.apple.security.app-sandbox", "com.apple.security.application-groups"])
    #expect(r.dropped == ["com.apple.developer.aps-environment", "keychain-access-groups"])
}

@MainActor @Test func notaryAnswerIsFoundAmongOtherLines() {
    #expect(ReleaseRun.notaryResult("Waiting…\n{\"id\":\"a\",\"status\":\"Accepted\"}\n")["status"].string == "Accepted")
    #expect(ReleaseRun.notaryResult("Error: no key").isNull)
}

@Test func recipeWithoutTheReleaseChoiceStillLoads() throws {
    let old = try JSONEncoder().encode(IOSRecipe())
    #expect(try JSONDecoder().decode(IOSRecipe.self, from: old).githubRelease == nil)
}

/// Answers like GitHub's releases API, for one repository kept in memory.
private final class FakeGitHub: URLProtocol, @unchecked Sendable {
    struct File { var id: Int, name: String, state: String }
    nonisolated(unsafe) static var tags: [(id: Int, tag: String, body: String)] = []
    nonisolated(unsafe) static var files: [File] = []
    nonisolated(unsafe) static var calls: [String] = []
    /// Another run makes the release just before ours does.
    nonisolated(unsafe) static var race = false
    nonisolated(unsafe) static var failUpload = false
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (status, json) = Self.lock.withLock { answer() }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: status == 204 ? Data() : try! JSONEncoder().encode(json))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func body() -> JSONValue {
        guard let s = request.httpBodyStream else { return request.httpBody.flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) } ?? .null }
        s.open()
        defer { s.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 4096)
        while case let n = s.read(&buffer, maxLength: buffer.count), n > 0 { data.append(contentsOf: buffer[..<n]) }
        return (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
    }

    private static func json(_ f: File) -> JSONValue {
        ["id": .number(Double(f.id)), "name": .string(f.name), "state": .string(f.state), "browser_download_url": .string("https://dl/\(f.name)")]
    }
    private static func json(_ r: (id: Int, tag: String, body: String)) -> JSONValue {
        ["id": .number(Double(r.id)), "tag_name": .string(r.tag), "body": .string(r.body), "html_url": .string("https://gh/\(r.tag)"), "assets": .array(files.map(json))]
    }

    private func answer() -> (Int, JSONValue) {
        // A run that waits in GitHub's queue: it has no title of its own yet.
        if request.url!.path.hasSuffix("/dispatches") { return body()["return_run_details"].bool == true ? (200, ["workflow_run_id": 7]) : (204, .null) }
        if request.url!.path.hasSuffix("/actions/runs/7") { return (200, ["id": 7, "status": "queued", "display_title": "Release Desk Android", "html_url": "https://gh/7"]) }
        let url = request.url!, path = url.path.replacingOccurrences(of: "/repos/me/demo/releases", with: "")
        Self.calls.append("\(request.httpMethod!) \(url.host!)\(path)")
        switch (request.httpMethod!, path) {
        case ("GET", ""): return (200, .array(Self.tags.map(Self.json)))
        case ("POST", ""):
            let b = body()
            let new = (id: Self.tags.count + 1, tag: b["tag_name"].string!, body: Self.race ? "" : b["body"].string!)
            Self.tags.append(new)
            return Self.race ? (422, ["message": "Validation Failed", "errors": [["code": "already_exists"]]]) : (201, Self.json(new))
        case ("PATCH", let p) where !p.hasPrefix("/assets"):
            Self.tags[0].body = body()["body"].string!
            return (200, Self.json(Self.tags[0]))
        case ("GET", _): return (200, Self.json(Self.tags[0]))
        case ("DELETE", _):
            Self.files.removeAll { "\($0.id)" == url.lastPathComponent }
            return (204, .null)
        case ("PATCH", _):
            let i = Self.files.firstIndex { "\($0.id)" == url.lastPathComponent }!
            Self.files[i].name = body()["name"].string!
            return (200, Self.json(Self.files[i]))
        default:
            let name = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "name" }!.value!
            if Self.files.contains(where: { $0.name == name }) { return (422, ["message": "already_exists"]) }
            let f = File(id: 100 + Self.calls.count, name: name, state: Self.failUpload ? "starter" : "uploaded")
            Self.files.append(f)
            return Self.failUpload ? (502, ["message": "Bad gateway"]) : (201, Self.json(f))
        }
    }

    static func client() -> GitHubClient {
        (tags, files, calls, race, failUpload) = ([], [], [], false, false)
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [FakeGitHub.self]
        return GitHubClient(session: URLSession(configuration: c), token: "test")
    }
}

@Suite(.serialized) struct GitHubReleaseUploads {
    let repo = GitHubRepo(owner: "me", name: "demo", projectDir: ".")
    let file: URL

    init() throws {
        file = FileManager.default.temporaryDirectory.appendingPathComponent("rd-\(UUID().uuidString).apk")
        try Data("apk".utf8).write(to: file)
    }

    @Test func platformsShareTheReleaseAndANewBuildReplacesItsOwnFile() async throws {
        let github = FakeGitHub.client()
        let first = try await github.findOrCreateRelease(repo, version: "5.7.0", body: "Notes", commit: nil)
        #expect(first.created && first.release.tag == "v5.7.0" && first.release.body == "Notes")
        _ = try await github.upload(file, as: "demo-android.apk", to: first.release, repo: repo) { _ in }
        let second = try await github.findOrCreateRelease(repo, version: "5.7.0", body: "Other", commit: nil)
        #expect(!second.created && second.release.id == first.release.id && second.release.body == "Notes")
        _ = try await github.upload(file, as: "demo-windows-x64.zip", to: second.release, repo: repo) { _ in }
        #expect(FakeGitHub.files.map(\.name) == ["demo-android.apk", "demo-windows-x64.zip"])
        let oldID = FakeGitHub.files[0].id
        let address = try await github.upload(file, as: "demo-android.apk", to: second.release, repo: repo) { _ in }
        #expect(address == "https://dl/demo-android.apk")
        #expect(Set(FakeGitHub.files.map(\.name)) == ["demo-android.apk", "demo-windows-x64.zip"])
        #expect(!FakeGitHub.files.contains { $0.id == oldID })
        #expect(FakeGitHub.tags.count == 1)
    }

    @Test func aMacBuildForOtherProcessorsReplacesTheLastOne() async throws {
        let github = FakeGitHub.client()
        let r = try await github.findOrCreateRelease(repo, version: "5.7.0", body: "", commit: nil).release
        for name in ["demo-macos-arm64.zip", "demo-android.apk"] { _ = try await github.upload(file, as: name, to: r, repo: repo) { _ in } }
        _ = try await github.upload(file, as: "demo-macos-universal.zip", stem: ReleaseFile.macApp.stem(project: "demo"), to: r, repo: repo) { _ in }
        #expect(FakeGitHub.files.map(\.name) == ["demo-android.apk", "demo-macos-universal.zip"])
    }

    @Test func aFailedUploadKeepsTheOldFileAndCanBeRepeated() async throws {
        let github = FakeGitHub.client()
        let r = try await github.findOrCreateRelease(repo, version: "5.7.0", body: "", commit: nil).release
        _ = try await github.upload(file, as: "demo-android.apk", to: r, repo: repo) { _ in }
        let oldID = FakeGitHub.files[0].id
        FakeGitHub.failUpload = true
        await #expect(throws: ReleaseError.self) { try await github.upload(file, as: "demo-android.apk", to: r, repo: repo) { _ in } }
        #expect(FakeGitHub.files.contains { $0.id == oldID && $0.name == "demo-android.apk" })
        FakeGitHub.failUpload = false
        _ = try await github.upload(file, as: "demo-android.apk", to: r, repo: repo) { _ in }
        #expect(FakeGitHub.files.map(\.name) == ["demo-android.apk"])
    }

    @Test func twoRunsMakingTheReleaseAtOnceEndUpInOne() async throws {
        let github = FakeGitHub.client()
        FakeGitHub.race = true
        let r = try await github.findOrCreateRelease(repo, version: "5.7.0", body: "Notes", commit: "abc")
        #expect(!r.created && r.release.tag == "v5.7.0" && FakeGitHub.tags.count == 1)
    }

    @Test func aQueuedRunIsFoundWithoutItsTitle() async throws {
        let run = try await FakeGitHub.client().dispatch(repo, file: "release-desk-android.yml", ref: "main", inputs: ["version": "5.7.0"], marker: "rd-1")
        #expect(run.id == 7 && run.status == "queued")
    }

    @Test func aReleaseWithoutTextGetsIt() async throws {
        let github = FakeGitHub.client()
        FakeGitHub.tags = [(1, "v5.7.0+139", "")]
        let r = try await github.findOrCreateRelease(repo, version: "5.7.0", body: "Notes", commit: nil)
        #expect(!r.created && r.release.body == "Notes" && r.release.tag == "v5.7.0+139")
    }
}
