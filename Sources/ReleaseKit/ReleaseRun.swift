import Foundation
import Observation

public enum StepID: String, CaseIterable, Sendable, Codable {
    case prepare, archive, sign, export, upload, processing, notes, storeNotes, groups, review, live
    case bundle, checkSigning, playRelease, agcRelease
    case cloudBuild, msSubmit, githubRelease

    public static func steps(for platform: Platform, cloud: Bool = false) -> [StepID] {
        switch platform {
        case .ios where cloud: [.prepare, .cloudBuild, .processing, .notes, .storeNotes, .groups, .review, .live]
        case .ios: [.prepare, .archive, .sign, .export, .upload, .githubRelease, .processing, .notes, .storeNotes, .groups, .review, .live]
        case .macos: [.prepare, .archive, .export, .upload, .githubRelease, .processing, .notes, .storeNotes, .groups, .review, .live]
        case .android where cloud: [.prepare, .cloudBuild, .playRelease, .agcRelease, .githubRelease]
        case .android: [.prepare, .bundle, .checkSigning, .playRelease, .agcRelease, .githubRelease]
        case .windows: [.prepare, .cloudBuild, .msSubmit, .githubRelease]
        }
    }

    public var title: String {
        switch self {
        case .prepare: "Prepare"
        case .archive: "Archive"
        case .sign: "Pre-sign"
        case .export: "Export & sign"
        case .upload: "Upload"
        case .processing: "Apple processing"
        case .notes: "What to Test"
        case .storeNotes: "App Store What's New"
        case .groups: "TestFlight groups"
        case .review: "Beta review"
        case .live: "Live for testers"
        case .bundle: "Build app bundle"
        case .checkSigning: "Check signing"
        case .playRelease: "Google Play"
        case .agcRelease: "AppGallery"
        case .cloudBuild: "Build on GitHub"
        case .msSubmit: "Microsoft Store"
        case .githubRelease: "GitHub release"
        }
    }

    public var symbol: String {
        switch self {
        case .prepare: "checklist"
        case .archive: "shippingbox"
        case .sign: "signature"
        case .export: "seal"
        case .upload: "icloud.and.arrow.up"
        case .processing: "gearshape.2"
        case .notes: "text.bubble"
        case .storeNotes: "app.badge"
        case .groups: "person.3"
        case .review: "checkmark.shield"
        case .live: "airplane.departure"
        case .bundle: "shippingbox"
        case .checkSigning: "signature"
        case .playRelease: "arrow.up.forward.app"
        case .agcRelease: "bag"
        case .cloudBuild: "cloud"
        case .msSubmit: "storefront"
        case .githubRelease: "shippingbox.and.arrow.backward"
        }
    }
}

public enum StepState: Sendable, Equatable {
    case pending, running, done
    case warning(String), skipped(String), failed(String)

    public var isFinished: Bool {
        switch self { case .pending, .running: false; default: true }
    }
}

public struct RunStep: Identifiable, Sendable {
    public let id: StepID
    public var state: StepState = .pending
    public var started: Date?
    public var finished: Date?
    public var detail: String?
}

public struct LogLine: Identifiable, Sendable, Hashable {
    public enum Kind: Sendable { case output, info, success, warning, error }
    public let id: Int
    public let step: StepID
    public let time: Date
    public let kind: Kind
    public let text: String
}

public enum Platform: String, Codable, Sendable {
    case ios, android, windows
    /// A Mac App Store build (App Store Connect platform MAC_OS).
    case macos

    public var title: String {
        switch self {
        case .ios: "iOS"
        case .android: "Android"
        case .windows: "Windows"
        case .macos: "macOS"
        }
    }

    /// Goes through App Store Connect and TestFlight.
    public var isApple: Bool { self == .ios || self == .macos }
    /// The platform name App Store Connect uses.
    public var ascName: String { self == .macos ? "MAC_OS" : "IOS" }
}

/// Where a Windows release goes in the Microsoft Store.
public struct MSTarget: Sendable, Hashable {
    /// The Store ID, like 9NBLGGH4R315.
    public var appID: String
    /// Package rollout percentage; 0 for everyone at once.
    public var rollout: Int

    public init(appID: String, rollout: Int) {
        self.appID = appID
        self.rollout = rollout
    }
}

/// Where an Android release goes on AppGallery.
public struct AGCTarget: Sendable, Hashable {
    public var appID: String
    public var release: AGCRelease

    public init(appID: String, release: AGCRelease) {
        self.appID = appID
        self.release = release
    }
}

/// Where an Android release goes on Play.
public struct PlayTarget: Sendable, Hashable {
    public var track: String
    /// completed, inProgress (staged rollout), draft or halted.
    public var status: String
    public var userFraction: Double?

    public init(track: String, status: String, userFraction: Double?) {
        self.track = track
        self.status = status
        self.userFraction = userFraction
    }
}

/// A build made on a GitHub runner instead of this Mac.
public struct CloudBuild: Sendable, Hashable {
    public var repo: GitHubRepo
    public var target: CloudTarget
    public init(repo: GitHubRepo, target: CloudTarget = .ios) {
        self.repo = repo
        self.target = target
    }
}

/// Everything one release run needs, decided before it starts.
public struct ReleasePlan: Sendable {
    public var platform: Platform = .ios
    public var cloud: CloudBuild?
    public var play: PlayTarget?
    /// Android: also (or only) to Huawei AppGallery.
    public var appGallery: AGCTarget?
    /// Windows: the Microsoft Store app.
    public var microsoft: MSTarget?
    /// Windows, when Partner Center isn't linked: the app's identity. The run
    /// ends with an MSIX to upload by hand.
    public var unlinked: UnlinkedStoreApp?
    /// Also add the build to its version's GitHub release, in this repository.
    public var githubRelease: GitHubRepo?
    /// Only add the build to the GitHub release: no store is asked or changed.
    public var githubOnly = false
    /// The file it adds there; nil when this kind of build has none to add.
    public var releaseFile: ReleaseFile? { githubRelease == nil ? nil : ReleaseFile.of(platform, cloud: cloud?.target) }
    /// Resume: skip the steps before this one (iOS: only `.processing`).
    public var startAt: StepID?
    public var app: ASCApp
    public var projectRoot: URL
    public var version: String
    public var build: Int
    public var recipe: IOSRecipe
    public var teamID: String?
    public var groups: [ASCBetaGroup]
    public var whatsNew: [String: String]
    /// What's New for the App Store version of this release, by locale.
    public var appStoreNotes: [String: String] = [:]
    public var submitForReview: Bool
    /// Stops after export: everything local, nothing sent to Apple.
    public var rehearsal: Bool
    /// After a run that went well, delete the build folders of earlier
    /// versions and cloud bundles already sent to the stores.
    public var cleanUp = false

    public init(app: ASCApp, projectRoot: URL, version: String, build: Int, recipe: IOSRecipe, teamID: String?,
                groups: [ASCBetaGroup], whatsNew: [String: String], submitForReview: Bool, rehearsal: Bool) {
        self.app = app
        self.projectRoot = projectRoot
        self.version = version
        self.build = build
        self.recipe = recipe
        self.teamID = teamID
        self.groups = groups
        self.whatsNew = whatsNew
        self.submitForReview = submitForReview
        self.rehearsal = rehearsal
    }
}

/// One iOS release: archive → sign → export → upload → TestFlight. The UI
/// watches it; the steps run in order and stop at the first failure.
@MainActor @Observable
public final class ReleaseRun: Identifiable {
    public enum Phase: Sendable, Equatable { case ready, running, succeeded, failed, cancelled }

    public let id = UUID()
    public let plan: ReleasePlan
    public private(set) var steps: [RunStep]
    public private(set) var lines: [LogLine] = []
    public private(set) var phase: Phase = .ready
    public private(set) var started: Date?
    public private(set) var finished: Date?
    public private(set) var failure: String?
    public private(set) var buildID: String?
    /// The .ipa or .aab this run built.
    public private(set) var ipa: URL?
    public private(set) var playVersionCode: String?
    /// The GitHub Actions run of a cloud build.
    public private(set) var cloudRunURL: URL?
    private var cloudRun: WorkflowRun?
    /// The version's GitHub release, once this run has added its file.
    public private(set) var githubReleaseURL: URL?
    public private(set) var current: StepID?
    public let logFile: URL

    @ObservationIgnored public var onFinish: ((ReleaseRun) -> Void)?
    @ObservationIgnored private let apple: ASCClient?
    @ObservationIgnored private let play: PlayClient?
    @ObservationIgnored private let appGallery: AppGalleryClient?
    @ObservationIgnored private let microsoft: MicrosoftStoreClient?
    @ObservationIgnored private let github: GitHubClient?
    private var client: ASCClient { apple! }
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let sink: LogSink
    @ObservationIgnored private var nextLineID = 0
    /// Folders that runs still in progress use; cleanup leaves them alone.
    private static var inUse: Set<String> = []
    @ObservationIgnored private var claimed: Set<String> = []

