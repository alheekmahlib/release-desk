import AppKit
import ReleaseKit
import SwiftUI

/// "Build on: This Mac / GitHub Actions" for the Ship screens, with the
/// checklist a cloud build needs: GitHub sign-in, the workflow on the default
/// branch, and the repository's secrets.
struct CloudBuildCard: View {
    let app: ASCApp
    let link: ProjectLink
    let target: CloudTarget
    /// The MSIX build passes a Dart define file.
    var dartDefines = false
    /// The build also makes the file for a GitHub release.
    var directDownload = false
    /// The build goes to a GitHub release and to no store.
    var githubOnly = false
    @Binding var onGitHub: Bool
    @Binding var repo: GitHubRepo?
    @Binding var ready: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.privacyMode) private var privacy
    @State private var ghUser: String?
    @State private var ghWorkflow: Bool?
    @State private var ghSecrets: Set<String>?
    @State private var ghError: String?
    @State private var ghBusy = false
    @State private var wroteWorkflow: URL?
    @State private var confirmSecrets = false
    @State private var flutterVersion: String?
    @State private var confirmReplace = false
    /// Android and MSIX builds: the workflow on GitHub, and the repositories it has to check out next to the project.
    @State private var ghWorkflowText: String?
    @State private var siblings: [SiblingRepo]?

    private var workflowProblem: String? {
        guard checksWorkflow, ghWorkflow == true, let ghWorkflowText, let siblings else { return nil }
        return CloudWorkflow.problem(ghWorkflowText, siblings: siblings, dartDefines: dartDefines, directDownload: directDownload)
    }
    private var checksWorkflow: Bool { target == .windowsMSIX || target == .android }
    /// The workflow file in the project, when it has what this build needs and
    /// only has to be pushed. It may have the person's own changes.
    private var pendingWorkflow: URL? {
        guard checksWorkflow, let siblings, let file = workflowPath, let text = try? String(contentsOf: file, encoding: .utf8),
              CloudWorkflow.problem(text, siblings: siblings, dartDefines: dartDefines, directDownload: directDownload) == nil else { return nil }
        return file
    }
    private var workflowPath: URL? {
        guard let repo else { return nil }
        var root = link.url
        if repo.projectDir != "." { for _ in repo.projectDir.split(separator: "/") { root.deleteLastPathComponent() } }
        return root.appendingPathComponent(".github/workflows/\(target.workflowFile)")
    }
    private var workflowOK: Bool { ghWorkflow == true && workflowProblem == nil && (!checksWorkflow || siblings != nil) }

    private var secretsOK: Bool { target.secretNames.isEmpty || ghSecrets.map { s in target.secretNames.allSatisfy(s.contains) } ?? false }
    private var missingSecrets: [String] { ghSecrets.map { s in target.secretNames.filter { !s.contains($0) } } ?? [] }

    private var secretsButton: String {
        switch target {
        case .ios: "Set from this team's key"
        case .android: "Set from the upload key"
        case .windows: "Set from Partner Center"
        case .windowsMSIX: ""
        }
    }

    private var title: String {
        if githubOnly { return target.isWindows ? "Build Windows on GitHub" : "Build Android on" }
        return target.isWindows ? "Build on GitHub" : "Build on"
    }

    private var explanation: String {
        if githubOnly {
            return target.isWindows ? "A Mac can't build Windows apps, so a GitHub Windows runner builds the app and zips it. Release Desk adds the zip to the release."
                : "A GitHub Linux runner builds and signs the APK. Release Desk adds it to the release."
        }
        return switch target {
        case .ios: "A GitHub macOS runner archives, signs and uploads; this Mac does the TestFlight steps. macOS minutes on private repositories cost more than Linux ones."
        case .android: "A GitHub Linux runner builds and signs the app bundle; Release Desk downloads it and releases it. No store credential goes to GitHub."
        case .windows: "A Mac can't build Windows apps, so a GitHub Windows runner builds the MSIX with Microsoft's Store CLI and uploads it to a draft submission; Release Desk then writes What's new and sends it for certification."
        case .windowsMSIX: "A Mac can't build Windows apps, so a GitHub Windows runner builds the MSIX and Release Desk downloads it to this Mac. It needs no store credential: you upload the MSIX, and the Store signs it."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: target.isWindows ? "cloud" : "hammer").font(.headline)
                Spacer()
                if !target.isWindows {
                    Picker("Build on", selection: $onGitHub.animation(.snappy)) {
                        Text("This Mac").tag(false)
                        Text("GitHub Actions").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if onGitHub {
                if ghBusy && repo == nil {
                    HStack { ProgressView().controlSize(.small); Text("Looking at the repository…").foregroundStyle(.secondary) }
                } else if let repo {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right").foregroundStyle(.secondary)
                        Text(repo.fullName).font(.callout.monospaced()).sensitive()
                        Text("· \(repo.projectDir)").font(.callout.monospaced()).foregroundStyle(.secondary).sensitive()
                        Spacer()
                        Link(destination: repo.actionsURL) { Image(systemName: "arrow.up.right.square") }.help("Open Actions on GitHub")
                    }
                    checkRow(ok: ghUser != nil, title: ghUser.map { "Signed in to GitHub as \($0)" } ?? "Sign in to GitHub",
                             hint: ghUser == nil ? "Run gh auth login in Terminal, then check again." : nil, sensitiveTitle: ghUser != nil) { EmptyView() }
                    let inProject = workflowOK ? nil : wroteWorkflow ?? pendingWorkflow
                    checkRow(ok: workflowOK, title: "Workflow on the default branch",
                             hint: inProject != nil ? "It's in the project. Commit and push it, then check again." : workflowProblem) {
                        if !workflowOK {
                            Button(inProject != nil ? "Show file" : ghWorkflow == true ? "Update in project" : "Add to project") {
                                if let f = inProject {
                                    NSWorkspace.shared.activateFileViewerSelecting([f])
                                } else if let f = workflowPath, FileManager.default.fileExists(atPath: f.path) {
                                    confirmReplace = true
                                } else {
                                    writeWorkflow()
                                }
                            }
                            .buttonStyle(.glass).controlSize(.small)
                        }
                    }
                    if !target.secretNames.isEmpty {
                        checkRow(ok: secretsOK, title: "Secrets " + target.secretNames.joined(separator: ", "),
                                 hint: missingSecrets.isEmpty ? nil : "Missing: \(missingSecrets.joined(separator: ", "))") {
                            if ghSecrets != nil && !secretsOK {
                                Button(secretsButton) { confirmSecrets = true }
                                    .buttonStyle(.glass).controlSize(.small)
                            }
                        }
                    }
                    if let siblings, !siblings.isEmpty {
                        Label("Also checks out \(siblings.map(\.fullName).joined(separator: ", "))", systemImage: "shippingbox")
                            .font(.caption).foregroundStyle(.secondary).sensitive()
                    }
                    HStack {
                        Text(explanation)
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button { Task { await check() } } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.borderless).help("Check again").disabled(ghBusy)
                    }
                } else {
                    Text(ghError ?? "This project has no GitHub remote (origin).").font(.callout).foregroundStyle(.secondary)
                }
                if let ghError, repo != nil { Label(ghError, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange) }
            } else {
                Text(target == .ios ? "Xcode and Flutter on this Mac archive, sign and upload."
                                    : "Flutter on this Mac builds the \(githubOnly ? "APK" : "app bundle") with your upload key.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
        .task { if onGitHub && repo == nil { await check() } }
        .onChange(of: onGitHub) {
            model.updateRecipe(appID: app.id) { r in
                switch target {
                case .ios: r.buildOn = onGitHub ? "github" : nil
                case .android: r.androidBuildOn = onGitHub ? "github" : nil
                case .windows, .windowsMSIX: break
                }
            }
            if onGitHub && repo == nil { Task { await check() } }
        }
        .onChange(of: [ghUser != nil, workflowOK, secretsOK]) { ready = ghUser != nil && workflowOK && secretsOK }
        .onChange(of: directDownload) { wroteWorkflow = nil }
        .alert("Replace \(target.workflowFile)?", isPresented: $confirmReplace) {
            Button("Replace") { writeWorkflow() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The project already has this file. Release Desk writes it again, without any changes you made to it. Git still has the committed one.")
        }
        .alert("Set the repository's secrets?", isPresented: $confirmSecrets) {
            Button("Set secrets") { Task { await setSecrets() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            let where_ = privacy ? "the repository" : repo?.fullName ?? "the repository"
            switch target {
            case .ios: Text("Release Desk puts this team's App Store Connect key into \(where_)'s Actions secrets with the GitHub CLI. Anyone who can change its workflows can then use the key.")
            case .android: Text("Release Desk puts the upload keystore and its passwords from android/key.properties into \(where_)'s Actions secrets with the GitHub CLI. Anyone who can change its workflows can then sign with it.")
            case .windows: Text("Release Desk puts this Partner Center client (tenant ID, seller ID, client ID and secret) into \(where_)'s Actions secrets with the GitHub CLI. Anyone who can change its workflows can then publish to the Store.")
            case .windowsMSIX: EmptyView()
            }
        }
    }

    @ViewBuilder
    private func checkRow<Accessory: View>(ok: Bool, title: String, hint: String?, sensitiveTitle: Bool = false,
                                           @ViewBuilder accessory: () -> Accessory) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? Palette.mint : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout).sensitive(sensitiveTitle ? 5 : 0)
                if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            accessory()
        }
    }

    private func check() async {
        ghBusy = true
        ghError = nil
        defer { ghBusy = false }
        if repo == nil { repo = await GitHubRepo.detect(link.url) }
        guard let repo else { return }
        do {
            ghUser = try await model.github.login()
            if checksWorkflow {
                siblings = try await SiblingRepo.detect(link.url, repo: repo)
                ghWorkflowText = try await model.github.file(repo, path: ".github/workflows/\(target.workflowFile)")
            }
            ghWorkflow = try await model.github.hasWorkflow(repo, file: target.workflowFile)
            if !target.secretNames.isEmpty { ghSecrets = try await model.github.secretsPresent(repo) }
        } catch {
            ghError = error.localizedDescription
        }
        if flutterVersion == nil, let out = try? await Shell.capture("flutter", ["--version", "--machine"], cwd: link.url),
           let start = out.firstIndex(of: "{"), let json = try? JSONDecoder().decode(JSONValue.self, from: Data(out[start...].utf8)) {
            flutterVersion = json["frameworkVersion"].string
        }
    }

    private func writeWorkflow() {
        guard let repo, let file = workflowPath, !checksWorkflow || siblings != nil else { return }
        let yaml = target.yaml(projectDir: repo.projectDir, recipe: link.recipe,
                               teamID: model.team(ofApp: app.id)?.teamID, flutterVersion: flutterVersion, siblings: siblings ?? [], directDownload: true)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try yaml.write(to: file, atomically: true, encoding: .utf8)
            wroteWorkflow = file
        } catch {
            ghError = error.localizedDescription
        }
    }

    private func setSecrets() async {
        guard let repo else { return }
        ghBusy = true
        defer { ghBusy = false }
        do {
            try await model.setCloudSecrets(appID: app.id, repo: repo, target: target, projectRoot: link.url)
            ghSecrets = try await model.github.secretsPresent(repo)
        } catch {
            ghError = error.localizedDescription
        }
    }
}
