import AppKit
import os

/// `log stream --predicate 'subsystem == "cz.bedrnik.LinkRouter"'`
let log = Logger(subsystem: "cz.bedrnik.LinkRouter", category: "open")

struct ChromeProfile: Identifiable {
    let dir: String
    let name: String
    let email: String
    let initial: String
    let picture: NSImage?
    let color: NSColor
    let managed: Bool
    var id: String { dir }
}

enum ChromeProfiles {
    static let root = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Google/Chrome")

    /// Profiles last read from Chrome. Reading Chrome's data needs a macOS permission that ad-hoc
    /// rebuilds lose, and every blocked read posts a "data access blocked" notification, so the cache comes first.
    static let cacheFile = ConfigStore.dir.appendingPathComponent("profiles-cache.json")
    static let pictureDir = ConfigStore.dir.appendingPathComponent("profile-pictures")

    private struct CacheEntry: Codable {
        var dir, name, email, initial: String
        var color: [Double]?
        var managed: Bool?
    }

    /// Cached profiles. Reads Chrome's `Local State` only when there's no cache yet or `refresh` is set,
    /// falling back to the cache if that read fails.
    static func load(refresh: Bool = false) throws -> [ChromeProfile] {
        if !refresh, let cached = loadCache() { return cached }
        do {
            let profiles = try loadLocalState()
            saveCache(profiles)
            return profiles
        } catch {
            log.error("can't read Chrome profiles: \(error.localizedDescription, privacy: .public)")
            if let cached = loadCache() { return cached }
            throw error
        }
    }

    private static func loadCache() -> [ChromeProfile]? {
        guard let data = try? Data(contentsOf: cacheFile),
              let entries = try? JSONDecoder().decode([CacheEntry].self, from: data), !entries.isEmpty else { return nil }
        return entries.map { e in
            let c = e.color ?? []
            return ChromeProfile(
                dir: e.dir, name: e.name, email: e.email, initial: e.initial,
                picture: NSImage(contentsOf: pictureDir.appendingPathComponent(e.dir + ".png")),
                color: c.count == 3 ? NSColor(srgbRed: c[0], green: c[1], blue: c[2], alpha: 1) : color(nil),
                managed: e.managed ?? false)
        }
    }

    private static func saveCache(_ profiles: [ChromeProfile]) {
        try? FileManager.default.createDirectory(at: pictureDir, withIntermediateDirectories: true)
        let entries = profiles.map { p -> CacheEntry in
            let rgb = p.color.usingColorSpace(.sRGB).map { [Double($0.redComponent), Double($0.greenComponent), Double($0.blueComponent)] }
            let png = pictureDir.appendingPathComponent(p.dir + ".png")
            if let tiff = p.picture?.tiffRepresentation, let data = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                try? data.write(to: png, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: png)
            }
            return CacheEntry(dir: p.dir, name: p.name, email: p.email, initial: p.initial, color: rgb, managed: p.managed)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(entries) { try? data.write(to: cacheFile, options: .atomic) }
    }

