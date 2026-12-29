import Foundation

/// A repository the project takes a package from by path (`path: ../package`).
/// A GitHub runner only gets the project's own repository, so the workflow has
/// to check these out next to it.
public struct SiblingRepo: Sendable, Hashable {
    /// owner/name on GitHub.
    public let fullName: String
    /// Its folder, relative to the folder that holds the project's repository.
    public let folder: String

    public init(fullName: String, folder: String) {
        self.fullName = fullName
        self.folder = folder
    }

    /// Paths outside the project folder in pubspec.yaml or pubspec.lock. The
    /// lock file also has the ones that come through another package.
    public static func outsidePaths(in text: String) -> [String] {
        var found: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("path:") else { continue }
            var value = t.dropFirst("path:".count).trimmingCharacters(in: .whitespaces)
            if let comment = value.range(of: " #") { value = value[..<comment.lowerBound].trimmingCharacters(in: .whitespaces) }
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if value.hasPrefix("../"), !found.contains(value) { found.append(value) }
        }
        return found
    }

    /// The repositories outside the project's own that its packages come from.
    /// Throws when a runner could not get one of them.
    public static func detect(_ projectRoot: URL, repo: GitHubRepo) async throws -> [SiblingRepo] {
        let text = ["pubspec.yaml", "pubspec.lock"]
            .compactMap { try? String(contentsOf: projectRoot.appendingPathComponent($0), encoding: .utf8) }
            .joined(separator: "\n")
        let top = folder(projectRoot, above: repo.projectDir)
        let parent = top.deletingLastPathComponent().path
        var found: [SiblingRepo] = []
        for path in outsidePaths(in: text) {
            let url = projectRoot.appendingPathComponent(path).standardizedFileURL
            if url.path == top.path || url.path.hasPrefix(top.path + "/") { continue }
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw ReleaseError.precondition("The project takes a package from \(path), which is not on this Mac.")
            }
            guard let r = await GitHubRepo.detect(url) else {
                throw ReleaseError.precondition("The project takes a package from \(path), which has no GitHub remote (origin), so a GitHub runner can't get it.")
            }
            let theirs = folder(url, above: r.projectDir).path
            guard theirs.hasPrefix(parent + "/") else {
                throw ReleaseError.precondition("The project takes a package from \(path). A GitHub runner can only place it next to the project's repository, not higher up.")
            }
            let sibling = SiblingRepo(fullName: r.fullName, folder: String(theirs.dropFirst(parent.count + 1)))
            if !found.contains(sibling) { found.append(sibling) }
        }
        return found
    }

    /// The repository's folder, given a folder in it and that folder's path in the repository.
    private static func folder(_ url: URL, above projectDir: String) -> URL {
        var u = url.standardizedFileURL
        if projectDir != "." { for _ in projectDir.split(separator: "/") { u.deleteLastPathComponent() } }
        return u
    }
}
