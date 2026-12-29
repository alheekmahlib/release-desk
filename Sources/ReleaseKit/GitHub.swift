import Foundation

/// Where a project lives on GitHub, read from its git remote.
public struct GitHubRepo: Sendable, Hashable, Codable {
    public let owner: String
    public let name: String
    /// The Flutter project folder relative to the repository root ("." when it is the root).
    public let projectDir: String

    public var fullName: String { "\(owner)/\(name)" }
    public var actionsURL: URL { URL(string: "https://github.com/\(fullName)/actions")! }

    /// Reads `origin` of the repository that holds `projectRoot`.
    public static func detect(_ projectRoot: URL) async -> GitHubRepo? {
        guard let remote = try? await Shell.capture("/usr/bin/git", ["-C", projectRoot.path, "remote", "get-url", "origin"]),
              let top = try? await Shell.capture("/usr/bin/git", ["-C", projectRoot.path, "rev-parse", "--show-toplevel"]) else { return nil }
        let r = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let m = r.range(of: #"github\.com[:/]([^/]+)/([^/]+?)(\.git)?$"#, options: .regularExpression) else { return nil }
        let parts = r[m].replacingOccurrences(of: "github.com", with: "").dropFirst().split(separator: "/")
        guard parts.count == 2 else { return nil }
        let rootPath = URL(fileURLWithPath: top.trimmingCharacters(in: .whitespacesAndNewlines)).resolvingSymlinksInPath().path
        let projPath = projectRoot.resolvingSymlinksInPath().path
        var rel = projPath.hasPrefix(rootPath) ? String(projPath.dropFirst(rootPath.count)) : ""
        if rel.hasPrefix("/") { rel.removeFirst() }
        return GitHubRepo(owner: String(parts[0]), name: String(parts[1]).replacingOccurrences(of: ".git", with: ""),
                          projectDir: rel.isEmpty ? "." : rel)
    }
}

public struct WorkflowRun: Sendable, Hashable {
    public let id: Int
    public let status: String
    public let conclusion: String?
    public let htmlURL: String
    public let title: String
    /// The commit it builds.
    public let commit: String?
}

public struct WorkflowStep: Sendable, Hashable {
    public let name: String
    public let status: String
    public let conclusion: String?
    public let started: Date?
    public let completed: Date?
}

/// GitHub REST calls Release Desk needs for cloud builds. Signs in with the
/// GitHub CLI's token (`gh auth token`) or a token saved in the Keychain.
public actor GitHubClient {
    public static let workflowFile = CloudTarget.ios.workflowFile
    public static let secretNames = CloudTarget.ios.secretNames
    private var token: String?
    let session: URLSession

    public init() { session = URLSession(configuration: .ephemeral) }

    /// For tests: a session that answers by itself, and a token to go with it.
    init(session: URLSession, token: String) {
        self.session = session
        self.token = token
    }

    public static let keychainAccount = "github-token"

    /// The token, from the Keychain or the GitHub CLI.
    func authToken() async throws -> String {
        if let token { return token }
        if let saved = try? Keychain.read(account: Self.keychainAccount), !saved.isEmpty {
            token = saved
            return saved
        }
        if let t = try? await Shell.capture("gh", ["auth", "token"]), !t.isEmpty {
            token = t.trimmingCharacters(in: .whitespacesAndNewlines)
            return token!
        }
        throw ReleaseError.precondition("Release Desk needs GitHub: sign in with the GitHub CLI: gh auth login.")
    }

    /// The signed-in GitHub user, to show who Release Desk acts as.
    public func login() async throws -> String {
        try await send("GET", "/user")["login"].string ?? "?"
    }

    @discardableResult
    func send(_ method: String, _ path: String, body: JSONValue? = nil, accept: String = "application/vnd.github+json") async throws -> JSONValue {
        var req = URLRequest(url: URL(string: path.hasPrefix("https://") ? path : "https://api.github.com\(path)")!)
        req.httpMethod = method
        req.setValue("Bearer \(try await authToken())", forHTTPHeaderField: "Authorization")
        req.setValue(accept, forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = data.isEmpty ? JSONValue.null : ((try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .string(String(decoding: data, as: UTF8.self)))
        guard (200..<300).contains(status) else {
            throw ReleaseError.api(status: status, path: "github.com\(path)", messages: [json["message"].string ?? "GitHub said no"] + json["errors"].array.compactMap { $0["message"].string ?? $0["code"].string })
        }
        return json
    }

    public func defaultBranch(_ repo: GitHubRepo) async throws -> String {
        try await send("GET", "/repos/\(repo.fullName)")["default_branch"].string ?? "main"
    }

    /// A text file on the default branch, or nil when it isn't there.
    public func file(_ repo: GitHubRepo, path: String) async throws -> String? {
        let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        do {
            let content = try await send("GET", "/repos/\(repo.fullName)/contents/\(escaped)")["content"].string ?? ""
            return Data(base64Encoded: content, options: .ignoreUnknownCharacters).map { String(decoding: $0, as: UTF8.self) }
        } catch let e as ReleaseError where e.httpStatus == 404 {
            return nil
        }
    }

    /// Whether anyone can read the repository, and so another repository's workflow too.
    func isPublic(_ fullName: String) async throws -> Bool {
        try await send("GET", "/repos/\(fullName)")["private"].bool == false
    }

    /// Whether the workflow is on the default branch (needed to run it).
    public func hasWorkflow(_ repo: GitHubRepo, file: String = GitHubClient.workflowFile) async throws -> Bool {
        do {
            _ = try await send("GET", "/repos/\(repo.fullName)/actions/workflows/\(file)")
            return true
        } catch let e as ReleaseError where e.httpStatus == 404 {
            return false
        }
    }

    /// Names of the Actions secrets the workflow needs that the repository has.
    public func secretsPresent(_ repo: GitHubRepo) async throws -> Set<String> {
        let r = try await send("GET", "/repos/\(repo.fullName)/actions/secrets?per_page=100")
        return Set(r["secrets"].array.compactMap { $0["name"].string })
    }

    /// Sets an Actions secret with the GitHub CLI, which encrypts it for the repository.
    public func setSecret(_ name: String, value: String, repo: GitHubRepo) async throws {
        let out = LineCollector()
        let code = try await Shell.run("gh", ["secret", "set", name, "--repo", repo.fullName], stdin: Data(value.utf8)) { out.append($0) }
        guard code == 0 else { throw ReleaseError.command("gh secret set \(name)", code: code, tail: out.tail(3)) }
    }

    /// Starts the workflow; returns once GitHub lists the run.
    public func dispatch(_ repo: GitHubRepo, file: String = GitHubClient.workflowFile, ref: String, inputs: [String: String],
                         marker: String) async throws -> WorkflowRun {
        let started = Date()
        let answer = try await send("POST", "/repos/\(repo.fullName)/actions/workflows/\(file)/dispatches",
                                    body: ["ref": .string(ref), "inputs": .object(inputs.mapValues { .string($0) }), "return_run_details": true])
        if let id = answer["workflow_run_id"].int {
            // The run can take a moment to be readable.
            for _ in 0..<5 {
                if let run = try? await run(repo, id: id) { return run }
                try await Task.sleep(for: .seconds(2))
            }
            return try await run(repo, id: id)
        }
        // A server that doesn't name the run: look for its title. GitHub only
        // writes that once the run leaves the queue.
        for _ in 0..<40 {
            try await Task.sleep(for: .seconds(3))
            let r = try await send("GET", "/repos/\(repo.fullName)/actions/workflows/\(file)/runs?event=workflow_dispatch&per_page=10")
            if let run = r["workflow_runs"].array.first(where: { ($0["display_title"].string ?? "").contains(marker) }) {
                return Self.run(run)
            }
            if Date().timeIntervalSince(started) > 120 { break }
        }
        throw ReleaseError.precondition("GitHub accepted the run but did not list it. Check the Actions tab.")
    }

    public func run(_ repo: GitHubRepo, id: Int) async throws -> WorkflowRun {
        Self.run(try await send("GET", "/repos/\(repo.fullName)/actions/runs/\(id)"))
    }

    public func steps(_ repo: GitHubRepo, runID: Int) async throws -> (jobID: Int?, steps: [WorkflowStep]) {
        let r = try await send("GET", "/repos/\(repo.fullName)/actions/runs/\(runID)/jobs")
        guard let job = r["jobs"][0].isNull ? nil : r["jobs"][0] else { return (nil, []) }
        return (job["id"].int, job["steps"].array.map {
            WorkflowStep(name: $0["name"].string ?? "?", status: $0["status"].string ?? "?", conclusion: $0["conclusion"].string,
                         started: $0["started_at"].date, completed: $0["completed_at"].date)
        })
    }

    /// The last lines of a job's log, for when a step fails.
    public func logTail(_ repo: GitHubRepo, jobID: Int, lines: Int = 40) async -> [String] {
        guard let text = (try? await send("GET", "/repos/\(repo.fullName)/actions/jobs/\(jobID)/logs", accept: "application/vnd.github+json"))?.string
        else { return [] }
        return Array(text.split(separator: "\n").suffix(lines).map { line in
            // Drop the timestamp GitHub puts in front of every line.
            let s = String(line)
            if let r = s.range(of: #"^\d{4}-\d\d-\d\dT[\d:.]+Z "#, options: .regularExpression) { return String(s[r.upperBound...]) }
            return s
        })
    }

    /// Downloads a run's artifact zip and unpacks it; returns the folder.
    public func downloadArtifact(_ repo: GitHubRepo, runID: Int, name: String, into dir: URL) async throws -> URL {
        let list = try await send("GET", "/repos/\(repo.fullName)/actions/runs/\(runID)/artifacts")
        guard let artifact = list["artifacts"].array.first(where: { $0["name"].string == name }),
              let url = artifact["archive_download_url"].string else {
            throw ReleaseError.precondition("The run has no \(name) artifact.")
        }
        var req = URLRequest(url: URL(string: url)!)
        req.setValue("Bearer \(try await authToken())", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (file, response) = try await session.download(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ReleaseError.precondition("GitHub did not send the artifact.") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appendingPathComponent("\(name).zip")
        try? FileManager.default.removeItem(at: zip)
        try FileManager.default.moveItem(at: file, to: zip)
        _ = try await Shell.capture("/usr/bin/ditto", ["-x", "-k", zip.path, dir.path])
        return dir
    }

    public func cancel(_ repo: GitHubRepo, runID: Int) async {
        _ = try? await send("POST", "/repos/\(repo.fullName)/actions/runs/\(runID)/cancel")
    }

    static func run(_ j: JSONValue) -> WorkflowRun {
        WorkflowRun(id: j["id"].int ?? 0, status: j["status"].string ?? "?", conclusion: j["conclusion"].string,
                    htmlURL: j["html_url"].string ?? "", title: j["display_title"].string ?? "", commit: j["head_sha"].string)
    }
}

/// The cloud builds Release Desk can run on GitHub Actions.
public enum CloudTarget: String, Sendable, Codable {
    case ios, android, windows
    /// The Windows app as an MSIX to upload by hand, for a Partner Center account that isn't linked.
    case windowsMSIX

    public var isWindows: Bool { self == .windows || self == .windowsMSIX }

    public var workflowFile: String {
        switch self {
        case .ios: "release-desk-ios.yml"
        case .android: "release-desk-android.yml"
        case .windows: "release-desk-windows.yml"
        case .windowsMSIX: "release-desk-windows-msix.yml"
        }
    }

    /// The runner GitHub starts, in words.
    public var runner: String {
        switch self {
        case .ios: "macOS"
        case .android: "Linux"
        case .windows, .windowsMSIX: "Windows"
        }
    }

    public var secretNames: [String] {
        switch self {
        case .ios: ["ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_PRIVATE_KEY"]
        case .android: ["ANDROID_KEYSTORE_BASE64", "ANDROID_KEYSTORE_PASSWORD", "ANDROID_KEY_ALIAS", "ANDROID_KEY_PASSWORD"]
        case .windows: ["MS_TENANT_ID", "MS_SELLER_ID", "MS_CLIENT_ID", "MS_CLIENT_SECRET"]
        case .windowsMSIX: []
        }
    }

    /// The artifact the Android workflow leaves for Release Desk to upload to Play.
    public static let androidArtifact = "release-desk-aab"
    /// The artifact with the MSIX to upload by hand.
    public static let msixArtifact = "release-desk-msix"
    /// The artifacts with the file people can install from a GitHub release.
    public static let apkArtifact = "release-desk-apk"
    public static let windowsZipArtifact = "release-desk-zip"
    /// The Actions secret that carries the Dart define file to the MSIX workflow.
    public static let dartDefinesSecret = "RELEASE_DESK_DART_DEFINES"

    public func yaml(projectDir: String, recipe: IOSRecipe, teamID: String?, flutterVersion: String?, siblings: [SiblingRepo] = [],
                     directDownload: Bool = false) -> String {
        switch self {
        case .ios: CloudWorkflow.yaml(projectDir: projectDir, recipe: recipe, teamID: teamID, flutterVersion: flutterVersion)
        case .android: CloudWorkflow.androidYAML(projectDir: projectDir, flutterVersion: flutterVersion, siblings: siblings, directDownload: directDownload)
        case .windows: CloudWorkflow.windowsYAML(projectDir: projectDir, flutterVersion: flutterVersion)
        case .windowsMSIX: CloudWorkflow.windowsMSIXYAML(projectDir: projectDir, flutterVersion: flutterVersion, siblings: siblings)
        }
    }
}

/// The workflow Release Desk adds to a project: it builds the iOS app on a
/// GitHub macOS runner the same way the local pipeline does, and uploads it.
/// Release Desk then does the TestFlight steps through the API.
public enum CloudWorkflow {
    /// Builds a signed app bundle on a GitHub Linux runner and leaves it as an
    /// artifact; Release Desk downloads it and releases it on Play itself, so
    /// no Google credential goes to GitHub.
    public static func androidYAML(projectDir: String, flutterVersion: String?, siblings: [SiblingRepo] = [], directDownload: Bool = false) -> String {
        let flutter = flutterVersion.map { "          flutter-version: \($0)" } ?? "          channel: stable"
        let (checkout, projectDir) = checkout(projectDir: projectDir, siblings: siblings)
        let outputs = (projectDir == "." ? "" : projectDir + "/") + "build/app/outputs"
        let apkInput = !directDownload ? "" : """
              direct_download:
                description: Also build an APK for a GitHub release (true or false)
                required: false
                default: "false"

        """
        let apkSteps = !directDownload ? "" : """
              - name: Build APK
                if: inputs.direct_download == 'true'
                run: flutter build apk --release --build-name "${{ inputs.version }}" --build-number "${{ inputs.build }}"

              - name: Keep the APK
                if: inputs.direct_download == 'true'
                uses: actions/upload-artifact@v4
                with:
                  name: \(CloudTarget.apkArtifact)
                  path: \(outputs)/flutter-apk/app-release.apk
                  if-no-files-found: error
                  retention-days: 3


        """
        return """
        # Written by Release Desk. Builds the Android app bundle on a GitHub runner,
        # signed with your upload key, and keeps it as the release-desk-aab artifact.
        # Release Desk downloads it and releases it on Google Play.
        # Needs the repository secrets ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD,
        # ANDROID_KEY_ALIAS and ANDROID_KEY_PASSWORD.
        name: Release Desk Android
        run-name: Release Desk Android ${{ inputs.version }} (${{ inputs.build }}) ${{ inputs.release_desk_id }}

        on:
          workflow_dispatch:
            inputs:
              version:
                description: Version name
                required: true
              build:
                description: Version code
                required: true
        \(apkInput)      release_desk_id:
                description: Set by Release Desk to find this run
                required: false
                default: ""

        jobs:
          android:
            runs-on: ubuntu-latest
            timeout-minutes: 45
            defaults:
              run:
                working-directory: \(projectDir)
            steps:
        \(checkout)
              - name: Set up Java
                uses: actions/setup-java@v4
                with:
                  distribution: temurin
                  java-version: "17"

              - name: Set up Flutter
                uses: subosito/flutter-action@v2
                with:
        \(flutter)
                  cache: true

              - name: Upload key
                env:
                  KEYSTORE: ${{ secrets.ANDROID_KEYSTORE_BASE64 }}
                  STORE_PASSWORD: ${{ secrets.ANDROID_KEYSTORE_PASSWORD }}
                  KEY_ALIAS: ${{ secrets.ANDROID_KEY_ALIAS }}
                  KEY_PASSWORD: ${{ secrets.ANDROID_KEY_PASSWORD }}
                run: |
                  printf '%s' "$KEYSTORE" | base64 --decode > "$RUNNER_TEMP/upload.jks"
                  {
                    echo "storeFile=$RUNNER_TEMP/upload.jks"
                    echo "storePassword=$STORE_PASSWORD"
                    echo "keyAlias=$KEY_ALIAS"
                    echo "keyPassword=$KEY_PASSWORD"
                  } > android/key.properties

              - name: Build app bundle
                run: flutter build appbundle --release --build-name "${{ inputs.version }}" --build-number "${{ inputs.build }}"

              - name: Check signing
                run: keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab | head -6

              - name: Keep the bundle
                uses: actions/upload-artifact@v4
                with:
                  name: release-desk-aab
                  path: \(outputs)/bundle/release/app-release.aab
                  retention-days: 3

        \(apkSteps)      - name: Remove the key
                if: always()
                run: rm -f "$RUNNER_TEMP/upload.jks" android/key.properties

        """
    }

    /// Builds the Flutter Windows app as an MSIX with Microsoft's Store CLI
    /// and uploads it to a draft submission in Partner Center. Release Desk
    /// then writes the release notes and commits the submission.
    public static func windowsYAML(projectDir: String, flutterVersion: String?) -> String {
        let flutter = flutterVersion.map { "          flutter-version: \($0)" } ?? "          channel: stable"
        return """
        # Written by Release Desk. Builds the Windows app as an MSIX on a GitHub runner
        # and uploads it to a draft Microsoft Store submission; Release Desk then writes
        # What's new and sends the submission for certification.
        # Needs msix_config in pubspec.yaml (run `msstore init .` once and commit it), and
        # the repository secrets MS_TENANT_ID, MS_SELLER_ID, MS_CLIENT_ID and MS_CLIENT_SECRET.
        name: Release Desk Windows
        run-name: Release Desk Windows ${{ inputs.version }} (${{ inputs.build }}) ${{ inputs.release_desk_id }}

        on:
          workflow_dispatch:
            inputs:
              version:
                description: Version (x.y.z); the package gets x.y.z.0
                required: true
              build:
                description: Build number
                required: true
              rollout:
                description: Package rollout percentage, 0 for everyone
                required: false
                default: "0"
              upload:
                description: Upload to Partner Center (false for a rehearsal)
                required: false
                default: "true"
              release_desk_id:
                description: Set by Release Desk to find this run
                required: false
                default: ""

        jobs:
          windows:
            runs-on: windows-latest
            timeout-minutes: 60
            defaults:
              run:
                working-directory: \(projectDir)
            steps:
              - name: Check out
                uses: actions/checkout@v4

              - name: Set up Flutter
                uses: subosito/flutter-action@v2
                with:
        \(flutter)
                  cache: true

              - name: Set up the Microsoft Store CLI
                uses: microsoft/microsoft-store-apppublisher@v1.4

              - name: Sign in to Partner Center
                env:
                  TENANT: ${{ secrets.MS_TENANT_ID }}
                  SELLER: ${{ secrets.MS_SELLER_ID }}
                  CLIENT: ${{ secrets.MS_CLIENT_ID }}
                  SECRET: ${{ secrets.MS_CLIENT_SECRET }}
                run: msstore reconfigure --tenantId "$env:TENANT" --sellerId "$env:SELLER" --clientId "$env:CLIENT" --clientSecret "$env:SECRET"

              - name: Get packages
                run: flutter pub get

              - name: Build the MSIX
                run: msstore package . --version "${{ inputs.version }}.0" --output release-desk-msix

              - name: Upload to a draft submission
                if: inputs.upload != 'false'
                run: |
                  $publish = @("publish", ".", "-i", "release-desk-msix", "-v", "--noCommit")
                  if ([int]"${{ inputs.rollout }}" -gt 0) { $publish += @("--packageRolloutPercentage", "${{ inputs.rollout }}") }
                  msstore @publish

        """
    }

    /// The checkout steps, and the project's folder after them. `siblings` go
    /// next to the project, where its `path:` packages expect them.
    private static func checkout(projectDir: String, siblings: [SiblingRepo]) -> (steps: String, projectDir: String) {
        var steps = "      - name: Check out\n        uses: actions/checkout@v4\n"
        guard !siblings.isEmpty else { return (steps, projectDir) }
        // The runner's workspace stands in for the folder that holds all the repositories.
        let own = siblings.contains { $0.folder.split(separator: "/").first == "app" } ? "release-desk-app" : "app"
        steps += "        with:\n          path: \(own)\n"
        for s in siblings {
            steps += """

                  - name: Check out \(s.fullName)
                    uses: actions/checkout@v4
                    with:
                      repository: \(s.fullName)
                      path: "\(s.folder)"

            """
        }
        return (steps, projectDir == "." ? own : "\(own)/\(projectDir)")
    }

    /// Builds the Flutter Windows app as a Store MSIX and leaves it as an
    /// artifact. It needs no Partner Center credential: the person uploads it,
    /// and the Store signs it.
    /// `siblings` are checked out next to the project, where its `path:` packages expect them.
    public static func windowsMSIXYAML(projectDir: String, flutterVersion: String?, siblings: [SiblingRepo] = []) -> String {
        let flutter = flutterVersion.map { "          flutter-version: \($0)" } ?? "          channel: stable"
        let (checkout, projectDir) = checkout(projectDir: projectDir, siblings: siblings)
        return """
        # Written by Release Desk. Builds the Windows app as a Microsoft Store MSIX on a
        # GitHub runner and keeps it as the release-desk-msix artifact. Release Desk
        # downloads it, and you upload it in Partner Center. The Store signs it.
        # Needs the msix package and msix_config in pubspec.yaml. It uses no store
        # credential. When the app has a Dart define file, Release Desk puts it in the
        # repository secret \(CloudTarget.dartDefinesSecret) before each build.
        name: Release Desk Windows MSIX
        run-name: Release Desk Windows MSIX ${{ inputs.version }} (${{ inputs.build }}) ${{ inputs.release_desk_id }}

        on:
          workflow_dispatch:
            inputs:
              version:
                description: Version (x.y.z); the package gets x.y.z.0
                required: true
              build:
                description: Build number
                required: true
              dart_defines:
                description: Pass the Dart define file in \(CloudTarget.dartDefinesSecret) to flutter build (true or false)
                required: false
                default: "false"
              direct_download:
                description: Also zip the app for a GitHub release (true or false)
                required: false
                default: "false"
              release_desk_id:
                description: Set by Release Desk to find this run
                required: false
                default: ""

        permissions:
          contents: read

        jobs:
          windows:
            runs-on: windows-latest
            timeout-minutes: 60
            defaults:
              run:
                working-directory: \(projectDir)
            steps:
        \(checkout)
              - name: Set up Flutter
                uses: subosito/flutter-action@v2
                with:
        \(flutter)
                  cache: true

              - name: Get packages
                run: flutter pub get

              - name: Write the Dart define file
                if: inputs.dart_defines == 'true'
                env:
                  DART_DEFINES: ${{ secrets.\(CloudTarget.dartDefinesSecret) }}
                run: |
                  if (-not $env:DART_DEFINES) { Write-Output "::error::Missing GitHub secret: \(CloudTarget.dartDefinesSecret)"; exit 1 }
                  [IO.File]::WriteAllText("$env:RUNNER_TEMP/dart-defines.json", $env:DART_DEFINES)

              - name: Build the Windows app
                run: |
                  $defines = @()
                  if ("${{ inputs.dart_defines }}" -eq "true") { $defines += "--dart-define-from-file=$env:RUNNER_TEMP/dart-defines.json" }
                  flutter build windows --release --build-name "${{ inputs.version }}" --build-number "${{ inputs.build }}" @defines

              - name: Package the MSIX
                run: |
                  New-Item -ItemType Directory -Force release-desk-msix | Out-Null
                  dart run msix:create --store --build-windows false --version "${{ inputs.version }}.0" --output-path release-desk-msix --output-name release-desk

              - name: Keep the MSIX
                uses: actions/upload-artifact@v4
                with:
                  name: release-desk-msix
                  path: \(projectDir == "." ? "" : projectDir + "/")release-desk-msix/release-desk.msix
                  if-no-files-found: error
                  retention-days: 3

              - name: Zip the app
                if: inputs.direct_download == 'true'
                run: |
                  # Windows PCs without the Visual C++ runtime need its DLLs next to the app.
                  $vs = & "${env:ProgramFiles(x86)}/Microsoft Visual Studio/Installer/vswhere.exe" -latest -products * -property installationPath
                  $crt = Get-ChildItem "$vs/VC/Redist/MSVC/*/x64/Microsoft.VC*.CRT" -Directory | Select-Object -Last 1
                  if ($crt) { Copy-Item "$($crt.FullName)/*.dll" build/windows/x64/runner/Release } else { Write-Output "::warning::No Visual C++ runtime found to put in the zip" }
                  Compress-Archive -Path build/windows/x64/runner/Release/* -DestinationPath release-desk-msix/release-desk.zip

              - name: Keep the zip
                if: inputs.direct_download == 'true'
                uses: actions/upload-artifact@v4
                with:
                  name: \(CloudTarget.windowsZipArtifact)
                  path: \(projectDir == "." ? "" : projectDir + "/")release-desk-msix/release-desk.zip
                  if-no-files-found: error
                  retention-days: 3

        """
    }

    /// What the Android or MSIX workflow on GitHub lacks for this build, or nil. It may
    /// be one an earlier Release Desk wrote, or older than a new `path:` package.
    public static func problem(_ yaml: String, siblings: [SiblingRepo], dartDefines: Bool = false, directDownload: Bool = false) -> String? {
        if let s = siblings.first(where: { !yaml.contains("repository: \($0.fullName)") }) {
            return "The workflow on GitHub doesn't check out \(s.fullName), which the project takes a package from."
        }
        if dartDefines && !yaml.contains("dart_defines:") { return "The workflow on GitHub doesn't pass the Dart define file." }
        if directDownload && !yaml.contains("direct_download:") { return "The workflow on GitHub doesn't build the file for a GitHub release." }
        return nil
    }

    public static func yaml(projectDir: String, recipe: IOSRecipe, teamID: String?, flutterVersion: String?) -> String {
        let flutter = flutterVersion.map { "          flutter-version: \($0)" } ?? "          channel: stable"
        return """
        # Written by Release Desk. Builds the iOS app on a GitHub macOS runner,
        # signs it with Apple's cloud signing and uploads it to App Store Connect.
        # Release Desk starts it and then does the TestFlight steps itself.
        # Needs the repository secrets ASC_KEY_ID, ASC_ISSUER_ID and ASC_PRIVATE_KEY.
        name: Release Desk iOS
        run-name: Release Desk iOS ${{ inputs.version }} (${{ inputs.build }}) ${{ inputs.release_desk_id }}

        on:
          workflow_dispatch:
            inputs:
              version:
                description: Version (CFBundleShortVersionString)
                required: true
              build:
                description: Build number (CFBundleVersion)
                required: true
              upload:
                description: Upload to App Store Connect (false builds and signs only)
                type: boolean
                default: true
              release_desk_id:
                description: Set by Release Desk to find this run
                required: false
                default: ""

        jobs:
          ios:
            runs-on: macos-latest
            timeout-minutes: 75
            defaults:
              run:
                working-directory: \(projectDir)
            env:
              ASC_KEY_ID: ${{ secrets.ASC_KEY_ID }}
              ASC_ISSUER_ID: ${{ secrets.ASC_ISSUER_ID }}
            steps:
              - name: Check out
                uses: actions/checkout@v4

              - name: Pick the newest Xcode
                run: |
                  XC=$(ls -d /Applications/Xcode_*.app | sort -V | tail -1)
                  sudo xcode-select -s "$XC"
                  xcodebuild -version

              - name: Set up Flutter
                uses: subosito/flutter-action@v2
                with:
        \(flutter)
                  cache: true

              - name: API key
                env:
                  ASC_PRIVATE_KEY: ${{ secrets.ASC_PRIVATE_KEY }}
                run: |
                  mkdir -p "$RUNNER_TEMP/keys"
                  printf '%s' "$ASC_PRIVATE_KEY" > "$RUNNER_TEMP/keys/AuthKey_$ASC_KEY_ID.p8"

              - name: Archive
                run: flutter build ipa --release --no-codesign --build-name "${{ inputs.version }}" --build-number "${{ inputs.build }}"

              - name: Pre-sign
                run: |
                  APP=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app
                  for f in "$APP"/Frameworks/*.framework "$APP"/Frameworks/*.dylib; do
                    [ -e "$f" ] && codesign -f -s - "$f"
                  done
                  # Each extension keeps its own entitlements (a widget's App Group): export signs with them.
                  xcodebuild -project ios/Runner.xcodeproj -alltargets -configuration Release -showBuildSettings -json > "$RUNNER_TEMP/settings.json"
                  for f in "$APP"/PlugIns/*.appex; do
                    [ -e "$f" ] || continue
                    ENT=$(python3 -c 'import json, os, sys; ts = json.load(open(sys.argv[1])); print(next((os.path.join(t["buildSettings"]["SRCROOT"], t["buildSettings"]["CODE_SIGN_ENTITLEMENTS"]) for t in ts if t["buildSettings"].get("FULL_PRODUCT_NAME") == sys.argv[2] and t["buildSettings"].get("CODE_SIGN_ENTITLEMENTS")), ""))' "$RUNNER_TEMP/settings.json" "$(basename "$f")")
                    if [ -n "$ENT" ]; then
                      codesign -f -s - --entitlements "$ENT" "$f"
                    else
                      echo "::warning::$(basename "$f") has no entitlements file; signed without entitlements"
                      codesign -f -s - "$f"
                    fi
                  done
                  if [ -f "\(recipe.entitlements)" ]; then
                    codesign -f -s - --entitlements "\(recipe.entitlements)" "$APP"
                  else
                    codesign -f -s - "$APP"
                  fi

              - name: Export and sign
                run: |
                  OPTS="\(recipe.exportOptions)"
                  if [ ! -f "$OPTS" ]; then
                    OPTS="$RUNNER_TEMP/ExportOptions.plist"
                    /usr/libexec/PlistBuddy -c "Add :method string app-store-connect" -c "Add :destination string export" \\
                      -c "Add :signingStyle string automatic" -c "Add :teamID string \(teamID ?? "")" "$OPTS"
                  fi
                  xcodebuild -exportArchive -archivePath build/ios/archive/Runner.xcarchive -exportPath build/ios/release-desk \\
                    -exportOptionsPlist "$OPTS" -allowProvisioningUpdates \\
                    -authenticationKeyPath "$RUNNER_TEMP/keys/AuthKey_$ASC_KEY_ID.p8" \\
                    -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
                  ls -la build/ios/release-desk

              - name: Upload
                if: ${{ inputs.upload }}
                run: |
                  xcrun altool --upload-app -f build/ios/release-desk/*.ipa -t ios \\
                    --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" \\
                    --p8-file-path "$RUNNER_TEMP/keys/AuthKey_$ASC_KEY_ID.p8"

              - name: Remove the key
                if: always()
                run: rm -rf "$RUNNER_TEMP/keys"

        """
    }
}
