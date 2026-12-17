import Foundation

/// The entitlements file of each app extension target, so the ad-hoc pre-sign
/// can give every `.appex` its own entitlements.
///
/// Cloud signing at export keeps the entitlements of the archive's existing
/// signature. An extension pre-signed without them is exported without them: a
/// widget loses its App Group and can no longer read what the app shares with it.
public enum ExtensionEntitlements {
    /// Maps a product name such as `Widget.appex` to its absolute entitlements
    /// path, from `xcodebuild -showBuildSettings -json` output. Targets with no
    /// `CODE_SIGN_ENTITLEMENTS` are left out. Text around the JSON (warnings on
    /// the same stream) is ignored.
    public static func parse(_ output: String) -> [String: URL] {
        guard let start = output.firstIndex(of: "["), let end = output.lastIndex(of: "]"), start < end,
              let data = String(output[start...end]).data(using: .utf8),
              let targets = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [:] }
        var map: [String: URL] = [:]
        for target in targets {
            guard let settings = target["buildSettings"] as? [String: Any],
                  let product = settings["FULL_PRODUCT_NAME"] as? String, product.hasSuffix(".appex"),
                  let entitlements = settings["CODE_SIGN_ENTITLEMENTS"] as? String, !entitlements.isEmpty
            else { continue }
            let base = URL(fileURLWithPath: settings["SRCROOT"] as? String ?? "/")
            map[product] = entitlements.hasPrefix("/")
                ? URL(fileURLWithPath: entitlements)
                : base.appendingPathComponent(entitlements)
        }
        return map
    }

    /// Reads the Release settings of every target in `ios/Runner.xcodeproj`.
    public static func load(projectRoot: URL) async throws -> [String: URL] {
        let project = projectRoot.appendingPathComponent("ios/Runner.xcodeproj")
        let output = try await Shell.capture("/usr/bin/xcrun", [
            "xcodebuild", "-project", project.path, "-alltargets",
            "-configuration", "Release", "-showBuildSettings", "-json",
        ], cwd: projectRoot)
        return parse(output)
    }
}
