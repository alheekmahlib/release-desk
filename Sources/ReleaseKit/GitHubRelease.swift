import Foundation

/// One GitHub release per version, shared by every platform's build of it.
public struct GitHubRelease: Sendable, Hashable {
    public struct Asset: Sendable, Hashable {
        public let id: Int
        public let name: String
        /// GitHub leaves a half-sent file as "starter".
        public let uploaded: Bool
        public let url: String
    }

    public let id: Int
    public let tag: String
    public let body: String
    public let url: String
    public let assets: [Asset]

    init(_ j: JSONValue) {
        id = j["id"].int ?? 0
        tag = j["tag_name"].string ?? ""
        body = j["body"].string ?? ""
        url = j["html_url"].string ?? ""
        assets = j["assets"].array.map {
            Asset(id: $0["id"].int ?? 0, name: $0["name"].string ?? "", uploaded: $0["state"].string == "uploaded", url: $0["browser_download_url"].string ?? "")
        }
    }

    /// The tag of a version's release. The build number stays out of it: each
    /// platform counts its own.
    public static func tag(for version: String) -> String { "v\(version)" }

    /// Whether `tag` stands for `version`: v5.7.0, 5.7.0 or v5.7.0+139.
    public static func matches(_ tag: String, version: String) -> Bool {
        let bare = tag.lowercased().hasPrefix("v") ? String(tag.dropFirst()) : tag
        return bare.split(separator: "+", maxSplits: 1).first.map(String.init) == version
    }

    /// The version's release among `tags`: its own tag first, then one with a build number.
    static func best(_ releases: [GitHubRelease], version: String) -> GitHubRelease? {
        let found = releases.filter { matches($0.tag, version: version) }
        return found.first { $0.tag == tag(for: version) } ?? found.first
    }

    /// The release's text: every language's What's new, one after the other.
    public static func body(from notes: [String: String]) -> String {
        var texts: [String] = []
        for (_, text) in notes.sorted(by: { $0.key < $1.key }) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty, !texts.contains(t) { texts.append(t) }
        }
        return texts.joined(separator: "\n\n---\n\n")
    }
}

/// The file a build adds to its version's GitHub release.
public enum ReleaseFile: String, Sendable {
    case apk, macApp, windowsZip, ipa

    /// The file for this kind of build; nil when the build leaves nothing on this Mac.
    public static func of(_ platform: Platform, cloud: CloudTarget?) -> ReleaseFile? {
        switch (platform, cloud) {
        case (.android, _): .apk
        case (.macos, _): .macApp
        case (.windows, .windowsMSIX): .windowsZip
        case (.ios, nil): .ipa
        default: nil
        }
    }

    /// The name on GitHub, the same for every build so that a new one replaces the last.
    public func name(project: String, arch: String = "universal") -> String {
        switch self {
        case .apk: "\(project)-android.apk"
        case .macApp: "\(project)-macos-\(arch).zip"
        case .windowsZip: "\(project)-windows-x64.zip"
        case .ipa: "\(project)-ios.ipa"
        }
    }

    /// What the names of this platform's files start with, whatever the processor.
    public func stem(project: String) -> String {
        self == .macApp ? "\(project)-macos" : (name(project: project) as NSString).deletingPathExtension
    }
}

extension GitHubClient {
    /// Whether the signed-in user can add releases to the repository.
    public func canPush(_ repo: GitHubRepo) async throws -> Bool {
        try await send("GET", "/repos/\(repo.fullName)")["permissions"]["push"].bool == true
    }

    /// The version's release, drafts included, or nil when there is none yet.
    public func release(_ repo: GitHubRepo, version: String) async throws -> GitHubRelease? {
        let list = try await send("GET", "/repos/\(repo.fullName)/releases?per_page=100")
        return GitHubRelease.best(list.array.map(GitHubRelease.init), version: version)
    }

    func hasCommit(_ repo: GitHubRepo, _ sha: String) async -> Bool {
        (try? await send("GET", "/repos/\(repo.fullName)/commits/\(sha)")) != nil
    }

    /// Finds the version's release or makes it. A release without text gets `body`.
    func findOrCreateRelease(_ repo: GitHubRepo, version: String, body: String, commit: String?) async throws -> (release: GitHubRelease, created: Bool) {
        if let found = try await release(repo, version: version) {
            guard found.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !body.isEmpty else { return (found, false) }
            return (GitHubRelease(try await send("PATCH", "/repos/\(repo.fullName)/releases/\(found.id)", body: ["body": .string(body)])), false)
        }
        let tag = GitHubRelease.tag(for: version)
        var fields: [String: JSONValue] = ["tag_name": .string(tag), "name": .string(tag), "body": .string(body), "make_latest": .string("legacy")]
        if let commit { fields["target_commitish"] = .string(commit) }
        do {
            return (GitHubRelease(try await send("POST", "/repos/\(repo.fullName)/releases", body: .object(fields))), true)
        } catch let e as ReleaseError where e.httpStatus == 422 {
            // Another platform's run of this version may have made it a moment ago.
            if let found = try await release(repo, version: version) { return (found, false) }
            throw e
        }
    }

    /// Adds `file` to the release as `name`. A file already there under that
    /// name stays until the new one is up. Then `stem`'s other files go too: a
    /// Mac build for other processors replaces the last one. Returns the download address.
    func upload(_ file: URL, as name: String, stem: String? = nil, to release: GitHubRelease, repo: GitHubRepo,
                progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        let base = "/repos/\(repo.fullName)/releases"
        let assets = GitHubRelease(try await send("GET", "\(base)/\(release.id)")).assets
        let old = assets.first { $0.name == name && $0.uploaded }
        let target = old == nil ? name : "new-\(name)"
        for a in assets where a.name == target { try await send("DELETE", "\(base)/assets/\(a.id)") }

        let query = target.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))) ?? target
        var req = URLRequest(url: URL(string: "https://uploads.github.com\(base)/\(release.id)/assets?name=\(query)")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 600
        req.setValue("Bearer \(try await authToken())", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await session.upload(for: req, fromFile: file, delegate: UploadProgress(progress))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
        guard (200..<300).contains(status), let id = json["id"].int else {
            throw ReleaseError.api(status: status, path: "github.com\(base)", messages: [json["message"].string ?? "GitHub didn't take \(name)"])
        }
        if let stem {
            for a in assets where a.name.hasPrefix(stem) && a.name != name && a.name != target { try await send("DELETE", "\(base)/assets/\(a.id)") }
        }
        guard let old else { return json["browser_download_url"].string ?? release.url }
        try await send("DELETE", "\(base)/assets/\(old.id)")
        return try await send("PATCH", "\(base)/assets/\(id)", body: ["name": .string(name)])["browser_download_url"].string ?? release.url
    }
}

private final class UploadProgress: NSObject, URLSessionTaskDelegate {
    let report: @Sendable (Double) -> Void
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { report(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
    }
}