    /// Profiles from Chrome's `Local State`, sorted by name like Chrome's own picker.
    private static func loadLocalState() throws -> [ChromeProfile] {
        let data = try Data(contentsOf: root.appendingPathComponent("Local State"))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let cache = (json?["profile"] as? [String: Any])?["info_cache"] as? [String: [String: Any]] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return cache.compactMap { dir, info -> ChromeProfile? in
            let path = root.appendingPathComponent(dir)
            guard FileManager.default.fileExists(atPath: path.path),
                  info["is_omitted_from_profile_list"] as? Bool != true else { return nil }
            let name = info["name"] as? String ?? dir
            let given = info["gaia_given_name"] as? String ?? ""
            let domain = info["hosted_domain"] as? String ?? ""
            return ChromeProfile(
                dir: dir,
                name: name,
                email: info["user_name"] as? String ?? "",
                initial: String((given.isEmpty ? name : given).prefix(1)).uppercased(),
                picture: NSImage(contentsOf: path.appendingPathComponent("Google Profile Picture.png")),
                color: color(info["profile_highlight_color"] ?? info["default_avatar_fill_color"]),
                managed: !domain.isEmpty && domain != "NO_HOSTED_DOMAIN"
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Directory key for a config `profile` value, re-reading Chrome once if the cache doesn't know it.
    static func resolve(_ value: String) -> String? {
        for refresh in [false, true] {
            let profiles = (try? load(refresh: refresh)) ?? []
            if let p = profiles.first(where: { $0.dir == value || $0.name.caseInsensitiveCompare(value) == .orderedSame }) {
                return p.dir
            }
        }
        return value == "Default" || value.hasPrefix("Profile ") ? value : nil
    }

    /// Resolves a config `profile` value (directory key or display name) to a directory key.
    static func directory(for value: String, in profiles: [ChromeProfile]) -> String {
        profiles.first { $0.dir == value }?.dir
            ?? profiles.first { $0.name.caseInsensitiveCompare(value) == .orderedSame }?.dir
            ?? value
    }

    /// Chrome stores colors as signed 32-bit ARGB ints.
    private static func color(_ value: Any?) -> NSColor {
        guard let n = value as? Int else { return NSColor(red: 0.10, green: 0.30, blue: 0.55, alpha: 1) }
        let v = UInt32(truncatingIfNeeded: n)
        return NSColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

/// A non-Chrome browser offered in the picker.
struct BrowserApp: Identifiable {
    let bundleID: String
    let name: String
    let url: URL
    /// Command-line flag for a private window, if the browser has one we can pass.
    let privateFlag: String?
    var id: String { bundleID }
    var icon: NSImage { NSWorkspace.shared.icon(forFile: url.path) }
}

enum Browsers {
    /// `newWindow`: arguments that make a running browser open a new window when there's no link.
    /// Firefox opens one for an empty handoff. Safari has no flag and gets an Apple Event instead (see `Launcher`).
    private static let known: [(id: String, privateFlag: String?, newWindow: [String]?)] = [
        ("com.apple.Safari", nil, nil),
        ("org.mozilla.firefoxdeveloperedition", "-private-window", []),
        ("org.mozilla.firefox", "-private-window", []),
        ("com.brave.Browser", "--incognito", ["--new-window"]),
        ("com.microsoft.edgemac", "--inprivate", ["--new-window"]),
    ]

    static func installed(hidden: [String]) -> [BrowserApp] {
        known.compactMap { entry in
            guard !hidden.contains(entry.id),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: entry.id) else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return BrowserApp(bundleID: entry.id, name: name, url: url, privateFlag: entry.privateFlag)
        }
    }

    static func privateFlag(for bundleID: String) -> String? {
        known.first { $0.id == bundleID }?.privateFlag
    }

    static func newWindowArgs(for bundleID: String) -> [String]? {
        known.first { $0.id == bundleID }?.newWindow
    }
}

enum Launcher {
    /// Opens `url` in `target`, or a new window there when `url` is nil.
    static func open(_ url: URL?, in target: Target) {
        let ws = NSWorkspace.shared
        guard let appURL = ws.urlForApplication(withBundleIdentifier: target.app) else {
            return fail("\(target.app) is not installed.")
        }
        var args: [String]?
        if target.app == Target.chromeID {
            if target.guest == true {
                args = ["--guest"]
            } else {
                var a: [String] = []
                if let profile = target.profile {
                    // Chrome silently ignores a --profile-directory that doesn't exist, so the link would just vanish.
                    guard let dir = ChromeProfiles.resolve(profile) else {
                        return fail("Can't find the Chrome profile \"\(profile)\". If it's new, choose Reload Chrome Profiles "
                                    + "in the menu and allow access to Chrome's data. If macOS doesn't ask, run "
                                    + "`tccutil reset SystemPolicyAppDataDetailed cz.bedrnik.LinkRouter` first.")
                    }
                    a.append("--profile-directory=\(dir)")
                }
                if target.private == true { a.append("--incognito") }
                if url == nil { a.append("--new-window") }
                args = a
            }
        } else if target.private == true, let flag = Browsers.privateFlag(for: target.app) {
            args = [flag]
        } else if url == nil {
            args = Browsers.newWindowArgs(for: target.app)
        }

        log.info("open \(url?.absoluteString ?? "new window", privacy: .public) in \(target.app, privacy: .public) args=\(args ?? [], privacy: .public)")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let args {
            // Same as `open -na App --args ...`: a running browser receives the
            // arguments through its own single-instance handoff.
            config.arguments = args + (url.map { [$0.absoluteString] } ?? [])
            config.createsNewApplicationInstance = true
            ws.openApplication(at: appURL, configuration: config) { _, error in report(error) }
        } else if let url {
            ws.open([url], withApplicationAt: appURL, configuration: config) { _, error in report(error) }
        } else if target.app == safariID, !NSRunningApplication.runningApplications(withBundleIdentifier: safariID).isEmpty {
            newSafariWindow()
        } else {
            // A browser that isn't running opens a window as it launches.
            ws.openApplication(at: appURL, configuration: config) { _, error in report(error) }
        }
    }

    private static let safariID = "com.apple.Safari"

    /// Safari takes no command-line flags, so a running Safari is asked over Apple Events.
    /// macOS asks once (per build, as with Chrome's data) whether Link Router may control Safari.
    private static func newSafariWindow() {
        var error: NSDictionary?
        NSAppleScript(source: "tell application id \"\(safariID)\"\nmake new document\nactivate\nend tell")?
            .executeAndReturnError(&error)
        if let error {
            log.error("Safari new window failed: \(error, privacy: .public)")
            fail("Safari didn't open a new window: \(error[NSAppleScript.errorMessage] ?? "unknown error"). "
                 + "Allow Link Router to control Safari in System Settings → Privacy & Security → Automation.")
        }
    }

    private static func report(_ error: Error?) {
        guard let error else { return }
        log.error("open failed: \(error.localizedDescription, privacy: .public)")
        DispatchQueue.main.async { fail(error.localizedDescription) }
    }

    private static func fail(_ message: String) {
        let alert = NSAlert()
        alert.messageText = "Link Router couldn't open the link"
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}
