import ReleaseKit
import SwiftUI

/// Builds for a version's GitHub release alone: pick a project and its
/// platforms, and no store is asked or changed. The Ship screens add to the
/// same release while they ship to a store.
struct GitHubReleasesView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("githubReleaseProject") private var chosen = ""

    /// The linked project folders, each once.
    private var paths: [String] {
        var seen = Set<String>()
        return model.workspace.links.map(\.path).filter { seen.insert($0).inserted }.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    }
    private var path: String? { paths.contains(chosen) ? chosen : paths.first }

    private func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }

    var body: some View {
        if let path {
            GitHubReleaseComposer(path: path) {
                if paths.count > 1 {
                    Picker("Project", selection: Binding(get: { path }, set: { chosen = $0 })) {
                        ForEach(paths, id: \.self) { Text(name($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize().sensitive()
                }
            }
            .id(path)
        } else {
            ContentUnavailableView("No projects yet", systemImage: StepID.githubRelease.symbol,
                                   description: Text("Open an app, choose Ship, and pick its Flutter project. It is then listed here."))
        }
    }
}

private struct GitHubReleaseComposer<Picker: View>: View {
    let path: String
    @ViewBuilder var picker: () -> Picker

    @Environment(AppModel.self) private var model
    @State private var project: FlutterProject?
    @State private var loadError: String?
    @State private var version = ""
    @State private var build = 1
    @State private var dartDefineFile = ""
    @State private var selected: Set<Platform> = []
    @State private var hasMSIX = false
    @State private var hasWindows = false

    @State private var target: GitHubRepo?
    @State private var release: GitHubRelease?
    @State private var problem: String?
    @State private var checks = 0

    @State private var notes: [String: String] = [:]
    @State private var locales = ["ar", "en-US"]
    @State private var androidOnGitHub = false
    @State private var androidRepo: GitHubRepo?
    @State private var androidReady = false
    @State private var windowsOnGitHub = true
    @State private var windowsRepo: GitHubRepo?
    @State private var windowsReady = false
    @State private var confirming = false
    @State private var launchError: String?

    private struct Lookup: Equatable { let version: String, again: Int }

    private var root: URL { URL(fileURLWithPath: path) }
    private var links: [ProjectLink] { model.workspace.links.filter { $0.path == path } }
    private var apps: [ASCApp] { links.compactMap { model.app($0.appID) } }
    private var runs: [ReleaseRun] { model.runs.filter { $0.plan.githubOnly && $0.plan.projectRoot.path == root.path }.reversed() }
    private var finishedRuns: Int { runs.filter { $0.phase == .succeeded }.count }
    private var draftKey: String { "github." + path }
    /// The text belongs to one version, so the next one starts without it.
    private var notesKey: String { draftKey + " " + (project?.version ?? "") }

    /// The store app that lends a build its name, icon and, for Apple, its signing key.
    private func app(for platform: Platform) -> ASCApp? {
        let apple = apps.filter { $0.store == .apple }
        switch platform {
        case .android: return apps.first { $0.isPlay } ?? apps.first { $0.store == .huawei } ?? apps.first
        case .windows: return apps.first { $0.store == .microsoft } ?? apps.first
        case .macos: return apple.first { $0.bundleID == project?.macosBundleID } ?? apple.first
        case .ios: return apple.first { $0.bundleID == project?.iosBundleID } ?? apple.first
        }
    }

    private func link(for platform: Platform) -> ProjectLink? {
        app(for: platform).flatMap { a in links.first { $0.appID == a.id } }
    }

    private var platforms: [Platform] {
        guard let project else { return [] }
        return [project.androidPackage != nil ? .android : nil, hasWindows ? .windows : nil,
                project.macosBundleID != nil ? .macos : nil, project.iosBundleID != nil ? .ios : nil].compactMap { $0 }
    }

    /// Why a platform can't be built here now.
    private func obstacle(_ platform: Platform) -> String? {
        if app(for: platform) == nil {
            return platform.isApple ? "Needs this app's App Store Connect team, whose key signs it." : "None of this project's store apps is loaded yet."
        }
        if platform == .windows, !hasMSIX { return "pubspec.yaml has no msix_config yet. Add it from the app's Microsoft Store Ship screen." }
        return nil
    }

    /// This Mac can't sign the APK; a GitHub build signs it with the repository's secrets.
    private var lacksUploadKey: Bool { !androidOnGitHub && project?.hasUploadKey == false }

    private func isBusy(_ platform: Platform) -> Bool {
        runs.contains { $0.plan.platform == platform && ($0.phase == .running || $0.phase == .ready) }
    }

    private func file(_ platform: Platform) -> ReleaseFile {
        switch platform {
        case .android: .apk
        case .windows: .windowsZip
        case .macos: .macApp
        case .ios: .ipa
        }
    }

    private func about(_ platform: Platform) -> String {
        switch platform {
        case .android: "An APK signed with your upload key"
        case .windows: "The app in a zip, to unpack and run"
        case .macos: "Signed with Developer ID and notarized by Apple"
        case .ios: "Only kept there: nobody can install an App Store IPA from GitHub"
        }
    }

    private var picked: [Platform] { platforms.filter { selected.contains($0) && obstacle($0) == nil && !isBusy($0) } }
    private var needsText: Bool { release.map { $0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? true }
    private var ready: Bool {
        !picked.isEmpty && target != nil && !version.isEmpty && build > 0
            && (!picked.contains(.android) || (androidOnGitHub ? androidReady : !lacksUploadKey))
            && (!picked.contains(.windows) || windowsReady)
    }
    private var tag: String { release?.tag ?? GitHubRelease.tag(for: version) }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if let loadError { Label(loadError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).card() }
                    if !runs.isEmpty { runsCard }
                    HStack(alignment: .top, spacing: 20) {
                        VStack(spacing: 20) {
                            releaseCard
                            platformsCard
                            if platforms.contains(.android), selected.contains(.android), let app = app(for: .android), let link = link(for: .android) {
                                CloudBuildCard(app: app, link: link, target: .android, directDownload: true, githubOnly: true, onGitHub: $androidOnGitHub, repo: $androidRepo, ready: $androidReady)
                            }
                            if platforms.contains(.windows), selected.contains(.windows), hasMSIX, let app = app(for: .windows), let link = link(for: .windows) {
                                CloudBuildCard(app: app, link: link, target: .windowsMSIX, dartDefines: dartDefineFile.trimmedOrNil != nil, directDownload: true, githubOnly: true,
                                               onGitHub: $windowsOnGitHub, repo: $windowsRepo, ready: $windowsReady)
                            }
                        }
                        .frame(width: 420)
                        VStack(spacing: 20) {
                            if needsText {
                                NotesEditor(title: "What's new", symbol: "text.bubble.fill", limit: 5000, available: StoreLanguages.play,
                                            locales: $locales, notes: $notes, footer: "The text of the release on GitHub, one language after the other.")
                            } else if let release {
                                textCard(release)
                            }
                        }
                    }
                }
                .padding(.horizontal, 32).padding(.top, 26).padding(.bottom, 120)
            }
            launchBar
        }
        .background(alignment: .top) { AmbientGlow(url: apps.first.flatMap { model.iconURL($0.id) }, intensity: 0.45).frame(height: 460) }
        .task { await load() }
        .task(id: Lookup(version: version, again: checks + finishedRuns)) { await look() }
        .onChange(of: notes) { Drafts.save(notes, for: notesKey) }
        .onChange(of: selected) { old, new in
            UserDefaults.standard.set(new.map(\.rawValue).sorted(), forKey: "platforms." + draftKey)
            // The card of a platform that comes back checks everything again.
            if old.contains(.android), !new.contains(.android) { androidRepo = nil; androidReady = false }
            if old.contains(.windows), !new.contains(.windows) { windowsRepo = nil; windowsReady = false }
        }
        .alert("Add \(counted(picked.count, "build")) to \(tag) on GitHub?", isPresented: $confirming) {
            Button("Build and add") { launch() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(picked.map(\.title).joined(separator: ", ")) \(version) (\(build)). Everyone who can see the repository can download them as soon as each is ready. No store is changed.")
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            if let app = apps.first { AppIcon(url: model.iconURL(app.id, size: 256), name: app.name, size: 64).sensitive(10) }
            VStack(alignment: .leading, spacing: 4) {
                Text("GitHub releases").font(.system(size: 28, weight: .bold, design: .rounded))
                HStack(spacing: 8) {
                    picker()
                    Chip(text: (path as NSString).abbreviatingWithTildeInPath, symbol: "folder", mono: true, sensitive: true)
                    if let p = project { Chip(text: "pubspec \(p.version)+\(p.buildNumber)", symbol: "doc.text", mono: true) }
                }
            }
            Spacer()
        }
    }

    private var runsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("This session", systemImage: "bolt.fill").font(.headline)
            ForEach(runs) { run in
                Button { model.route = .run(run.id) } label: { MiniRun(run: run).contentShape(.rect) }.buttonStyle(.plain)
            }
        }
        .card()
    }

    private var releaseCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Release", systemImage: "number").font(.headline)
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Version").font(.caption).foregroundStyle(.secondary)
                    TextField("1.0.0", text: $version).textFieldStyle(.plain)
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Build").font(.caption).foregroundStyle(.secondary)
                    TextField("1", value: $build, format: .number.grouping(.never)).textFieldStyle(.plain)
                        .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                }
                .frame(width: 120)
            }
            caption("The same numbers as in the stores are fine. pubspec.yaml stays as it is.")
            Divider()
            if let problem {
                HStack(alignment: .top) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button { checks += 1 } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.borderless).help("Check again")
                }
            } else if let target {
                HStack(spacing: 6) {
                    Text(tag).font(.callout.monospaced().weight(.semibold))
                    Text(target.fullName).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).sensitive()
                    Spacer()
                    if let release, let url = URL(string: release.url) {
                        Link(destination: url) { Image(systemName: "arrow.up.right.square") }.help("Open the release on GitHub")
                    }
                }
                if let release {
                    caption(release.assets.isEmpty ? "The release has no files yet." : "In it now: \(release.assets.map(\.name).joined(separator: ", ")).").sensitive(4)
                } else {
                    caption("No release for \(version) yet. The first build that is ready makes it, and the others join it.")
                }
            } else {
                HStack { ProgressView().controlSize(.small); Text("Looking at the releases…").foregroundStyle(.secondary) }
            }
            Divider()
            DartDefineField(path: $dartDefineFile, root: project?.root, cloud: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var platformsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Builds to add", systemImage: "square.stack.3d.up").font(.headline)
            ForEach(platforms, id: \.self) { p in
                let blocked = obstacle(p)
                Toggle(isOn: Binding(get: { selected.contains(p) && blocked == nil },
                                     set: { on in withAnimation(.snappy) { if on { selected.insert(p) } else { selected.remove(p) } } })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.title)
                        Text(blocked ?? (isBusy(p) ? "Building now" : about(p) + (isInRelease(p) ? ". Replaces the one in the release." : ".")))
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .disabled(blocked != nil || isBusy(p))
            }
            if picked.contains(.android), lacksUploadKey {
                Label("The project has no android/key.properties with its upload key. Add it, or build Android on GitHub.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if picked.contains(.windows) || (picked.contains(.android) && androidOnGitHub) {
                caption("GitHub builds what is pushed to the default branch, not the files on this Mac.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func textCard(_ release: GitHubRelease) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("What's new", systemImage: "text.bubble.fill").font(.headline)
            ScrollView { Text(release.body).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 320).sensitive(5)
            caption("The release already has its text, and new builds leave it as it is. Edit it on GitHub.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var launchBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(picked.isEmpty ? "Nothing chosen" : picked.map(\.title).joined(separator: ", ")).font(.headline)
                Text("Build → \(version.isEmpty ? "GitHub release" : tag). No store is changed.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let launchError { Text(launchError).font(.caption).foregroundStyle(Palette.ember).lineLimit(2) }
            Button { confirming = true } label: {
                Label("Build and add", systemImage: StepID.githubRelease.symbol).font(.headline).padding(.horizontal, 18).padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .disabled(!ready)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 26).padding(.bottom, 18)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func isInRelease(_ platform: Platform) -> Bool {
        guard let release, let project else { return false }
        return release.assets.contains { $0.name.hasPrefix(file(platform).stem(project: project.name)) }
    }

    private func load() async {
        let p: FlutterProject
        do { p = try FlutterProject.inspect(root) } catch {
            loadError = error.localizedDescription
            return
        }
        hasWindows = FileManager.default.fileExists(atPath: root.appendingPathComponent("windows").path)
        hasMSIX = (try? String(contentsOf: p.pubspec, encoding: .utf8))?.contains("msix_config:") == true
        project = p
        version = p.version
        build = p.buildNumber
        dartDefineFile = links.compactMap { $0.recipe.dartDefineFile?.trimmedOrNil }.first ?? ""
        androidOnGitHub = links.contains { $0.recipe.androidBuildOn == "github" }
        if let saved = UserDefaults.standard.stringArray(forKey: "platforms." + draftKey) {
            selected = Set(saved.compactMap(Platform.init(rawValue:)))
        } else {
            selected = [.android, .windows, .macos]
        }
        notes = Drafts.load(for: notesKey)
        guard notes.isEmpty, let play = links.first(where: { $0.appID.isPlay })?.appID else { return }
        // What Google Play already says about this version.
        if model.apps[play]?.detailed != true { await model.refresh(appID: play) }
        let found = (model.apps[play]?.tracks ?? []).sorted { $0.order > $1.order }.flatMap(\.releases)
            .first { !$0.notes.isEmpty && ($0.maxCode == p.buildNumber || $0.name.split(whereSeparator: { " ()+".contains($0) }).contains(Substring(p.version))) }
        if let found, notes.isEmpty {
            notes = found.notes
            locales = found.notes.keys.sorted()
        }
    }

    private func look() async {
        target = nil
        release = nil
        problem = nil
        guard !version.isEmpty else { return }
        // Wait until the version is typed.
        try? await Task.sleep(for: .milliseconds(400))
        if Task.isCancelled { return }
        do {
            let found = try await model.github.releaseTarget(root, version: version)
            if Task.isCancelled { return }
            release = found.release
            target = found.repo
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func launch() {
        guard let project, let target else { return }
        launchError = nil
        let text = notes.notes(in: locales)
        for platform in picked {
            guard let app = app(for: platform) else { continue }
            var recipe = link(for: platform)?.recipe ?? IOSRecipe()
            recipe.dartDefineFile = dartDefineFile.trimmedOrNil
            var plan = ReleasePlan(app: app, projectRoot: project.root, version: version, build: build, recipe: recipe,
                                   teamID: platform.isApple ? model.team(ofApp: app.id)?.teamID : nil, groups: [], whatsNew: text,
                                   submitForReview: false, rehearsal: false)
            plan.platform = platform
            plan.appStoreNotes = text
            plan.githubRelease = target
            plan.githubOnly = true
            if platform == .windows, let windowsRepo { plan.cloud = CloudBuild(repo: windowsRepo, target: .windowsMSIX) }
            if platform == .android, androidOnGitHub, let androidRepo { plan.cloud = CloudBuild(repo: androidRepo, target: .android) }
            do { _ = try model.launch(plan) } catch { launchError = "\(platform.title): \(error.localizedDescription)" }
        }
    }
}
