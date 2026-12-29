import Foundation

/// Signs a Mac app with the Developer ID certificate on this Mac, for a team
/// whose API key may not use the certificates Apple keeps in the cloud.
public enum DeveloperID {
    /// The SHA-1 of the team's Developer ID Application certificate in `output`
    /// of `security find-identity -v -p codesigning`.
    static func identity(in output: String, team: String?) -> String? {
        output.split(separator: "\n").first { line in
            line.contains("\"Developer ID Application: ") && (team.map { line.contains("(\($0))\"") } ?? true)
        }.flatMap { firstMatch(#"\b([0-9A-F]{40})\b"#, in: String($0)) }
    }

    public static func identity(team: String?) async -> String? {
        guard let out = try? await Shell.capture("/usr/bin/security", ["find-identity", "-v", "-p", "codesigning"]) else { return nil }
        return identity(in: out, team: team)
    }

    /// The entitlements a signature without a provisioning profile can carry.
    /// macOS stops an app that claims any of the others.
    static func withoutProfile(_ all: [String: Any]) -> (kept: [String: Any], dropped: [String]) {
        let kept = all.filter { $0.key.hasPrefix("com.apple.security.") && $0.key != "com.apple.security.get-task-allow" }
        // These two only name the app and its team.
        let names: Set<String> = ["com.apple.application-identifier", "com.apple.developer.team-identifier", "com.apple.security.get-task-allow"]
        return (kept, all.keys.filter { kept[$0] == nil && !names.contains($0) }.sorted())
    }

    /// Everything in the app that has its own signature, the innermost first.
    static func nestedCode(in app: URL) -> [URL] {
        let bundles: Set<String> = ["framework", "appex", "xpc", "app", "bundle", "dylib", "so"]
        var found: [URL] = []
        let all = FileManager.default.enumerator(at: app, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isExecutableKey])
        while let url = all?.nextObject() as? URL {
            guard let v = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .isExecutableKey]), v.isSymbolicLink != true else { continue }
            if bundles.contains(url.pathExtension) {
                // A folder of plain files, like most resource bundles, is sealed by the app itself.
                if url.pathExtension != "bundle" || FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/MacOS").path) { found.append(url) }
            } else if v.isRegularFile == true, v.isExecutable == true, isMachO(url), !isMainExecutable(url) {
                found.append(url)
            }
        }
        return found.sorted { $0.pathComponents.count > $1.pathComponents.count }
    }

    /// A bundle's own program is signed with the bundle.
    private static func isMainExecutable(_ url: URL) -> Bool {
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent == "MacOS" else { return false }
        let info = NSDictionary(contentsOf: folder.deletingLastPathComponent().appendingPathComponent("Info.plist"))
        return info?["CFBundleExecutable"] as? String == url.lastPathComponent
    }

    private static func isMachO(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 4), d.count == 4 else { return false }
        return [[0xCF, 0xFA, 0xED, 0xFE], [0xCA, 0xFE, 0xBA, 0xBE]].contains(Array(d).map(Int.init))
    }

    static func entitlements(of code: URL) async -> [String: Any] {
        guard let xml = try? await Shell.capture("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", code.path]),
              let start = xml.range(of: "<?xml"), let end = xml.range(of: "</plist>") else { return [:] }
        return (try? PropertyListSerialization.propertyList(from: Data(xml[start.lowerBound..<end.upperBound].utf8), format: nil) as? [String: Any]) ?? [:]
    }

    /// Signs `app` in place for Apple's notary, and returns the entitlements that had to go.
    public static func sign(_ app: URL, identity: String) async throws -> [String] {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("ReleaseDesk-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        var dropped = Set<String>()
        for (i, code) in (nestedCode(in: app) + [app]).enumerated() {
            try Task.checkCancellation()
            // Read before signing: the new signature replaces them.
            let (kept, gone) = withoutProfile(await entitlements(of: code))
            dropped.formUnion(gone)
            // The App Store or development profile doesn't fit this certificate.
            for profile in ["Contents/embedded.provisionprofile", "embedded.provisionprofile"] {
                let file = code.appendingPathComponent(profile)
                if fm.fileExists(atPath: file.path) { try fm.removeItem(at: file) }
            }
            var args = ["--force", "--options", "runtime", "--timestamp", "--sign", identity]
            if !kept.isEmpty {
                let plist = work.appendingPathComponent("\(i).plist")
                try PropertyListSerialization.data(fromPropertyList: kept, format: .xml, options: 0).write(to: plist)
                args += ["--entitlements", plist.path]
            }
            _ = try await Shell.capture("/usr/bin/codesign", args + [code.path])
        }
        _ = try await Shell.capture("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path])
        return dropped.sorted()
    }
}
