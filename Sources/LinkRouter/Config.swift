import Foundation

/// Where a link should open.
struct Target: Codable, Hashable {
    /// Bundle ID of the browser, e.g. "com.google.Chrome".
    var app: String
    /// Chrome profile: directory key ("Default", "Profile 2") or display name ("Work").
    var profile: String?
    /// Incognito / private window.
    var `private`: Bool?
    /// Chrome guest window.
    var guest: Bool?

    static let chromeID = "com.google.Chrome"
}

struct Rule: Codable {
    /// Host ("example.com" also matches subdomains), host+path glob ("github.com/org/*"),
    /// or regex on the full URL ("re:^https://example\\.com/").
    var match: String
    /// Only apply when the link came from this app (bundle ID).
    var sourceApp: String?
    var target: Target

    func matches(_ url: URL, source: String?) -> Bool {
        if let sourceApp, sourceApp != source { return false }
        return Pattern.matches(match, url)
    }
}

/// A webmail offered in the picker for mailto: links.
struct MailAccount: Codable, Hashable {
    var name: String
    /// Line under the name; defaults to the Chrome profile's email.
    var subtitle: String?
    /// Compose URL. {to} {cc} {bcc} {subject} {body} become the link's fields, {mailto} the whole link, all URL-encoded.
    var compose: String
    /// Also copy the recipients to the clipboard, for webmails whose compose URL can't take them.
    var copyAddress: Bool?
    var target: Target
}

struct Config: Codable {
    var rules: [Rule] = []
    /// Where unmatched links go. When nil, the picker is shown.
    var defaultTarget: Target?
    /// Bundle IDs of browsers to leave out of the picker.
    var hiddenApps: [String]?
    /// Webmails for mailto: links, in picker order.
    var mail: [MailAccount]?
    /// Global shortcut for the "new window" picker, e.g. "ctrl+opt+cmd+n". Read at launch only.
    var hotkey: String?

    func target(for url: URL, source: String?) -> Target? {
        rules.first { $0.matches(url, source: source) }?.target ?? defaultTarget
    }
}

enum Pattern {
    static func matches(_ pattern: String, _ url: URL) -> Bool {
        if pattern.hasPrefix("re:") {
            let s = url.absoluteString
            guard let re = try? NSRegularExpression(pattern: String(pattern.dropFirst(3)), options: .caseInsensitive) else { return false }
            return re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
        }
        guard let host = url.host?.lowercased() else { return false }
        guard let slash = pattern.firstIndex(of: "/") else { return hostMatches(pattern, host) }
        // "host/path/*": host part as above, path part as a glob.
        guard hostMatches(String(pattern[..<slash]), host) else { return false }
        let pathPattern = String(pattern[slash...])
        let path = url.path.isEmpty ? "/" : url.path
        if glob(pathPattern, path) { return true }
        // "github.com/org/*" should also match "github.com/org" itself.
        return pathPattern.hasSuffix("/*") && glob(String(pathPattern.dropLast(2)), path)
    }

    /// "example.com" matches the host and its subdomains; "*" globs; a leading "*." is optional.
    static func hostMatches(_ pattern: String, _ host: String) -> Bool {
        var p = pattern.lowercased()
        if p.hasPrefix("*.") { p.removeFirst(2) }
        if p.contains("*") { return glob(p, host) }
        return host == p || host.hasSuffix("." + p)
    }

    static func glob(_ pattern: String, _ text: String) -> Bool {
        let body = pattern.split(separator: "*", omittingEmptySubsequences: false)
            .map { NSRegularExpression.escapedPattern(for: String($0)) }
            .joined(separator: ".*")
        return text.range(of: "^" + body + "$", options: [.regularExpression, .caseInsensitive]) != nil
    }
}

enum ConfigStore {
    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/link-router")
    static let file = dir.appendingPathComponent("config.json")

    static func load() -> Result<Config, Error> {
        ensureExists()
        return Result { try JSONDecoder().decode(Config.self, from: Data(contentsOf: file)) }
    }

    static func ensureExists() {
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data(starter.utf8).write(to: file)
    }

    /// Appends a rule, keeping any keys the user added by hand.
    static func append(_ rule: Rule) throws {
        var root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any] ?? [:]
        var rules = root["rules"] as? [Any] ?? []
        rules.append(try JSONSerialization.jsonObject(with: JSONEncoder().encode(rule)))
        root["rules"] = rules
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: file, options: .atomic)
    }

    static let starter = """
    {
      "defaultTarget": null,
      "hiddenApps": [],
      "rules": [],
      "mail": [
        { "name": "Gmail", "compose": "https://mail.google.com/mail/?view=cm&fs=1&to={to}&cc={cc}&bcc={bcc}&su={subject}&body={body}",
          "target": { "app": "com.google.Chrome" } }
      ]
    }

    """
}
