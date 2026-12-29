import ReleaseKit
import SwiftUI

/// The Ship screens' switch for adding a build to its version's GitHub release.
/// All platforms' builds of a version share one release.
struct GitHubReleaseCard: View {
    let link: ProjectLink
    let project: FlutterProject?
    let version: String
    /// nil when this kind of build leaves no file to add.
    let file: ReleaseFile?
    let rehearsal: Bool
    @Binding var isOn: Bool
    /// The repository to release in, set once GitHub says this user can.
    @Binding var repo: GitHubRepo?

    @Environment(AppModel.self) private var model
    @State private var release: GitHubRelease?
    @State private var problem: String?
    @State private var checking = false

    private struct Lookup: Equatable { let on: Bool, version: String }

    private var fileName: String {
        guard let file else { return "" }
        let name = file.name(project: project?.name ?? "app")
        // The processor is only known once the Mac app is built.
        return file == .macApp ? name.replacingOccurrences(of: "-universal", with: "") : name
    }

    private var about: String {
        switch file {
        case .apk: "Also builds an APK signed with your upload key, which people can install without a store."
        case .windowsZip: "Also zips the Windows app, which people can unpack and run. The MSIX isn't added: only the Store can sign it."
        case .macApp: "Signs the same archive again with Developer ID and has Apple notarize it, so it opens after a download. Adds a few minutes."
        case .ipa: "The IPA is signed for the App Store, so nobody can install it from GitHub. It is only kept there."
        case nil: "This kind of build leaves no file on this Mac to add to a GitHub release."
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("GitHub release", systemImage: StepID.githubRelease.symbol).font(.headline)
                    caption("One release per version, with every platform's build in it.")
                }
                Spacer()
                Toggle("GitHub release", isOn: $isOn.animation(.snappy)).toggleStyle(.switch).labelsHidden().disabled(file == nil)
            }
            if file == nil {
                caption(about)
            } else if isOn {
                if checking && release == nil && repo == nil {
                    HStack { ProgressView().controlSize(.small); Text("Looking at the releases…").foregroundStyle(.secondary) }
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let repo {
                    status(repo)
                }
                caption(about)
                if rehearsal { caption("A rehearsal adds nothing to the release.") }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task(id: Lookup(on: isOn && file != nil, version: version)) { await check() }
    }

    @ViewBuilder
    private func status(_ repo: GitHubRepo) -> some View {
        HStack(spacing: 6) {
            Text(release?.tag ?? GitHubRelease.tag(for: version)).font(.callout.monospaced().weight(.semibold))
            Text(repo.fullName).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).sensitive()
            Spacer()
            if let release, let url = URL(string: release.url) {
                Link(destination: url) { Image(systemName: "arrow.up.right.square") }.help("Open the release on GitHub")
            }
        }
        if let release {
            let others = release.assets.map(\.name).filter { !$0.hasPrefix(fileStem) }
            caption("\(others.count == release.assets.count ? "Adds" : "Replaces") \(fileName)." + (others.isEmpty ? "" : " Already there: \(others.joined(separator: ", ")).")).sensitive(4)
        } else {
            caption("Makes the release with \(fileName) and What's new as its text. Later builds of \(version) join it.").sensitive(4)
        }
    }

    private var fileStem: String { file?.stem(project: project?.name ?? "app") ?? "" }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func check() async {
        repo = nil
        release = nil
        problem = nil
        guard isOn, file != nil, !version.isEmpty else { return }
        checking = true
        defer { checking = false }
        // Wait until the version is typed.
        try? await Task.sleep(for: .milliseconds(400))
        if Task.isCancelled { return }
        do {
            let target = try await model.github.releaseTarget(link.url, version: version)
            if Task.isCancelled { return }
            release = target.release
            repo = target.repo
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }
}

extension GitHubClient {
    /// The project's repository, where this user can add releases, and the version's release if there is one.
    func releaseTarget(_ folder: URL, version: String) async throws -> (repo: GitHubRepo, release: GitHubRelease?) {
        guard let repo = await GitHubRepo.detect(folder) else { throw ReleaseError.precondition("This project has no GitHub remote (origin).") }
        guard try await canPush(repo) else { throw ReleaseError.precondition("Your GitHub user can't add releases to \(repo.fullName).") }
        return (repo, try await release(repo, version: version))
    }
}
