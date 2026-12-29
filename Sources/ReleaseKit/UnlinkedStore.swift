import Foundation

/// A Microsoft Store app of a Partner Center account that Release Desk can't
/// sign in to (individual accounts often can't add a Microsoft Entra app).
/// Its values are copied from Partner Center → Product identity; Release Desk
/// builds the MSIX with them and the person uploads it.
public struct UnlinkedStoreApp: Codable, Identifiable, Hashable, Sendable {
    /// The Store ID, like 9NBLGGH4R315.
    public var storeID: String
    public var name: String
    /// Package/Identity/Name
    public var identityName: String
    /// Package/Identity/Publisher, like CN=XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX
    public var publisher: String
    /// Package/Properties/PublisherDisplayName
    public var publisherDisplayName: String

    public var id: String { storeID }
    public var appID: String { StoreProvider.microsoft.appPrefix + storeID }

    public init(storeID: String, name: String, identityName: String, publisher: String, publisherDisplayName: String) {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        self.storeID = clean(storeID).uppercased()
        self.name = clean(name)
        self.identityName = clean(identityName)
        self.publisher = clean(publisher)
        self.publisherDisplayName = clean(publisherDisplayName)
    }

    /// What is wrong with the values, or nil when they can be used.
    public var problem: String? {
        func matches(_ s: String, _ pattern: String) -> Bool { s.range(of: pattern, options: .regularExpression) != nil }
        if name.isEmpty { return "The app needs its name in the Store." }
        if !matches(storeID, "^[A-Z0-9]{12}$") { return "The Store ID has 12 letters and digits, like 9NBLGGH4R315." }
        if !matches(identityName, "^[a-zA-Z0-9.-]{3,50}$") { return "Package/Identity/Name has 3 to 50 letters, digits, periods and dashes." }
        if !matches(publisher, "^CN=.+") { return "Package/Identity/Publisher starts with CN=." }
        if publisherDisplayName.isEmpty { return "The app needs its PublisherDisplayName." }
        return nil
    }
}

/// `msix_config` in pubspec.yaml, which the msix package builds the Store package from.
public enum MSIXConfig {
    /// The version of the msix package added to a project that has none.
    public static let packageVersion = "^3.18.0"

    /// The keys that must match Partner Center, with the values they need.
    static func identity(of app: UnlinkedStoreApp) -> [(key: String, value: String)] {
        [("display_name", app.name), ("publisher_display_name", app.publisherDisplayName),
         ("identity_name", app.identityName), ("publisher", app.publisher)]
    }

    /// A top-level value of `msix_config`, without its quotes; nil when it isn't there.
    public static func value(_ key: String, in pubspec: String) -> String? {
        let lines = split(pubspec).lines
        guard let block = section("msix_config", in: lines), let i = index(of: key, in: lines, block: block) else { return nil }
        return unquoted(String(lines[i].drop { $0 != ":" }.dropFirst()))
    }

    /// What pubspec.yaml still lacks to build this app for the Store; empty when it is ready.
    /// A display name that differs is fine: Partner Center can hold several reserved names.
    public static func problems(in pubspec: String, for app: UnlinkedStoreApp) -> [String] {
        var out: [String] = []
        if !hasPackage(split(pubspec).lines) { out.append("the msix package is not in dev_dependencies") }
        guard section("msix_config", in: split(pubspec).lines) != nil else { return out + ["there is no msix_config"] }
        for (key, wanted) in identity(of: app) {
            let found = value(key, in: pubspec)
            if key == "display_name" ? (found ?? "").isEmpty : found != wanted {
                out.append((found ?? "").isEmpty ? "msix_config has no \(key)" : "\(key) is not the one in Partner Center")
            }
        }
        return out
    }

