import AppKit
import SwiftUI

/// The fields of a mailto: link (RFC 6068).
struct MailtoLink {
    let raw: String
    var to: [String] = []
    var cc: [String] = []
    var bcc: [String] = []
    var subject = ""
    var body = ""

    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "mailto",
              let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        raw = url.absoluteString
        to = Self.addresses(c.path)
        for item in c.queryItems ?? [] {
            let value = item.value ?? ""
            switch item.name.lowercased() {
            case "to": to += Self.addresses(value)
            case "cc": cc += Self.addresses(value)
            case "bcc": bcc += Self.addresses(value)
            case "subject": subject = value
            case "body": body = value
            default: break
            }
        }
    }

    /// A clipboard string that is a mailto: link or a bare address.
    static func fromClipboard(_ s: String) -> URL? {
        if s.lowercased().hasPrefix("mailto:") { return URL(string: s) }
        guard s.contains("@"), !s.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        return URL(string: "mailto:" + s)
    }

    func composeURL(_ template: String) -> URL? {
        let values = ["to": to.joined(separator: ","), "cc": cc.joined(separator: ","), "bcc": bcc.joined(separator: ","),
                      "subject": subject, "body": body, "mailto": raw]
        var s = template
        for (key, value) in values {
            s = s.replacingOccurrences(of: "{\(key)}", with: value.addingPercentEncoding(withAllowedCharacters: Self.unreserved) ?? "")
        }
        return URL(string: s)
    }

    func open(with account: MailAccount) {
        guard let url = composeURL(account.compose) else { NSSound.beep(); return }
        if account.copyAddress == true { copyRecipients() }
        Launcher.open(url, in: account.target)
    }

    func copyRecipients() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(to.joined(separator: ", "), forType: .string)
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~@")

    private static func addresses(_ s: String) -> [String] {
        s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

final class MailPickerModel: ObservableObject {
    let request: LinkRequest
    let mail: MailtoLink
    let accounts: [MailAccount]
    let warnings: [String]
    private let profiles: [ChromeProfile]
    @Published var copied = false
    @Published var hovered: Int?
    var onFinish: (MailAccount?) -> Void = { _ in }

    init(request: LinkRequest, mail: MailtoLink, accounts: [MailAccount], profiles: [ChromeProfile], warnings: [String]) {
        self.request = request
        self.mail = mail
        self.accounts = accounts
        self.profiles = profiles
        self.warnings = warnings
    }

    /// The account's browser as a picker choice, for its avatar.
    func choice(for account: MailAccount) -> Choice {
        let t = account.target
        if t.app == Target.chromeID {
            let dir = t.profile.map { ChromeProfiles.directory(for: $0, in: profiles) }
            return .chrome(profiles.first { $0.dir == dir })
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t.app) else { return .chrome(nil) }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return .browser(BrowserApp(bundleID: t.app, name: name, url: url, privateFlag: nil))
    }

    func subtitle(for account: MailAccount) -> String {
        if let s = account.subtitle { return s }
        if case .chrome(let p?) = choice(for: account), !p.email.isEmpty { return p.email }
        return " "
    }

    func copy() {
        mail.copyRecipients()
        copied = true
    }
}

final class MailPickerController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var model: MailPickerModel?
    private var monitor: Any?
    private var queue: [LinkRequest] = []

    func show(_ request: LinkRequest) {
        queue.append(request)
        if let panel {
            panel.makeKeyAndOrderFront(nil)
        } else {
            presentNext()
        }
    }

    private func presentNext() {
        guard !queue.isEmpty else { return }
        let request = queue.removeFirst()
        guard let mail = MailtoLink(request.url) else { return presentNext() }

        var warnings: [String] = []
        var accounts: [MailAccount] = []
        switch ConfigStore.load() {
        case .success(let c): accounts = c.mail ?? []
        case .failure(let e): warnings.append("Config error: \(e.localizedDescription)")
        }
        if accounts.isEmpty && warnings.isEmpty {
            warnings.append("No mail accounts yet. Add them under \"mail\" in the config.")
        }

        let model = MailPickerModel(request: request, mail: mail, accounts: accounts,
                                    profiles: (try? ChromeProfiles.load()) ?? [], warnings: warnings)
        model.onFinish = { [weak self] in self?.finish($0) }
        self.model = model

        let panel = makePickerPanel(NSHostingView(rootView: MailPickerView(model: model)), delegate: self)
        self.panel = panel
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] in self?.handleKey($0) ?? $0 }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard let model else { return event }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53: // esc
            finish(nil)
        case 8 where mods.contains(.command): // ⌘C
            model.copy()
        default:
            guard let n = digitKeys[event.keyCode], n <= model.accounts.count, mods.isEmpty else { return event }
            finish(model.accounts[n - 1])
        }
        return nil
    }

    private func finish(_ account: MailAccount?) {
        guard panel != nil, let mail = model?.mail else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let p = panel
        panel = nil
        model = nil
        p?.close()
        if let account { mail.open(with: account) }
        presentNext()
    }

    func windowWillClose(_ notification: Notification) {
        finish(nil)
    }
}

// MARK: - Views

struct MailPickerView: View {
    @ObservedObject var model: MailPickerModel

    private var columns: Int { min(max(model.accounts.count, 3), 6) }

    var body: some View {
        VStack(spacing: 0) {
            header
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cardWidth), spacing: cardSpacing), count: columns), spacing: cardSpacing) {
                ForEach(Array(model.accounts.enumerated()), id: \.offset) { i, account in
                    MailCard(index: i + 1, name: account.name, subtitle: model.subtitle(for: account),
                             choice: model.choice(for: account), copiesAddress: account.copyAddress == true,
                             hover: model.hovered == i, onHover: { model.hovered = $0 ? i : nil }) { model.onFinish(account) }
                }
            }
            .padding(.top, 26)
            Text("1–9 write · ⌘C copy address · esc cancel")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.top, 22)
        }
        .padding(.horizontal, 32)
        .padding(.top, 36)
        .padding(.bottom, 18)
        .frame(width: CGFloat(columns) * (cardWidth + cardSpacing) + 64)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(spacing: 10) {
            if let icon = model.request.source?.icon {
                Image(nsImage: icon).resizable().frame(width: 40, height: 40)
            } else {
                Image(systemName: "envelope.circle.fill").font(.system(size: 36)).foregroundStyle(Color.accentColor)
            }
            Text(model.mail.to.isEmpty ? "New email in…" : "Write to \(model.mail.to.joined(separator: ", ")) in…")
                .font(.system(size: 21))
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if !model.mail.subject.isEmpty {
                Text(model.mail.subject).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 6) {
                if let name = model.request.source?.localizedName { Text("from \(name)") }
                if model.copied { Text("· copied").foregroundStyle(.green) }
            }
            .font(.system(size: 12))
            .foregroundStyle(.tertiary)
            ForEach(model.warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
        }
    }
}

struct MailCard: View {
    let index: Int
    let name: String
    let subtitle: String
    let choice: Choice
    let copiesAddress: Bool
    let hover: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                ChoiceAvatar(choice: choice)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 10)
            .frame(width: cardWidth, height: 170)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(hover ? 0.10 : 0.045)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover(perform: onHover)
        .overlay(alignment: .topLeading) {
            Text("\(index)").font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.tertiary).padding(9)
        }
        .overlay(alignment: .topTrailing) {
            if copiesAddress {
                Image(systemName: "doc.on.clipboard").font(.system(size: 11)).foregroundStyle(.secondary).padding(7)
                    .help("Copies the address; paste it into the new message")
            }
        }
    }
}