    public init(plan: ReleasePlan, apple: ASCClient? = nil, play: PlayClient? = nil, appGallery: AppGalleryClient? = nil,
                microsoft: MicrosoftStoreClient? = nil, github: GitHubClient? = nil) {
        self.plan = plan
        self.apple = apple
        self.play = play
        self.appGallery = appGallery
        self.microsoft = microsoft
        self.github = github
        // An Apple IPA has to be exported for its file; everything else only makes the file people install.
        let storeSteps: Set<StepID> = [.upload, .processing, .notes, .storeNotes, .groups, .review, .live, .bundle, .checkSigning, .playRelease, .agcRelease, .msSubmit]
        steps = StepID.steps(for: plan.platform, cloud: plan.cloud != nil)
            .filter { !plan.githubOnly || (!storeSteps.contains($0) && !($0 == .export && plan.platform == .macos)) }
            .filter { ($0 != .playRelease || plan.play != nil) && ($0 != .agcRelease || plan.appGallery != nil) && ($0 != .msSubmit || plan.unlinked == nil)
                && ($0 != .githubRelease || plan.releaseFile != nil) }
            .map { RunStep(id: $0) }
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let safe = plan.app.name.replacingOccurrences(of: "/", with: "-")
        // Several platforms' builds for a GitHub release start in the same second.
        let kind = plan.githubOnly ? "\(plan.platform.title) for GitHub " : ""
        logFile = WorkspaceStore.logs.appendingPathComponent("\(safe) \(plan.version) (\(plan.build)) \(kind)\(stamp).log")
        sink = LogSink(file: logFile)
        sink.deliver = { [weak self] batch in
            MainActor.assumeIsolated { self?.receive(batch) }
        }
    }

    public var elapsed: TimeInterval {
        guard let started else { return 0 }
        return (finished ?? Date()).timeIntervalSince(started)
    }

    public var progress: Double {
        let done = steps.filter { $0.state.isFinished }.count
        return Double(done) / Double(steps.count)
    }

    /// The build reached App Store Connect in this run.
    public var uploadedToApple: Bool { plan.platform.isApple && steps.contains { $0.id == .upload && $0.state == .done } }

    public func start() {
        guard phase == .ready else { return }
        phase = .running
        started = Date()
        task = Task { await self.execute() }
    }

    public func cancel() {
        // One that still waits for its turn just ends.
        if phase == .ready { return finish(.cancelled) }
        guard phase == .running else { return }
        task?.cancel()
    }

    // MARK: - Log

    private func receive(_ batch: [(StepID, LogLine.Kind, String, Date)]) {
        for (step, kind, text, time) in batch {
            lines.append(LogLine(id: nextLineID, step: step, time: time, kind: kind, text: text))
            nextLineID += 1
        }
        if lines.count > 25_000 { lines.removeFirst(lines.count - 20_000) }
    }

    private func log(_ text: String, _ kind: LogLine.Kind = .info) {
        sink.add(current ?? .prepare, kind, text)
    }

    private func outputHandler(_ step: StepID) -> @Sendable (String) -> Void {
        let sink = sink
        return { line in
            let lower = line.lowercased()
            let kind: LogLine.Kind = lower.contains("error:") || lower.hasPrefix("error") ? .error
                : (lower.contains("warning:") ? .warning : .output)
            sink.add(step, kind, line)
        }
    }

    private func set(_ id: StepID, _ state: StepState, detail: String? = nil) {
        guard let i = steps.firstIndex(where: { $0.id == id }) else { return }
        if state == .running {
            steps[i].started = Date()
            current = id
        }
        if state.isFinished { steps[i].finished = Date() }
        steps[i].state = state
        if let detail { steps[i].detail = detail }
    }

    private func detail(_ id: StepID, _ text: String) {
        if let i = steps.firstIndex(where: { $0.id == id }) { steps[i].detail = text }
    }

    // MARK: - Steps

    private func execute() async {
        let fm = FileManager.default
        let keyDir = fm.temporaryDirectory.appendingPathComponent("ReleaseDesk-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: keyDir) }
        var ctx = Context(keyDir: keyDir)
        log("Release \(plan.app.name) \(plan.version) (\(plan.build)) from \(plan.projectRoot.path)")
        if plan.rehearsal { log("Rehearsal: stops after export, nothing is uploaded.", .warning) }

        let order: [(StepID, (inout Context) async throws -> StepState)] = plan.cloud?.target.isWindows == true ? [
            (.prepare, prepareCloud), (.cloudBuild, cloudBuild), (.msSubmit, submitToMicrosoft), (.githubRelease, addToGitHubRelease),
        ] : plan.cloud?.target == .android ? [
            (.prepare, prepareCloud), (.cloudBuild, cloudBuild), (.playRelease, releaseToPlay), (.agcRelease, releaseToAppGallery),
            (.githubRelease, addToGitHubRelease),
        ] : plan.cloud != nil ? [
            (.prepare, prepareCloud), (.cloudBuild, cloudBuild), (.processing, waitForProcessing), (.notes, writeNotes),
            (.storeNotes, writeStoreNotes), (.groups, addToGroups), (.review, submitReview), (.live, waitUntilLive),
        ] : plan.platform.isApple ? [
            (.prepare, prepare), (.archive, archive), (.sign, preSign), (.export, export),
            (.upload, upload), (.githubRelease, addToGitHubRelease), (.processing, waitForProcessing), (.notes, writeNotes),
            (.storeNotes, writeStoreNotes), (.groups, addToGroups), (.review, submitReview), (.live, waitUntilLive),
        ] : [
            (.prepare, prepareAndroid), (.bundle, buildBundle), (.checkSigning, checkSigning), (.playRelease, releaseToPlay),
            (.agcRelease, releaseToAppGallery), (.githubRelease, addToGitHubRelease),
        ]
        let remote: Set<StepID> = [.upload, .processing, .notes, .storeNotes, .groups, .review, .live, .playRelease, .agcRelease, .msSubmit, .githubRelease]
        var resuming = plan.startAt != nil
        for (id, body) in order where steps.contains(where: { $0.id == id }) {
            if Task.isCancelled { break }
            if resuming, id != plan.startAt {
                set(id, .skipped("Done in the earlier run"))
                continue
            }
            resuming = false
            if plan.rehearsal, remote.contains(id) {
                set(id, .skipped("Rehearsal"))
                continue
            }
            set(id, .running)
            log("▸ \(id.title)")
            do {
                let result = try await body(&ctx)
                set(id, result)
                if case .warning(let w) = result { log(w, .warning) }
                if case .skipped(let s) = result { log("Skipped: \(s)") }
            } catch {
                let cancelled = Task.isCancelled || (error as? ReleaseError).map { if case .cancelled = $0 { true } else { false } } ?? false
                let message = cancelled ? "Cancelled" : error.localizedDescription
                set(id, .failed(message))
                log(message, .error)
                failure = cancelled ? nil : "\(id.title): \(message)"
                finish(cancelled ? .cancelled : .failed)
                return
            }
        }
        if Task.isCancelled {
            if let c = current, steps.contains(where: { $0.id == c && !$0.state.isFinished }) { set(c, .failed("Cancelled")) }
            finish(.cancelled)
        } else {
            if plan.cleanUp { cleanUp() }
            log(plan.githubOnly ? "\(plan.app.name) \(plan.version) (\(plan.build)) is in the GitHub release." : plan.unlinked != nil ? "The MSIX is ready at \(ipa?.path ?? "?"). Upload it in Partner Center." : plan.rehearsal ? "Rehearsal finished. The \(plan.platform == .ios ? "IPA" : plan.platform == .macos ? "PKG" : "bundle") is ready at \(ipa?.path ?? "?")." : "Shipped \(plan.app.name) \(plan.version) (\(plan.build)).", .success)
            finish(.succeeded)
        }
    }

    private func finish(_ p: Phase) {
        Self.inUse.subtract(claimed)
        claimed = []
        phase = p
        finished = Date()
        current = nil
        sink.flushNow()
        onFinish?(self)
    }

    private func claim(_ dir: URL) {
        let path = dir.standardizedFileURL.path
        claimed.insert(path)
        Self.inUse.insert(path)
    }

    /// Deletes the build folders of earlier versions of this platform and
    /// cloud bundles. A rehearsal keeps its own output; a real release keeps
    /// only its own version folder (a cloud bundle is in the store by now).
    private func cleanUp() {
        var busy = Self.inUse.subtracting(claimed)
        if plan.rehearsal { busy.formUnion(claimed) }
        var targets = BuildCleanup.cloudBundles(busy: busy)
        if plan.githubOnly {
            // The folders of earlier versions belong to store builds.
        } else if plan.platform.isApple, plan.cloud == nil {
            targets += BuildCleanup.oldBuilds(in: root, platform: plan.platform == .macos ? "macos" : "ios",
                                              keep: "\(plan.version)-\(plan.build)", busy: busy)
        } else if plan.unlinked != nil {
            targets += BuildCleanup.oldBuilds(in: root, platform: "windows", keep: "\(plan.version)-\(plan.build)", busy: busy)
        }
        guard !targets.isEmpty else { return }
        let result = BuildCleanup.remove(targets)
        if let ipa, !FileManager.default.fileExists(atPath: ipa.path) { self.ipa = nil }
        if !result.removed.isEmpty {
            let names = result.removed.map(\.lastPathComponent).joined(separator: ", ")
            log("Cleaned up \(names) · freed \(ByteCountFormatter.string(fromByteCount: result.bytes, countStyle: .file))", .success)
        }
        for url in result.failed { log("Could not delete \(url.path)", .warning) }
    }

    struct Context {
        let keyDir: URL
        var keyFile: URL?
        var exportOptions: URL?
        var archive: URL?
        var workDir: URL?
    }

    private var root: URL { plan.projectRoot }

    private func prepare(_ ctx: inout Context) async throws -> StepState {
        let project = try FlutterProject.inspect(root, recipe: plan.recipe)
        log("Flutter project \(project.name), pubspec \(project.version)+\(project.buildNumber), bundle \(project.iosBundleID ?? "?")")
        if plan.platform == .macos {
            guard let bundle = project.macosBundleID else {
                throw ReleaseError.precondition("This project has no macOS app (macos/Runner/Configs/AppInfo.xcconfig). Run `flutter create --platforms=macos .` first.")
            }
            if bundle != plan.app.bundleID, !plan.githubOnly {
                throw ReleaseError.precondition("The project builds \(bundle) on macOS, but the store app is \(plan.app.bundleID).")
            }
            let ent = (try? String(contentsOf: root.appendingPathComponent("macos/Runner/Release.entitlements"), encoding: .utf8)) ?? ""
            guard plan.githubOnly || ent.contains("com.apple.security.app-sandbox") else {
                throw ReleaseError.precondition("macos/Runner/Release.entitlements has no com.apple.security.app-sandbox. The Mac App Store rejects apps that are not sandboxed; add it set to true.")
            }
        } else if let bundle = project.iosBundleID, bundle != plan.app.bundleID, !plan.githubOnly {
            throw ReleaseError.precondition("The project builds \(bundle), but the store app is \(plan.app.bundleID).")
        }
        let flutter = try await Shell.capture("flutter", ["--version", "--machine"], cwd: root)
        if let start = flutter.firstIndex(of: "{"),
           let json = try? JSONDecoder().decode(JSONValue.self, from: Data(flutter[start...].utf8)) {
            log("Flutter \(json["frameworkVersion"].string ?? "?"), Dart \(json["dartSdkVersion"].string ?? "?")")
        }
        try logDartDefines()
        let xcode = try await Shell.capture("/usr/bin/xcrun", ["xcodebuild", "-version"])
        log(xcode.replacingOccurrences(of: "\n", with: ", "))

        if !plan.githubOnly {
            detail(.prepare, "Checking App Store Connect")
            let existing = try await client.builds(appID: plan.app.id, limit: 5, number: "\(plan.build)", version: plan.version, platform: plan.platform.ascName)
            if !existing.isEmpty {
                throw ReleaseError.precondition("Build \(plan.version) (\(plan.build)) is already on App Store Connect. Pick a higher build number.")
            }
        }

        if plan.githubOnly {
            log("pubspec.yaml stays as it is; the version goes to flutter as --build-name and --build-number.")
        } else if plan.rehearsal {
            log("Rehearsal leaves pubspec.yaml as it is; the build number goes to flutter as --build-number.")
        } else if plan.recipe.writeBuildNumber, project.version != plan.version || project.buildNumber != plan.build {
            try project.writeVersion(plan.version, build: plan.build)
            log("pubspec.yaml → version: \(plan.version)+\(plan.build)", .success)
        }

        let work = root.appendingPathComponent("build/\(plan.platform == .macos ? "macos" : "ios")/release-desk/\(plan.version)-\(plan.build)\(plan.githubOnly ? "-github" : "")", isDirectory: true)
        try await checkGitHubRelease()
        try? FileManager.default.removeItem(at: work)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        claim(work)
        ctx.workDir = work

        let key = client.key
        ctx.keyFile = try key.materialize(in: ctx.keyDir)

        let options = root.appendingPathComponent(plan.platform == .macos ? "macos/ExportOptions.plist" : plan.recipe.exportOptions)
        if FileManager.default.fileExists(atPath: options.path) {
            ctx.exportOptions = options
            log("Export options: \(options.lastPathComponent)")
        } else {
            var dict: [String: Any] = ["method": "app-store-connect", "destination": "export", "signingStyle": "automatic",
                                       "uploadSymbols": true, "manageAppVersionAndBuildNumber": false]
            if let team = plan.teamID { dict["teamID"] = team }
            let generated = work.appendingPathComponent("ExportOptions.plist")
            try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0).write(to: generated)
            ctx.exportOptions = generated
            log("No ExportOptions.plist for this platform in the project; using a generated one (app-store-connect, automatic signing).")
        }
        return .done
    }