    /// pubspec.yaml with the msix package and this app's identity in it. Everything else stays as it was.
    public static func adding(_ app: UnlinkedStoreApp, to pubspec: String) throws -> String {
        var (lines, newline) = split(pubspec)
        if !hasPackage(lines) {
            if let dev = try header("dev_dependencies", in: lines) {
                lines.insert("\(indent(after: dev, in: lines))msix: \(packageVersion)", at: dev + 1)
            } else {
                append(["dev_dependencies:", "  msix: \(packageVersion)"], to: &lines)
            }
        }
        let wanted = identity(of: app).map { ($0.key, quoted($0.value)) } + [("store", "true")]
        if let start = try header("msix_config", in: lines) {
            let pad = indent(after: start, in: lines)
            var missing: [String] = []
            for (key, value) in wanted {
                if let i = index(of: key, in: lines, block: section("msix_config", in: lines)!) {
                    // Keep a display name the project already has; the rest must match Partner Center.
                    if key == "display_name", !(Self.value(key, in: lines.joined(separator: "\n")) ?? "").isEmpty { continue }
                    lines[i] = "\(pad)\(key): \(value)"
                } else {
                    missing.append("\(pad)\(key): \(value)")
                }
            }
            lines.insert(contentsOf: missing, at: start + 1)
        } else {
            append(["msix_config:"] + wanted.map { "  \($0.0): \($0.1)" }, to: &lines)
        }
        return lines.joined(separator: newline)
    }

    /// Whether `version` (x.y.z) can be a Store package version.
    public static func versionProblem(_ version: String) -> String? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, parts.allSatisfy({ $0.map { (0...65535).contains($0) } ?? false }) else {
            return "A Store version is three numbers up to 65535, like 1.4.0."
        }
        return parts[0] == 0 ? "The Store takes no version that starts with 0. Use 1.0.0 or higher." : nil
    }

    // MARK: - Lines of YAML

    private static func split(_ text: String) -> (lines: [String], newline: String) {
        let crlf = text.contains("\r\n")
        return (text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"), crlf ? "\r\n" : "\n")
    }

    private static func isTopLevel(_ line: String) -> Bool {
        guard let c = line.first else { return false }
        return c != " " && c != "\t" && c != "#"
    }

    /// The lines under a top-level key.
    private static func section(_ key: String, in lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return nil }
        let end = lines[(start + 1)...].firstIndex(where: isTopLevel) ?? lines.endIndex
        return (start + 1)..<end
    }

    /// The line of a top-level key whose values are on the lines under it.
    private static func header(_ key: String, in lines: [String]) throws -> Int? {
        guard let i = lines.firstIndex(where: { $0.hasPrefix(key + ":") }) else { return nil }
        let rest = lines[i].dropFirst(key.count + 1).trimmingCharacters(in: .whitespaces)
        guard rest.isEmpty || rest.hasPrefix("#") else {
            throw ReleaseError.precondition("pubspec.yaml has \(key) on one line. Put its values on their own lines, then try again.")
        }
        return i
    }

    /// The indentation of the first value under a top-level key.
    private static func indent(after header: Int, in lines: [String]) -> String {
        for line in lines[(header + 1)...] {
            if isTopLevel(line) { break }
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            return String(line.prefix { $0 == " " })
        }
        return "  "
    }

    /// The line of a key directly under a top-level key (not one nested deeper).
    private static func index(of key: String, in lines: [String], block: Range<Int>) -> Int? {
        let pad = indent(after: block.lowerBound - 1, in: lines)
        return block.first { lines[$0].hasPrefix("\(pad)\(key):") }
    }

    private static func hasPackage(_ lines: [String]) -> Bool {
        ["dev_dependencies", "dependencies"].contains { key in
            section(key, in: lines).map { index(of: "msix", in: lines, block: $0) != nil } ?? false
        }
    }

    private static func append(_ new: [String], to lines: inout [String]) {
        while lines.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeLast() }
        lines += [""] + new + [""]
    }

    static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func unquoted(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("\"") {
            var out = "", escaped = false
            for c in s.dropFirst() {
                if escaped { out.append(c); escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { break } else { out.append(c) }
            }
            return out
        }
        if s.hasPrefix("'") { return String(s.dropFirst().prefix { $0 != "'" }) }
        if s.hasPrefix("#") { return "" }
        return (s.range(of: " #").map { String(s[..<$0.lowerBound]) } ?? s).trimmingCharacters(in: .whitespaces)
    }
}
