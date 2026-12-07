import AppKit

// CLI helpers for checking rules without clicking links:
//   LinkRouter --match <url> [--source <bundle-id>]
//   LinkRouter --profiles
//   LinkRouter --compose <mailto-link>
let args = CommandLine.arguments
if let i = args.firstIndex(of: "--compose"), i + 1 < args.count, let url = URL(string: args[i + 1]),
   let mail = MailtoLink(url) {
    guard case .success(let config) = ConfigStore.load() else { print("config error"); exit(1) }
    for a in config.mail ?? [] {
        print("\(a.name) → \(mail.composeURL(a.compose)?.absoluteString ?? "invalid URL") [\(a.target.profile ?? a.target.app)]")
    }
    exit(0)
}
if let i = args.firstIndex(of: "--match"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
    let source = args.firstIndex(of: "--source").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
    switch ConfigStore.load() {
    case .failure(let e):
        print("config error: \(e)")
        exit(1)
    case .success(let config):
        if let t = config.target(for: url, source: source) {
            print("→ \(t.app) profile=\(t.profile ?? "-") private=\(t.private ?? false) guest=\(t.guest ?? false)")
        } else {
            print("→ picker")
        }
    }
    exit(0)
}
if args.contains("--profiles") {
    do {
        for p in try ChromeProfiles.load() { print("\(p.dir)\t\(p.name)\t\(p.email)") }
    } catch {
        print("can't read Chrome profiles: \(error.localizedDescription)")
        exit(1)
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