    /// macOS: flutter build (makes the Xcode config), xcodebuild archive, signed later at export.
    private func archiveMac(_ ctx: inout Context) async throws -> StepState {
        let key = client.key
        detail(.archive, "flutter build macos")
        let args = ["build", "macos", "--release", "--build-name", plan.version, "--build-number", "\(plan.build)"] + (try plan.recipe.dartDefineArgs(in: root))
        log("$ flutter \(args.joined(separator: " "))")
        let code = try await Shell.run("flutter", args, cwd: root, onLine: outputHandler(.archive))
        try checkCancelled()
        guard code == 0 else { throw ReleaseError.command("flutter build macos", code: code, tail: "") }
        let archive = ctx.workDir!.appendingPathComponent("Runner.xcarchive")
        var xargs = ["xcodebuild", "archive", "-workspace", "macos/Runner.xcworkspace", "-scheme", "Runner", "-configuration", "Release",
                     "-archivePath", archive.path, "-allowProvisioningUpdates", "-authenticationKeyPath", ctx.keyFile!.path,
                     "-authenticationKeyID", key.keyID, "-authenticationKeyIssuerID", key.issuerID]
        if let team = plan.teamID { xargs.append("DEVELOPMENT_TEAM=\(team)") }
        detail(.archive, "xcodebuild archive")
        log("$ xcodebuild archive -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release …")
        let acode = try await Shell.run("/usr/bin/xcrun", xargs, cwd: root, onLine: outputHandler(.archive))
        try checkCancelled()
        guard acode == 0 else { throw ReleaseError.command("xcodebuild archive", code: acode, tail: "") }
        let apps = archive.appendingPathComponent("Products/Applications")
        guard let app = (try? FileManager.default.contentsOfDirectory(at: apps, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == "app" }),
              let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ReleaseError.precondition("No .app in the archive at \(archive.path)")
        }
        let v = plist["CFBundleShortVersionString"] as? String ?? "?"
        let b = plist["CFBundleVersion"] as? String ?? "?"
        guard v == plan.version, b == "\(plan.build)" else {
            throw ReleaseError.precondition("The archive is \(v) (\(b)), expected \(plan.version) (\(plan.build)).")
        }
        if plist["LSApplicationCategoryType"] == nil, !plan.githubOnly {
            log("Info.plist has no LSApplicationCategoryType; App Store Connect will refuse the upload without an app category.", .warning)
        }
        ctx.archive = archive
        log("Archive \(v) (\(b)) ready", .success)
        return .done
    }

    private func archive(_ ctx: inout Context) async throws -> StepState {
        if plan.platform == .macos { return try await archiveMac(&ctx) }
        detail(.archive, "flutter build ipa")
        let args = ["build", "ipa", "--release", "--no-codesign", "--build-name", plan.version, "--build-number", "\(plan.build)"] + (try plan.recipe.dartDefineArgs(in: root))
        log("$ flutter \(args.joined(separator: " "))")
        let code = try await Shell.run("flutter", args, cwd: root, onLine: outputHandler(.archive))
        try checkCancelled()
        guard code == 0 else { throw ReleaseError.command("flutter build ipa", code: code, tail: "") }
        let archive = root.appendingPathComponent("build/ios/archive/Runner.xcarchive")
        let info = archive.appendingPathComponent("Products/Applications/Runner.app/Info.plist")
        guard let data = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ReleaseError.precondition("No archive at \(archive.path)")
        }
        let v = plist["CFBundleShortVersionString"] as? String ?? "?"
        let b = plist["CFBundleVersion"] as? String ?? "?"
        guard v == plan.version, b == "\(plan.build)" else {
            throw ReleaseError.precondition("The archive is \(v) (\(b)), expected \(plan.version) (\(plan.build)).")
        }
        ctx.archive = archive
        log("Archive \(v) (\(b)) ready", .success)
        return .done
    }

    private func preSign(_ ctx: inout Context) async throws -> StepState {
        guard plan.recipe.cloudSigning else { return .skipped("Signed during archive") }
        let app = ctx.archive!.appendingPathComponent("Products/Applications/Runner.app")
        let fm = FileManager.default
        var nested: [URL] = []
        for (dir, exts) in [("Frameworks", ["framework", "dylib"]), ("PlugIns", ["appex"])] {
            let folder = app.appendingPathComponent(dir)
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where exts.contains(item.pathExtension) {
                nested.append(item)
            }
        }
        // Each extension keeps its own entitlements (a widget's App Group); export
        // signs with whatever this pre-sign carries.
        var extensionEntitlements: [String: URL] = [:]
        if nested.contains(where: { $0.pathExtension == "appex" }) {
            do {
                extensionEntitlements = try await ExtensionEntitlements.load(projectRoot: root)
            } catch {
                log("Could not read the extensions' entitlements from the Xcode project: \(error.localizedDescription)", .warning)
            }
        }
        var extensions = 0
        for (i, item) in nested.enumerated() {
            detail(.sign, "\(i + 1)/\(nested.count + 1) \(item.lastPathComponent)")
            var itemArgs = ["-f", "-s", "-"]
            if item.pathExtension == "appex" {
                extensions += 1
                if let ent = extensionEntitlements[item.lastPathComponent], fm.fileExists(atPath: ent.path) {
                    itemArgs += ["--entitlements", ent.path]
                    log("\(item.lastPathComponent) signed with \(ent.path.replacingOccurrences(of: root.path + "/", with: ""))")
                } else {
                    log("\(item.lastPathComponent) has no entitlements file; signed without entitlements", .warning)
                }
            }
            _ = try await Shell.capture("/usr/bin/codesign", itemArgs + [item.path])
            try checkCancelled()
        }
        var args = ["-f", "-s", "-"]
        let ent = root.appendingPathComponent(plan.recipe.entitlements)
        if fm.fileExists(atPath: ent.path) { args += ["--entitlements", ent.path] }
        _ = try await Shell.capture("/usr/bin/codesign", args + [app.path])
        let frameworks = nested.count - extensions
        let extensionsNote = extensions > 0 ? ", \(extensions) extension\(extensions == 1 ? "" : "s")" : ""
        log("Ad-hoc signed \(frameworks) frameworks\(extensionsNote) and Runner.app\(args.count > 3 ? " with \(plan.recipe.entitlements)" : "")")
        return .done
    }

    private func export(_ ctx: inout Context) async throws -> StepState {
        let key = client.key
        let out = ctx.workDir!.appendingPathComponent("export")
        let args = ["xcodebuild", "-exportArchive", "-archivePath", ctx.archive!.path, "-exportPath", out.path,
                    "-exportOptionsPlist", ctx.exportOptions!.path, "-allowProvisioningUpdates",
                    "-authenticationKeyPath", ctx.keyFile!.path, "-authenticationKeyID", key.keyID,
                    "-authenticationKeyIssuerID", key.issuerID]
        detail(.export, "Cloud signing with \(key.keyID)")
        log("$ xcodebuild -exportArchive … (cloud signing, key \(key.keyID))")
        let code = try await Shell.run("/usr/bin/xcrun", args, cwd: root, onLine: outputHandler(.export))
        try checkCancelled()
        guard code == 0 else { throw ReleaseError.command("xcodebuild -exportArchive", code: code, tail: "") }
        let wanted = plan.platform == .macos ? "pkg" : "ipa"
        guard let ipa = (try? FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == wanted }) else {
            throw ReleaseError.precondition("Export finished but no .\(wanted) in \(out.path)")
        }
        self.ipa = ipa
        let size = (try? FileManager.default.attributesOfItem(atPath: ipa.path)[.size] as? Int).flatMap { $0 } ?? 0
        log("\(ipa.lastPathComponent) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))", .success)
        if plan.platform == .ios { await logEntitlements(of: ipa, in: ctx.workDir!) }
        return .done
    }

    private func logEntitlements(of ipa: URL, in work: URL) async {
        let unz = work.appendingPathComponent("unzipped")
        defer { try? FileManager.default.removeItem(at: unz) }
        guard (try? await Shell.capture("/usr/bin/unzip", ["-o", "-q", ipa.path, "-d", unz.path])) != nil,
              let app = (try? FileManager.default.contentsOfDirectory(at: unz.appendingPathComponent("Payload"), includingPropertiesForKeys: nil))?.first,
              let plist = await signedEntitlements(of: app)
        else { return }
        log("Signed entitlements: " + Self.describe(plist))
        // An extension that lost the app's App Group cannot read what the app shares.
        let groupsKey = "com.apple.security.application-groups"
        let appGroups = Set(plist[groupsKey] as? [String] ?? [])
        let plugins = (try? FileManager.default.contentsOfDirectory(at: app.appendingPathComponent("PlugIns"), includingPropertiesForKeys: nil)) ?? []
        for appex in plugins.filter({ $0.pathExtension == "appex" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let ext = await signedEntitlements(of: appex) ?? [:]
            log("\(appex.lastPathComponent): " + (ext.isEmpty ? "no entitlements" : Self.describe(ext)))
            let missing = appGroups.subtracting(ext[groupsKey] as? [String] ?? [])
            if !appGroups.isEmpty, missing.count == appGroups.count {
                log("\(appex.lastPathComponent) has none of the app's App Groups (\(missing.sorted().joined(separator: ", "))); it cannot read the app's shared data.", .warning)
            }
        }
    }

    private func signedEntitlements(of bundle: URL) async -> [String: Any]? {
        guard let xml = try? await Shell.capture("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", bundle.path]),
              let start = xml.range(of: "<?xml")
        else { return nil }
        return try? PropertyListSerialization.propertyList(from: Data(xml[start.lowerBound...].utf8), format: nil) as? [String: Any]
    }

    static func describe(_ plist: [String: Any]) -> String {
        plist.keys.sorted().map { k -> String in
            let short = k.replacingOccurrences(of: "com.apple.developer.", with: "")
            if let a = plist[k] as? [Any] { return "\(short) (\(a.count))" }
            if let s = plist[k] as? String, k == "aps-environment" { return "\(short)=\(s)" }
            if let b = plist[k] as? Bool { return "\(short)=\(b)" }
            return short
        }.joined(separator: ", ")
    }

    private func upload(_ ctx: inout Context) async throws -> StepState {
        let key = client.key
        detail(.upload, ipa!.lastPathComponent)
        let args = ["altool", "--upload-app", "-f", ipa!.path, "-t", plan.platform == .macos ? "macos" : "ios", "--apiKey", key.keyID, "--apiIssuer", key.issuerID,
                    "--p8-file-path", ctx.keyFile!.path]
        log("$ xcrun altool --upload-app -f \(ipa!.lastPathComponent) -t \(plan.platform == .macos ? "macos" : "ios") --apiKey \(key.keyID)")
        let code = try await Shell.run("/usr/bin/xcrun", args, onLine: outputHandler(.upload))
        try checkCancelled()
        guard code == 0 else { throw ReleaseError.command("altool --upload-app", code: code, tail: "") }
        log("Uploaded to App Store Connect", .success)
        return .done
    }

    private func waitForProcessing(_ ctx: inout Context) async throws -> StepState {
        let began = Date()
        var lastState = ""
        while Date().timeIntervalSince(began) < 60 * 60 {
            let build = try await client.builds(appID: plan.app.id, limit: 2, number: "\(plan.build)", version: plan.version).first
            let state = build?.processingState ?? "NOT_LISTED"
            if state != lastState {
                log(build == nil ? "Not listed yet" : "State \(state)")
                lastState = state
            }
            let minutes = Int(Date().timeIntervalSince(began) / 60)
            detail(.processing, "\(build == nil ? "Waiting for Apple to list it" : describeState(state).label) · \(minutes) min")
            if let build {
                switch state {
                case "VALID":
                    buildID = build.id
                    log("Build \(build.id) is processed", .success)
                    return .done
                case "FAILED", "INVALID":
                    throw ReleaseError.precondition("Apple marked the build \(state). Check the email from App Store Connect.")
                default: break
                }
            }
            try await Task.sleep(for: .seconds(30))
        }
        throw ReleaseError.precondition("Still processing after an hour.")
    }

    private func writeNotes(_ ctx: inout Context) async throws -> StepState {
        let notes = plan.whatsNew.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !notes.isEmpty else { return .skipped("No text") }
        for (locale, text) in notes.sorted(by: { $0.key < $1.key }) {
            detail(.notes, locale)
            try await client.setWhatsNew(buildID: buildID!, locale: locale, text: text)
            log("What to Test (\(locale)) written")
        }
        return .done
    }

    private func writeStoreNotes(_ ctx: inout Context) async throws -> StepState {
        let notes = plan.appStoreNotes.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !notes.isEmpty else { return .skipped("No text") }
        guard try await client.hasShipped(appID: plan.app.id, platform: plan.platform.ascName) else {
            return .skipped("This is the app's first App Store version, which has no What's New")
        }
        let version: ASCVersion
        do {
            let found = try await client.editableVersion(appID: plan.app.id, version: plan.version, platform: plan.platform.ascName)
            version = found.version
            if found.created { log("Created App Store version \(plan.version)") }
        } catch let e as ReleaseError where e.httpStatus == 409 {
            return .warning("App Store Connect didn't make version \(plan.version): another version is still being prepared. Write What's New there from Submit for review. (\(e.localizedDescription))")
        }
        detail(.storeNotes, "Version \(version.version)")
        for line in try await client.writeWhatsNew(versionID: version.id, notes: notes) { log("What's New \(line)") }
        log("What's New is ready on App Store version \(version.version)", .success)
        return .done
    }

    private func addToGroups(_ ctx: inout Context) async throws -> StepState {
        let automatic = plan.groups.filter { $0.isInternal && $0.allBuilds }
        let targets = plan.groups.filter { !($0.isInternal && $0.allBuilds) }
        for g in automatic { log("\(g.name) gets every build automatically") }
        guard !targets.isEmpty else { return plan.groups.isEmpty ? .skipped("No groups chosen") : .done }
        let names = targets.map(\.name).joined(separator: ", ")
        for attempt in 1...25 {
            do {
                detail(.groups, names)
                try await client.addBuild(buildID!, toGroups: targets.map(\.id))
                log("Added to \(names)", .success)
                return .done
            } catch let e as ReleaseError where e.httpStatus == 404 && attempt < 25 {
                // Apple answers 404 for a few minutes after processing ends.
                detail(.groups, "Apple is not ready for it yet · try \(attempt + 1) in 60 s")
                log("Group not ready for the build yet (404), trying again in 60 s")
                try await Task.sleep(for: .seconds(60))
            }
        }
        throw ReleaseError.precondition("Could not add the build to \(names)")
    }

    private func submitReview(_ ctx: inout Context) async throws -> StepState {
        guard plan.submitForReview else { return .skipped("Turned off") }
        guard plan.groups.contains(where: { !$0.isInternal }) else { return .skipped("Only internal groups") }
        do {
            try await client.submitForBetaReview(buildID: buildID!)
            log("Submitted for beta app review", .success)
            return .done
        } catch let e as ReleaseError {
            let text = e.localizedDescription
            if text.contains("ANOTHER_BUILD_IN_REVIEW") {
                return .warning("Another build of this version is in review. Submit this one when that review ends.")
            }
            if e.httpStatus == 409, text.lowercased().contains("already") {
                return .warning("Already submitted.")
            }
            throw e
        }
    }

    private func waitUntilLive(_ ctx: inout Context) async throws -> StepState {
        let external = plan.groups.contains { !$0.isInternal }
        let began = Date()
        var last = ""
        while Date().timeIntervalSince(began) < 10 * 60 {
            let s = try await client.betaState(buildID: buildID!)
            let state = (external ? s.externalState : s.internalState) ?? "?"
            if state != last { log("\(external ? "External" : "Internal") testing: \(state)"); last = state }
            detail(.live, describeState(state).label)
            if state == "IN_BETA_TESTING" {
                log("Testers can install \(plan.version) (\(plan.build)) now", .success)
                return .done
            }
            if state == "BETA_REJECTED" { throw ReleaseError.precondition("Beta review rejected the build.") }
            try await Task.sleep(for: .seconds(20))
        }
        return .warning("Still \(describeState(last).label.lowercased()). Apple emails when it is ready.")
    }

    // MARK: - Cloud (GitHub Actions)

    private func prepareCloud(_ ctx: inout Context) async throws -> StepState {
        guard let cloud = plan.cloud, let github else { throw ReleaseError.precondition("No GitHub repository for this project") }
        let who = try await github.login()
        log("GitHub \(cloud.repo.fullName) as \(who), project folder \(cloud.repo.projectDir)")
        if cloud.target == .ios {
            detail(.prepare, "Checking App Store Connect")
            let existing = try await client.builds(appID: plan.app.id, limit: 5, number: "\(plan.build)", version: plan.version)
            if !existing.isEmpty {
                throw ReleaseError.precondition("Build \(plan.version) (\(plan.build)) is already on App Store Connect. Pick a higher build number.")
            }
        } else if cloud.target == .windows {
            try await checkMicrosoft()
        } else if plan.githubOnly {
            if cloud.target == .windowsMSIX { try await checkMSIXSetup(cloud.repo, github: github) }
        } else if cloud.target == .windowsMSIX {
            try await checkUnlinked(cloud.repo, github: github)
        } else {
            try await checkAndroidStores()
        }
        try await checkGitHubRelease()
        detail(.prepare, "Checking the workflow")
        guard try await github.hasWorkflow(cloud.repo, file: cloud.target.workflowFile) else {
            throw ReleaseError.precondition("\(cloud.target.workflowFile) is not on \(cloud.repo.fullName)'s default branch yet. Add it from the Ship screen and push it.")
        }
        if !cloud.target.secretNames.isEmpty {
            let present = try await github.secretsPresent(cloud.repo)
            let missing = cloud.target.secretNames.filter { !present.contains($0) }
            guard missing.isEmpty else {
                throw ReleaseError.precondition("The repository has no \(missing.joined(separator: ", ")) secret yet. Set them from the Ship screen.")
            }
        }
        if cloud.target == .windowsMSIX || cloud.target == .android { try await prepareWorkflow(cloud, github: github) }
        log(cloud.target.secretNames.isEmpty ? "The workflow is in place" : "Workflow and secrets are in place", .success)
        if !plan.rehearsal, !plan.githubOnly, plan.recipe.writeBuildNumber, let project = try? FlutterProject.inspect(root, recipe: plan.recipe),
           project.version != plan.version || project.buildNumber != plan.build {
            try project.writeVersion(plan.version, build: plan.build)
            log("pubspec.yaml → version: \(plan.version)+\(plan.build) (the cloud build gets the number as --build-number)", .success)
        }
        return .done
    }

    private func cloudBuild(_ ctx: inout Context) async throws -> StepState {
        guard let cloud = plan.cloud, let github else { throw ReleaseError.precondition("No GitHub repository") }
        let ref = try await github.defaultBranch(cloud.repo)
        let marker = "rd-" + String(id.uuidString.prefix(8)).lowercased()
        detail(.cloudBuild, "Starting on \(ref)")
        log("Starting \(cloud.target.workflowFile) on \(cloud.repo.fullName)@\(ref)\(plan.rehearsal && cloud.target == .ios ? " (no upload)" : "")")
        var inputs = ["version": plan.version, "build": "\(plan.build)", "release_desk_id": marker]
        if cloud.target == .ios { inputs["upload"] = plan.rehearsal ? "false" : "true" }
        if cloud.target == .windows {
            inputs["rollout"] = "\(plan.microsoft?.rollout ?? 0)"
            inputs["upload"] = plan.rehearsal ? "false" : "true"
        }
        if cloud.target == .windowsMSIX, try !plan.recipe.dartDefineArgs(in: root).isEmpty { inputs["dart_defines"] = "true" }
        if wantsDirectDownload { inputs["direct_download"] = "true" }
        var run = try await github.dispatch(cloud.repo, file: cloud.target.workflowFile, ref: ref, inputs: inputs, marker: marker)
        cloudRunURL = URL(string: run.htmlURL)
        cloudRun = run
        log("Run \(run.id): \(run.htmlURL)")
        var seen: [String: String] = [:]
        var jobID: Int?
        let began = Date()
        var saidQueued = false
        do {
            while run.status != "completed" {
                try await Task.sleep(for: .seconds(8))
                run = try await github.run(cloud.repo, id: run.id)
                let s = try await github.steps(cloud.repo, runID: run.id)
                jobID = s.jobID ?? jobID
                for step in s.steps {
                    let state = step.conclusion ?? step.status
                    guard seen[step.name] != state else { continue }
                    seen[step.name] = state
                    switch state {
                    case "in_progress": log("▸ \(step.name)")
                    case "success":
                        let d = step.started.flatMap { a in step.completed.map { shortDuration($0.timeIntervalSince(a)) } } ?? ""
                        log("✓ \(step.name) \(d)", .success)
                    case "failure": log("✗ \(step.name)", .error)
                    case "skipped": log("– \(step.name) skipped")
                    default: break
                    }
                }
                if !saidQueued, run.status == "queued", Date().timeIntervalSince(began) > 10 * 60 {
                    saidQueued = true
                    log("GitHub still hasn't started this run. If it stays like this, stop it here and try again.", .warning)
                }
                let current = s.steps.first { $0.status == "in_progress" }?.name ?? (run.status == "queued" ? "Waiting for a \(cloud.target.runner) runner" : run.status)
                detail(.cloudBuild, "\(current) · \(Int(Date().timeIntervalSince(began) / 60)) min")
            }
        } catch {
            if Task.isCancelled { await github.cancel(cloud.repo, runID: run.id); log("Cancelled the GitHub run") }
            throw error
        }
        guard run.conclusion == "success" else {
            if let jobID {
                for line in await github.logTail(cloud.repo, jobID: jobID, lines: 30) { log(line, .output) }
            }
            throw ReleaseError.precondition("The GitHub run ended \(run.conclusion ?? "badly"). Its log is above and on GitHub.")
        }
        if plan.githubOnly {
            log("Built on GitHub", .success)
            return .done
        }
        if cloud.target == .android {
            detail(.cloudBuild, "Downloading the app bundle")
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(BuildCleanup.cloudBundlePrefix)\(run.id)")
            claim(dir)
            _ = try await github.downloadArtifact(cloud.repo, runID: run.id, name: CloudTarget.androidArtifact, into: dir)
            guard let aab = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)?
                .compactMap({ $0 as? URL }).first(where: { $0.pathExtension == "aab" }) else {
                throw ReleaseError.precondition("The artifact has no .aab file.")
            }
            ipa = aab
            let size = (try? FileManager.default.attributesOfItem(atPath: aab.path)[.size] as? Int).flatMap { $0 } ?? 0
            log("Built on GitHub: \(aab.lastPathComponent) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))", .success)
            return .done
        }
        if cloud.target == .windowsMSIX {
            detail(.cloudBuild, "Downloading the MSIX")
            let msix = try await keepMSIX(cloud.repo, github: github, runID: run.id)
            ipa = msix
            detail(.cloudBuild, msix.lastPathComponent)
            return .done
        }
        if cloud.target == .windows {
            log(plan.rehearsal ? "Built the MSIX on GitHub (not uploaded)" : "Built the MSIX on GitHub and uploaded it to a draft submission", .success)
            return .done
        }
        log(plan.rehearsal ? "Built and signed on GitHub" : "Built on GitHub and uploaded to App Store Connect", .success)
        return .done
    }

    // MARK: - GitHub release

    /// The cloud build also has to make the file people can install.
    private var wantsDirectDownload: Bool { plan.cloud != nil && plan.releaseFile != nil && !plan.rehearsal }

    /// Before anything is built: this GitHub user can add a release to the repository.
    private func checkGitHubRelease() async throws {
        guard plan.releaseFile != nil, !plan.rehearsal, let repo = plan.githubRelease else { return }
        guard let github else { throw ReleaseError.precondition("No GitHub account for the release") }
        detail(.prepare, "Checking the GitHub release")
        guard try await github.canPush(repo) else {
            throw ReleaseError.precondition("\(try await github.login()) can't add releases to \(repo.fullName).")
        }
        let tag = try await github.release(repo, version: plan.version)?.tag
        log("GitHub release: \(tag.map { "\($0) exists, this build joins it" } ?? "\(GitHubRelease.tag(for: plan.version)) will be made") on \(repo.fullName)")
    }

    /// Adds this build's file to the version's release. A store build is already
    /// out by now, so there a problem is a warning and not a failed run.
    private func addToGitHubRelease(_ ctx: inout Context) async throws -> StepState {
        guard let github, let repo = plan.githubRelease, let kind = plan.releaseFile else { return .skipped("Turned off") }
        do {
            let (file, arch) = try await installableFile(kind, ctx: ctx, github: github)
            try checkCancelled()
            let project = try FlutterProject.inspect(root, recipe: plan.recipe).name
            let name = kind.name(project: project, arch: arch)
            var commit = cloudRun?.commit
            if commit == nil {
                let head = try? await Shell.capture("/usr/bin/git", ["-C", root.path, "rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
                if let head, await github.hasCommit(repo, head) { commit = head }
            }
            // An Apple build's What to Test is for testers, not for a public page.
            let notes = GitHubRelease.body(from: plan.platform.isApple ? plan.appStoreNotes : plan.whatsNew)
            let (release, created) = try await github.findOrCreateRelease(repo, version: plan.version, body: notes, commit: commit)
            if created {
                log("Made the release \(release.tag)")
                if commit == nil { log("This commit isn't on GitHub, so \(release.tag) marks the default branch. Push first to have the tag on what you built.", .warning) }
            }
            detail(.githubRelease, "Uploading \(name)")
            let address = try await github.upload(file, as: name, stem: kind.stem(project: project), to: release, repo: repo) { [weak self] part in
                let percent = Int(part * 100)
                Task { @MainActor in
                    guard let self, self.current == .githubRelease else { return }
                    self.detail(.githubRelease, percent < 100 ? "Uploading \(name) · \(percent)%" : "GitHub is saving \(name)")
                }
            }
            detail(.githubRelease, "\(release.tag) · \(name)")
            log("\(name) is in \(release.tag): \(address)", .success)
            githubReleaseURL = URL(string: release.url)
            return .done
        } catch {
            if Task.isCancelled || plan.githubOnly { throw error }
            return .warning("Not added to the GitHub release: \(error.localizedDescription)")
        }
    }

    /// The file people can install without a store, and the processors a Mac app runs on.
    private func installableFile(_ kind: ReleaseFile, ctx: Context, github: GitHubClient) async throws -> (URL, arch: String) {
        switch kind {
        case .ipa:
            return (ipa!, "")
        case .macApp:
            return try await notarizedApp(ctx)
        case .windowsZip:
            detail(.githubRelease, "Downloading the zip")
            return (try await cloudArtifact(CloudTarget.windowsZipArtifact, pathExtension: "zip", github: github), "")
        case .apk where plan.cloud != nil:
            detail(.githubRelease, "Downloading the APK")
            return (try await cloudArtifact(CloudTarget.apkArtifact, pathExtension: "apk", github: github), "")
        case .apk:
            detail(.githubRelease, "flutter build apk")
            let args = ["build", "apk", "--release", "--build-name", plan.version, "--build-number", "\(plan.build)"] + (try plan.recipe.dartDefineArgs(in: root))
            log("$ flutter \(args.joined(separator: " "))")
            let code = try await Shell.run("flutter", args, cwd: root, onLine: outputHandler(.githubRelease))
            try checkCancelled()
            guard code == 0 else { throw ReleaseError.command("flutter build apk", code: code, tail: "") }
            let apk = root.appendingPathComponent("build/app/outputs/flutter-apk/app-release.apk")
            guard FileManager.default.fileExists(atPath: apk.path) else { throw ReleaseError.precondition("No APK at \(apk.path)") }
            return (apk, "")
        }
    }

    private func cloudArtifact(_ name: String, pathExtension: String, github: GitHubClient) async throws -> URL {
        guard let cloud = plan.cloud, let run = cloudRun else { throw ReleaseError.precondition("No GitHub run to download from") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(BuildCleanup.cloudBundlePrefix)\(run.id)-\(pathExtension)", isDirectory: true)
        claim(dir)
        _ = try await github.downloadArtifact(cloud.repo, runID: run.id, name: name, into: dir)
        // The artifact itself arrives as <name>.zip in the same folder.
        guard let file = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
            .first(where: { $0.pathExtension == pathExtension && $0.lastPathComponent != "\(name).zip" }) else {
            throw ReleaseError.precondition("The artifact has no .\(pathExtension) file.")
        }
        return file
    }

    /// The Mac App Store build only opens from the store. This exports the same
    /// archive with Developer ID and has Apple notarize it, so that a download opens.
    private func notarizedApp(_ ctx: Context) async throws -> (URL, arch: String) {
        guard let archive = ctx.archive, let work = ctx.workDir, let keyFile = ctx.keyFile else { throw ReleaseError.precondition("No archive to export") }
        let key = client.key
        let out = work.appendingPathComponent("developer-id", isDirectory: true)
        var options: [String: Any] = ["method": "developer-id", "destination": "export", "signingStyle": "automatic"]
        if let team = plan.teamID { options["teamID"] = team }
        let plist = work.appendingPathComponent("DeveloperID.plist")
        try PropertyListSerialization.data(fromPropertyList: options, format: .xml, options: 0).write(to: plist)
        detail(.githubRelease, "Signing with Developer ID")
        log("$ xcodebuild -exportArchive … (Developer ID)")
        let code = try await Shell.run("/usr/bin/xcrun", ["xcodebuild", "-exportArchive", "-archivePath", archive.path, "-exportPath", out.path,
                                                          "-exportOptionsPlist", plist.path, "-allowProvisioningUpdates",
                                                          "-authenticationKeyPath", keyFile.path, "-authenticationKeyID", key.keyID,
                                                          "-authenticationKeyIssuerID", key.issuerID], cwd: root, onLine: outputHandler(.githubRelease))
        try checkCancelled()
        let app = code == 0 ? try Self.app(in: out) : try await signedHere(archive, into: out)
        let zip = work.appendingPathComponent("app.zip")
        _ = try await Shell.capture("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        detail(.githubRelease, "Apple is notarizing it")
        log("$ xcrun notarytool submit … --wait")
        let auth = ["--key", keyFile.path, "--key-id", key.keyID, "--issuer", key.issuerID]
        let result = LineCollector()
        let ncode = try await Shell.run("/usr/bin/xcrun", ["notarytool", "submit", zip.path, "--wait", "--output-format", "json"] + auth) { result.append($0) }
        try checkCancelled()
        let json = Self.notaryResult(result.text)
        guard ncode == 0, json["status"].string == "Accepted" else {
            if let id = json["id"].string {
                _ = try? await Shell.run("/usr/bin/xcrun", ["notarytool", "log", id] + auth, onLine: outputHandler(.githubRelease))
            }
            throw ReleaseError.precondition("Apple didn't notarize the app: \(json["status"].string ?? result.tail(3))")
        }
        _ = try await Shell.capture("/usr/bin/xcrun", ["stapler", "staple", app.path])
        log("Signed with Developer ID and notarized", .success)
        try FileManager.default.removeItem(at: zip)
        _ = try await Shell.capture("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path])
        let binaries = app.appendingPathComponent("Contents/MacOS")
        let name = (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleExecutable"] as? String) ?? app.deletingPathExtension().lastPathComponent
        let archs = (try? await Shell.capture("/usr/bin/lipo", ["-archs", binaries.appendingPathComponent(name).path]))?.split(whereSeparator: \.isWhitespace).map(String.init) ?? []
        return (zip, archs.count == 1 ? (archs[0] == "x86_64" ? "x64" : archs[0]) : "universal")
    }

    private static func app(in dir: URL) throws -> URL {
        guard let app = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?.first(where: { $0.pathExtension == "app" }) else {
            throw ReleaseError.precondition("No .app in \(dir.path)")
        }
        return app
    }

    /// Xcode couldn't: most API keys may not use Apple's cloud certificate for
    /// Developer ID. The certificate on this Mac signs a copy of the archived app.
    private func signedHere(_ archive: URL, into out: URL) async throws -> URL {
        guard let identity = await DeveloperID.identity(team: plan.teamID) else {
            throw ReleaseError.precondition("The team's API key can't sign with Developer ID, and this Mac has no Developer ID Application certificate for the team. Make one in Xcode, Settings, Accounts, Manage Certificates, then try again.")
        }
        log("Xcode can't sign with this team's API key. Signing with the Developer ID certificate on this Mac instead.")
        let fm = FileManager.default
        let source = try Self.app(in: archive.appendingPathComponent("Products/Applications"))
        try? fm.removeItem(at: out)
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        let app = out.appendingPathComponent(source.lastPathComponent)
        try fm.copyItem(at: source, to: app)
        let dropped = try await DeveloperID.sign(app, identity: identity)
        if !dropped.isEmpty { log("Left out, since they need a provisioning profile: \(dropped.joined(separator: ", "))", .warning) }
        return app
    }

    /// notarytool's JSON answer, without any line it prints around it.
    static func notaryResult(_ text: String) -> JSONValue {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b else { return .null }
        return (try? JSONDecoder().decode(JSONValue.self, from: Data(text[a...b].utf8))) ?? .null
    }

    // MARK: - Microsoft Store

    /// Before a Windows build: the project is set up for the Store, and Partner Center knows the app.
    private func checkMicrosoft() async throws {
        let pubspec = (try? String(contentsOf: root.appendingPathComponent("pubspec.yaml"), encoding: .utf8)) ?? ""
        guard pubspec.contains("msix_config:") else {
            throw ReleaseError.precondition("pubspec.yaml has no msix_config yet. Run `msstore init .` once in the project (it adds the msix package and the Store identity), commit it, and push.")
        }
        if let target = plan.microsoft, let line = pubspec.split(separator: "\n").first(where: { $0.contains("msstore_appId:") }),
           !line.contains(target.appID) {
            log("pubspec.yaml's msstore_appId is not \(target.appID): \(line.trimmingCharacters(in: .whitespaces))", .warning)
        }
        guard let microsoft, let target = plan.microsoft else { throw ReleaseError.precondition("No Microsoft Store account for this app") }
        detail(.prepare, "Checking Partner Center")
        let app = try await microsoft.application(target.appID)
        guard app.lastSubmissionID != nil else {
            throw ReleaseError.precondition("\(app.name) has never been published. Its first submission has to be made in Partner Center.")
        }
        log("Microsoft Store: \(app.name) (\(app.id))\(app.pendingSubmissionID != nil ? ", a draft submission exists and will be replaced" : "")")
    }

    /// Before a Windows build for the GitHub release only. The workflow packs the
    /// MSIX first and zips the same app, so the project needs its MSIX settings.
    private func checkMSIXSetup(_ repo: GitHubRepo, github: GitHubClient) async throws {
        if let problem = MSIXConfig.versionProblem(plan.version) { throw ReleaseError.precondition(problem) }
        let path = (repo.projectDir == "." ? "" : repo.projectDir + "/") + "pubspec.yaml"
        guard let pubspec = try await github.file(repo, path: path), pubspec.contains("msix_config:") else {
            throw ReleaseError.precondition("\(path) on \(repo.fullName)'s default branch has no msix_config. Add it from the app's Microsoft Store Ship screen, commit and push it.")
        }
    }

    /// Before an MSIX build for an account that isn't linked: the version can
    /// go to the Store, and the pushed pubspec.yaml has this app's identity
    /// (the runner builds what is on GitHub, not what is on this Mac).
    private func checkUnlinked(_ repo: GitHubRepo, github: GitHubClient) async throws {
        guard let app = plan.unlinked else { throw ReleaseError.precondition("No Microsoft Store identity for this app") }
        if let problem = app.problem ?? MSIXConfig.versionProblem(plan.version) { throw ReleaseError.precondition(problem) }
        let path = (repo.projectDir == "." ? "" : repo.projectDir + "/") + "pubspec.yaml"
        guard let pubspec = try await github.file(repo, path: path) else {
            throw ReleaseError.precondition("\(path) is not on \(repo.fullName)'s default branch.")
        }
        let problems = MSIXConfig.problems(in: pubspec, for: app)
        guard problems.isEmpty else {
            throw ReleaseError.precondition("pubspec.yaml on GitHub isn't ready for the Store: \(problems.joined(separator: "; ")). Fix it from the Ship screen, commit and push it.")
        }
        log("Microsoft Store: \(app.name) (\(app.storeID)), not linked. You upload the MSIX in Partner Center.")
    }

    /// Before an Android or MSIX build: the workflow on GitHub gets the packages
    /// next to the project, and an MSIX build has this Mac's Dart define file.
    /// The file is usually git-ignored, so it goes as an encrypted Actions
    /// secret, sent again for every build so that it is never an old copy.
    private func prepareWorkflow(_ cloud: CloudBuild, github: GitHubClient) async throws {
        let defines = cloud.target == .windowsMSIX ? !(try plan.recipe.dartDefineArgs(in: root)).isEmpty : false
        let siblings = try await SiblingRepo.detect(root, repo: cloud.repo)
        for s in siblings {
            guard try await github.isPublic(s.fullName) else {
                throw ReleaseError.precondition("The project takes a package from \(s.fullName), a private repository. The workflow's token can't read it.")
            }
            log("The workflow also checks out \(s.fullName)")
        }
        let yaml = try await github.file(cloud.repo, path: ".github/workflows/\(cloud.target.workflowFile)") ?? ""
        if let problem = CloudWorkflow.problem(yaml, siblings: siblings, dartDefines: defines, directDownload: wantsDirectDownload) {
            throw ReleaseError.precondition("\(problem) Update it from the Ship screen and push it.")
        }
        guard defines, let file = plan.recipe.dartDefineFile?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        let text = try String(contentsOf: URL(fileURLWithPath: file, relativeTo: root), encoding: .utf8)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ReleaseError.precondition("The dart-define file \(file) is empty.") }
        try await github.setSecret(CloudTarget.dartDefinesSecret, value: text, repo: cloud.repo)
        log("Build settings from \(file), sent as the Actions secret \(CloudTarget.dartDefinesSecret)")
    }

    /// Downloads the run's MSIX into the project's build folder, with What's new next to it.
    private func keepMSIX(_ repo: GitHubRepo, github: GitHubClient, runID: Int) async throws -> URL {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("ReleaseDesk-msix-\(runID)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }
        _ = try await github.downloadArtifact(repo, runID: runID, name: CloudTarget.msixArtifact, into: tmp)
        guard let built = fm.enumerator(at: tmp, includingPropertiesForKeys: nil)?
            .compactMap({ $0 as? URL }).first(where: { $0.pathExtension == "msix" }) else {
            throw ReleaseError.precondition("The artifact has no .msix file.")
        }
        let dir = root.appendingPathComponent("build/windows/release-desk/\(plan.version)-\(plan.build)", isDirectory: true)
        claim(dir)
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let msix = dir.appendingPathComponent("\(plan.app.name.replacingOccurrences(of: "/", with: "-")) \(plan.version).0.msix")
        try fm.moveItem(at: built, to: msix)
        if !plan.whatsNew.isEmpty {
            let text = plan.whatsNew.sorted { $0.key < $1.key }.map { "[\($0.key)]\n\($0.value)" }.joined(separator: "\n\n")
            try? (text + "\n").write(to: dir.appendingPathComponent("What's new.txt"), atomically: true, encoding: .utf8)
        }
        let size = (try? fm.attributesOfItem(atPath: msix.path)[.size] as? Int).flatMap { $0 } ?? 0
        log("Built on GitHub: \(msix.lastPathComponent) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))", .success)
        return msix
    }

    private func submitToMicrosoft(_ ctx: inout Context) async throws -> StepState {
        guard let microsoft, let target = plan.microsoft else { throw ReleaseError.precondition("No Microsoft Store account for this app") }
        let app = try await microsoft.application(target.appID)
        guard let sub = app.pendingSubmissionID else {
            throw ReleaseError.precondition("Partner Center has no draft submission from the GitHub run.")
        }
        if !plan.whatsNew.isEmpty {
            detail(.msSubmit, "What's new")
            for line in try await microsoft.setReleaseNotes(appID: target.appID, submissionID: sub, notes: plan.whatsNew) {
                log("What's new \(line)")
            }
        }
        detail(.msSubmit, "Committing")
        try await microsoft.commit(appID: target.appID, submissionID: sub)
        log("Submission \(sub) committed")
        for _ in 0..<90 {
            try await Task.sleep(for: .seconds(20))
            let (status, errors) = try await microsoft.status(appID: target.appID, submissionID: sub)
            detail(.msSubmit, status)
            switch status {
            case "CommitStarted", "PendingCommit": continue
            case let s where s.hasSuffix("Failed"):
                for e in errors { log(e, .error) }
                throw ReleaseError.precondition("Partner Center: \(s)\(errors.isEmpty ? "" : ". " + errors.joined(separator: "; "))")
            default:
                log("Partner Center: \(status). Certification usually takes up to three business days.", .success)
                return .done
            }
        }
        return .warning("Partner Center is still processing the commit. Check the submission in Partner Center.")
    }

    // MARK: - Android

    private func prepareAndroid(_ ctx: inout Context) async throws -> StepState {
        let project = try FlutterProject.inspect(root, recipe: plan.recipe)
        log("Flutter project \(project.name), pubspec \(project.version)+\(project.buildNumber), package \(project.androidPackage ?? "?")")
        if let pkg = project.androidPackage, pkg != plan.app.bundleID, !plan.githubOnly {
            throw ReleaseError.precondition("The project builds \(pkg), but the store app is \(plan.app.bundleID).")
        }
        let flutter = try await Shell.capture("flutter", ["--version", "--machine"], cwd: root)
        if let start = flutter.firstIndex(of: "{"), let json = try? JSONDecoder().decode(JSONValue.self, from: Data(flutter[start...].utf8)) {
            log("Flutter \(json["frameworkVersion"].string ?? "?"), Dart \(json["dartSdkVersion"].string ?? "?")")
        }
        try logDartDefines()
        var warning: String?
        if !project.hasUploadKey {
            let text = plan.githubOnly ? "No android/key.properties: the APK would be signed with the debug key, and people couldn't update to it."
                : "No android/key.properties: the bundle would be signed with the debug key, which Play refuses."
            if plan.rehearsal { warning = text } else { throw ReleaseError.precondition(text) }
        }
        try await checkAndroidStores()
        try await checkGitHubRelease()
        if plan.rehearsal || plan.githubOnly {
            log("pubspec.yaml stays as it is.")
        } else if plan.recipe.writeBuildNumber, project.version != plan.version || project.buildNumber != plan.build {
            try project.writeVersion(plan.version, build: plan.build)
            log("pubspec.yaml → version: \(plan.version)+\(plan.build)", .success)
        }
        return warning.map { .warning($0) } ?? .done
    }

    private func buildBundle(_ ctx: inout Context) async throws -> StepState {
        detail(.bundle, "flutter build appbundle")
        let args = ["build", "appbundle", "--release", "--build-name", plan.version, "--build-number", "\(plan.build)"] + (try plan.recipe.dartDefineArgs(in: root))
        log("$ flutter \(args.joined(separator: " "))")
        let code = try await Shell.run("flutter", args, cwd: root, onLine: outputHandler(.bundle))
        try checkCancelled()
        guard code == 0 else { throw ReleaseError.command("flutter build appbundle", code: code, tail: "") }
        let aab = root.appendingPathComponent("build/app/outputs/bundle/release/app-release.aab")
        guard FileManager.default.fileExists(atPath: aab.path) else { throw ReleaseError.precondition("No bundle at \(aab.path)") }
        ipa = aab
        let size = (try? FileManager.default.attributesOfItem(atPath: aab.path)[.size] as? Int).flatMap { $0 } ?? 0
        log("app-release.aab · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))", .success)
        return .done
    }

    private func checkSigning(_ ctx: inout Context) async throws -> StepState {
        let candidates = ["/Applications/Android Studio.app/Contents/jbr/Contents/Home/bin/keytool", "keytool"]
        for tool in candidates where !tool.hasPrefix("/") || FileManager.default.fileExists(atPath: tool) {
            guard let out = try? await Shell.capture(tool, ["-printcert", "-jarfile", ipa!.path]) else { continue }
            let owner = out.split(separator: "\n").first { $0.contains("Owner:") }.map { String($0).replacingOccurrences(of: "Owner: ", with: "") } ?? "?"
            let sha = out.split(separator: "\n").first { $0.contains("SHA256:") }.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            log("Signed by \(owner)")
            if !sha.isEmpty { log(sha) }
            if owner.contains("Android Debug") {
                if plan.rehearsal { return .warning("Signed with the debug key; Play would refuse it.") }
                throw ReleaseError.precondition("The bundle is signed with the debug key. Set android/key.properties to the upload key.")
            }
            return .done
        }
        return .warning("keytool not found, signature not checked")
    }

    private func releaseToPlay(_ ctx: inout Context) async throws -> StepState {
        guard let play, let target = plan.play else { throw ReleaseError.precondition("No Play account for this app") }
        detail(.playRelease, "\(target.track) · \(target.status)")
        let sink = sink
        let result = try await play.release(package: plan.app.bundleID, bundle: ipa!, track: target.track,
                                            name: "\(plan.version) (\(plan.build))", status: target.status,
                                            userFraction: target.userFraction, notes: plan.whatsNew,
                                            log: { sink.add(.playRelease, .info, $0) })
        playVersionCode = result.versionCode
        log("Released \(plan.version) (\(result.versionCode)) to \(target.track)", .success)
        return result.status == target.status ? .done : .warning("Saved as a \(result.status) release: this app is not published on Play yet.")
    }

    /// Before an Android build: Play takes the version code, AppGallery knows the app.
    private func checkAndroidStores() async throws {
        if let play, plan.play != nil {
            detail(.prepare, "Checking Play")
            let highest = try await play.overview(package: plan.app.bundleID).tracks.flatMap(\.releases).map(\.maxCode).max() ?? 0
            log("Highest version code on Play: \(highest)")
            if plan.build <= highest, !plan.rehearsal {
                throw ReleaseError.precondition("Version code \(plan.build) is not above Play's highest (\(highest)).")
            }
        }
        if let appGallery, let target = plan.appGallery {
            detail(.prepare, "Checking AppGallery")
            let app = try await appGallery.app(appID: target.appID, package: plan.app.bundleID)
            log("AppGallery: \(app.name), \(app.stateTitle.lowercased())\(app.versionOnShelf.map { ", \($0) on sale" } ?? "")")
            if app.releaseState == 4 || app.releaseState == 5 {
                log("A version is in review on AppGallery; submitting again may wait for that review.", .warning)
            }
        }
    }

    private func releaseToAppGallery(_ ctx: inout Context) async throws -> StepState {
        guard let appGallery, let target = plan.appGallery, let file = ipa else {
            throw ReleaseError.precondition("No AppGallery account or no app bundle")
        }
        let sink = sink
        detail(.agcRelease, "Uploading")
        try await appGallery.upload(appID: target.appID, file: file, log: { sink.add(.agcRelease, .info, $0) })
        if !plan.whatsNew.isEmpty {
            detail(.agcRelease, "What's new")
            let r = try await appGallery.setWhatsNew(appID: target.appID, notes: plan.whatsNew)
            if !r.written.isEmpty { log("What's new written for \(r.written.joined(separator: ", "))") }
            if !r.skipped.isEmpty {
                log("No AppGallery listing in \(r.skipped.joined(separator: ", ")); add the language in AppGallery Connect to write What's new there", .warning)
            }
        }
        detail(.agcRelease, "Submitting for review")
        try await appGallery.submit(appID: target.appID, release: target.release)
        switch target.release {
        case .afterReview: log("Submitted \(plan.version) (\(plan.build)) for AppGallery review; it goes live once approved", .success)
        case .phased(let p, let d): log("Submitted \(plan.version) (\(plan.build)) for review, phased to \(Int(p))% over \(d) days", .success)
        }
        return .done
    }

    /// Fails in Prepare, before anything is built, when the dart-define file is set but missing.
    private func logDartDefines() throws {
        guard !(try plan.recipe.dartDefineArgs(in: root)).isEmpty, let file = plan.recipe.dartDefineFile else { return }
        log("Build settings from \(file) (--dart-define-from-file)")
    }

    private func checkCancelled() throws {
        if Task.isCancelled { throw ReleaseError.cancelled }
    }
}

/// Collects log lines from any thread, hands them to the main thread in
/// batches and appends them to the run's log file.
final class LogSink: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [(StepID, LogLine.Kind, String, Date)] = []
    private var scheduled = false
    private let handle: FileHandle?
    var deliver: (@Sendable ([(StepID, LogLine.Kind, String, Date)]) -> Void)?

    init(file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        handle = try? FileHandle(forWritingTo: file)
    }

    deinit { try? handle?.close() }

    func add(_ step: StepID, _ kind: LogLine.Kind, _ text: String) {
        lock.lock()
        pending.append((step, kind, text, Date()))
        let schedule = !scheduled
        scheduled = true
        lock.unlock()
        if schedule {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.flushNow() }
        }
    }

    func flushNow() {
        lock.lock()
        let batch = pending
        pending.removeAll()
        scheduled = false
        lock.unlock()
        guard !batch.isEmpty else { return }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        let text = batch.map { "\(f.string(from: $0.3)) [\($0.0.rawValue)] \($0.2)" }.joined(separator: "\n") + "\n"
        handle?.write(Data(text.utf8))
        if Thread.isMainThread { deliver?(batch) } else { DispatchQueue.main.async { self.deliver?(batch) } }
    }
}

func shortDuration(_ t: TimeInterval) -> String {
    let s = Int(max(0, t))
    return s >= 60 ? "\(s / 60)m \(s % 60)s" : "\(s)s"
}
