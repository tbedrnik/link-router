import AppKit
import SwiftUI

struct LinkRequest {
    let url: URL
    let source: NSRunningApplication?
}

enum Choice: Identifiable {
    case chrome(ChromeProfile?)  // nil = Chrome without a specific profile (profiles unreadable)
    case guest
    case browser(BrowserApp)

    var id: String {
        switch self {
        case .chrome(let p): return "chrome:" + (p?.dir ?? "")
        case .guest: return "chrome:guest"
        case .browser(let b): return b.bundleID
        }
    }

    var supportsPrivate: Bool {
        switch self {
        case .chrome: return true
        case .guest: return false
        case .browser(let b): return b.privateFlag != nil
        }
    }

    func target(incognito: Bool) -> Target {
        switch self {
        case .chrome(let p): return Target(app: Target.chromeID, profile: p?.name, private: incognito ? true : nil)
        case .guest: return Target(app: Target.chromeID, guest: true)
        case .browser(let b): return Target(app: b.bundleID, private: incognito ? true : nil)
        }
    }
}

final class PickerModel: ObservableObject {
    /// nil when there's no link and the picker opens a new window.
    let request: LinkRequest?
    let choices: [Choice]
    let warnings: [String]
    let hostLabels: [String]
    let pathSegments: [String]
    @Published var remember = false {
        didSet { if remember && rulePattern.isEmpty { rulePattern = host } }
    }
    @Published var rulePattern = ""
    @Published var copied = false
    @Published var hovered: String?
    var onFinish: (Target?) -> Void = { _ in }

    init(request: LinkRequest?, choices: [Choice], warnings: [String]) {
        self.request = request
        self.choices = choices
        self.warnings = warnings
        hostLabels = (request?.url.host ?? "").split(separator: ".").map(String.init)
        pathSegments = (request?.url.path ?? "").split(separator: "/").map(String.init)
    }

    /// Default rule: the host without "www." (rules also match subdomains).
    var host: String {
        guard let url = request?.url else { return "" }
        let h = url.host ?? url.absoluteString
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    func pick(_ choice: Choice, incognito: Bool = false) {
        finish(choice.target(incognito: incognito && choice.supportsPrivate))
    }

    func copy() {
        guard let url = request?.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
    }

    // MARK: Rule built by clicking the URL

    private var patternHost: String {
        String((rulePattern.isEmpty ? host : rulePattern).prefix { $0 != "/" })
    }

    private var patternPath: String {
        rulePattern.firstIndex(of: "/").map { String(rulePattern[$0...]) } ?? ""
    }

    /// Index of the first host label covered by the rule, if the rule's host is a suffix of this URL's host.
    private var hostStart: Int? {
        hostLabels.indices.first { hostLabels[$0...].joined(separator: ".").caseInsensitiveCompare(patternHost) == .orderedSame }
    }

    func isHostSelected(_ i: Int) -> Bool {
        guard remember, let start = hostStart else { return false }
        return i >= start
    }

    func isPathSelected(_ j: Int) -> Bool {
        guard remember else { return false }
        let segs = patternPath.split(separator: "/").map(String.init).filter { $0 != "*" }
        guard j < segs.count else { return false }
        return (0...j).allSatisfy { segs[$0].caseInsensitiveCompare(pathSegments[$0]) == .orderedSame }
    }

    /// Clicking a host label makes the rule cover that label and everything to its right
    /// (never less than the last two labels). Clicking the current start again turns "remember" off.
    func selectHost(from i: Int) {
        let start = min(i, max(hostLabels.count - 2, 0))
        if remember, patternPath.isEmpty, hostStart == start {
            remember = false
            return
        }
        rulePattern = hostLabels[start...].joined(separator: ".") + patternPath
        remember = true
    }

    /// Clicking a path segment makes the rule cover everything under it ("host/a/b/*").
    /// Clicking the last selected segment again drops the path part.
    func selectPath(through j: Int) {
        let path = "/" + pathSegments[...j].joined(separator: "/") + "/*"
        if remember, patternPath == path {
            rulePattern = patternHost
        } else {
            rulePattern = patternHost + path
            remember = true
        }
    }

    private func finish(_ target: Target) {
        let pattern = rulePattern.trimmingCharacters(in: .whitespaces)
        if remember {
            do {
                try ConfigStore.append(Rule(match: pattern.isEmpty ? host : pattern, target: target))
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn't save the rule"
                alert.informativeText = "\(ConfigStore.file.path): \(error.localizedDescription)"
                alert.runModal()
            }
        }
        onFinish(target)
    }
}

// MARK: - Window

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// A floating titleless panel sized to `hosting`, centered a bit above the middle of the screen with the mouse.
func makePickerPanel(_ hosting: NSView, delegate: NSWindowDelegate) -> NSPanel {
    // Non-activating like Spotlight: it takes keys even when macOS doesn't activate the app (e.g. when opened
    // from the menu bar), and it mustn't hide on deactivation, which NSPanel does by default.
    let panel = KeyPanel(contentRect: NSRect(origin: .zero, size: hosting.fittingSize),
                         styleMask: [.titled, .closable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.hidesOnDeactivate = false
    panel.contentView = hosting
    panel.titlebarAppearsTransparent = true
    panel.titleVisibility = .hidden
    panel.isMovableByWindowBackground = true
    panel.level = .floating
    panel.isReleasedWhenClosed = false
    panel.delegate = delegate
    panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
    panel.standardWindowButton(.zoomButton)?.isHidden = true
    panel.setContentSize(hosting.fittingSize)

    let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    if let f = screen?.visibleFrame {
        panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2 + f.height * 0.08))
    }
    return panel
}

/// Key codes are physical positions, so the digit row works on any layout (Czech included).
let digitKeys: [UInt16: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9]

final class PickerController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var model: PickerModel?
    private var monitor: Any?
    private var queue: [LinkRequest?] = []

    /// Shows the picker for `request`, or for a new window when it's nil.
    func show(_ request: LinkRequest?) {
        // Pressing the new-window shortcut again just brings the picker back instead of queueing another.
        let newWindowPending = (panel != nil && model?.request == nil) || queue.contains { $0 == nil }
        if request != nil || !newWindowPending { queue.append(request) }
        if let panel {
            panel.makeKeyAndOrderFront(nil)
        } else {
            presentNext()
        }
    }

    private func presentNext() {
        guard !queue.isEmpty else { return }
        let request = queue.removeFirst()

        var warnings: [String] = []
        let config: Config
        switch ConfigStore.load() {
        case .success(let c): config = c
        case .failure(let e):
            config = Config()
            warnings.append("Config error, rules ignored: \(e.localizedDescription)")
        }

        var choices: [Choice]
        do {
            choices = try ChromeProfiles.load().map { .chrome($0) }
        } catch {
            choices = [.chrome(nil)]
            warnings.append("Can't read Chrome profiles (\(error.localizedDescription)). Give Link Router Full Disk Access in System Settings → Privacy & Security.")
        }
        choices.append(.guest)
        choices += Browsers.installed(hidden: config.hiddenApps ?? []).map { .browser($0) }

        let model = PickerModel(request: request, choices: choices, warnings: warnings)
        model.onFinish = { [weak self] target in self?.finish(request, target) }
        self.model = model

        let panel = makePickerPanel(NSHostingView(rootView: PickerView(model: model)), delegate: self)
        self.panel = panel
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] in self?.handleKey($0) ?? $0 }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard let model, let panel else { return event }
        // While the rule field is being edited, keys belong to it; esc / return just leave the field.
        if panel.firstResponder is NSTextView {
            guard event.keyCode == 53 || event.keyCode == 36 else { return event }
            panel.makeFirstResponder(nil)
            return nil
        }
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53: // esc
            finish(model.request, nil)
        case 8 where mods.contains(.command) && model.request != nil: // ⌘C
            model.copy()
        case 5 where mods.isEmpty: // G
            model.pick(.guest)
        case 15 where mods.isEmpty && model.request != nil: // R
            model.remember.toggle()
        default:
            guard let n = digitKeys[event.keyCode], n <= model.choices.count,
                  mods.subtracting(.shift).isEmpty else { return event }
            model.pick(model.choices[n - 1], incognito: mods.contains(.shift))
        }
        return nil
    }

    private func finish(_ request: LinkRequest?, _ target: Target?) {
        guard panel != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        let p = panel
        panel = nil
        model = nil
        p?.close()
        if let target { Launcher.open(request?.url, in: target) }
        presentNext()
    }

    func windowWillClose(_ notification: Notification) {
        if let model { finish(model.request, nil) }
    }
}

// MARK: - Views

let cardWidth: CGFloat = 140
let cardSpacing: CGFloat = 14

struct PickerView: View {
    @ObservedObject var model: PickerModel

    private var columns: Int { min(max(model.choices.count, 3), 6) }

    var body: some View {
        VStack(spacing: 0) {
            header
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(cardWidth), spacing: cardSpacing), count: columns), spacing: cardSpacing) {
                ForEach(Array(model.choices.enumerated()), id: \.element.id) { i, choice in
                    ChoiceCard(index: i + 1, choice: choice, hover: model.hovered == choice.id,
                               onHover: { model.hovered = $0 ? choice.id : nil }) { model.pick(choice, incognito: $0) }
                }
            }
            .padding(.top, 26)
            if model.request != nil { ruleBar.padding(.top, 26) }
            Text(model.request == nil ? "1–9 open · ⇧ private · G guest · esc cancel"
                                      : "1–9 open · ⇧ private · G guest · R remember · ⌘C copy · esc cancel")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .padding(.top, 16)
        }
        .padding(.horizontal, 32)
        .padding(.top, 36)
        .padding(.bottom, 18)
        .frame(width: CGFloat(columns) * (cardWidth + cardSpacing) + 64)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(spacing: 10) {
            if let request = model.request {
                if let icon = request.source?.icon {
                    Image(nsImage: icon).resizable().frame(width: 40, height: 40)
                } else {
                    Image(systemName: "link.circle.fill").font(.system(size: 36)).foregroundStyle(Color.accentColor)
                }
                Text("Open \(model.host) in…").font(.system(size: 21))
                URLSegmentsView(model: model)
                    .help(request.url.absoluteString)
                HStack(spacing: 6) {
                    if let name = request.source?.localizedName { Text("from \(name)") }
                    if model.copied { Text("· copied").foregroundStyle(.green) }
                }
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
            } else {
                Image(systemName: "macwindow.badge.plus").font(.system(size: 32)).foregroundStyle(Color.accentColor)
                Text("New window in…").font(.system(size: 21))
            }
            ForEach(model.warnings, id: \.self) { w in
                Label(w, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
        }
    }

    private var ruleBar: some View {
        HStack(spacing: 10) {
            Toggle("Always open", isOn: $model.remember).toggleStyle(.checkbox)
            TextField("rule", text: $model.rulePattern)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 300)
                .disabled(!model.remember)
            Text(model.remember ? "here, then pick where" : "click parts of the URL above to build a rule")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }
}

/// The URL split into clickable host labels and path segments that shape the rule.
struct URLSegmentsView: View {
    @ObservedObject var model: PickerModel

    private enum Token: Hashable {
        case text(String)
        case host(Int)
        case path(Int)
    }

    private var tokens: [Token] {
        guard let url = model.request?.url else { return [] }
        var t: [Token] = [.text((url.scheme ?? "") + "://")]
        for i in model.hostLabels.indices {
            if i > 0 { t.append(.text(".")) }
            t.append(.host(i))
        }
        if let port = url.port { t.append(.text(":\(port)")) }
        for j in model.pathSegments.indices {
            t.append(.text("/"))
            t.append(.path(j))
        }
        if let q = url.query, !q.isEmpty { t.append(.text("?" + Self.shorten(q, 30))) }
        if let f = url.fragment, !f.isEmpty { t.append(.text("#" + Self.shorten(f, 20))) }
        return t
    }

    var body: some View {
        FlowLayout {
            ForEach(Array(tokens.enumerated()), id: \.offset) { _, token in
                switch token {
                case .text(let s):
                    Text(s).foregroundStyle(.tertiary)
                case .host(let i):
                    segment(model.hostLabels[i], selected: model.isHostSelected(i)) { model.selectHost(from: i) }
                case .path(let j):
                    segment(Self.shorten(model.pathSegments[j], 32), selected: model.isPathSelected(j)) { model.selectPath(through: j) }
                }
            }
        }
        .font(.system(size: 13, design: .monospaced))
        .frame(maxWidth: 680)
    }

    private func segment(_ text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text)
                .padding(.horizontal, 3)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(selected ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.04)))
                .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.8))
        }
        .buttonStyle(.plain)
    }

    private static func shorten(_ s: String, _ max: Int) -> String {
        guard s.count > max else { return s }
        return s.prefix(max / 2 - 1) + "…" + s.suffix(max / 2 - 1)
    }
}

/// Lays children out left to right, wrapping to new rows, each row centered.
struct FlowLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(for: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.map(\.height).reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(for: subviews, width: bounds.width) {
            var x = bounds.minX + (bounds.width - row.width) / 2
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width
            }
            y += row.height
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func rows(for subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for i in subviews.indices {
            let size = subviews[i].sizeThatFits(.unspecified)
            if rows[rows.count - 1].width + size.width > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            rows[rows.count - 1].indices.append(i)
            rows[rows.count - 1].width += size.width
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}

struct ChoiceCard: View {
    let index: Int
    let choice: Choice
    let hover: Bool
    let onHover: (Bool) -> Void
    let action: (_ incognito: Bool) -> Void

    var body: some View {
        Button { action(false) } label: {
            VStack(spacing: 12) {
                Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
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
            if choice.supportsPrivate {
                Button { action(true) } label: {
                    Image(systemName: "eyeglasses").font(.system(size: 11)).padding(7).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(privateHelp)
            }
        }
    }

    private var title: String {
        switch choice {
        case .chrome(let p): return p?.name ?? "Google Chrome"
        case .guest: return "Guest"
        case .browser(let b): return b.name
        }
    }

    private var subtitle: String {
        switch choice {
        case .chrome(let p): return p.map { $0.email.isEmpty ? "Chrome" : $0.email } ?? "Last used profile"
        case .guest: return "Chrome"
        case .browser: return " "
        }
    }

    private var privateHelp: String {
        if case .chrome = choice { return "Open in Incognito (⇧\(index))" }
        return "Open in a private window (⇧\(index))"
    }
}

/// Profile picture, initial, or app icon for a choice.
struct ChoiceAvatar: View {
    let choice: Choice

    var body: some View {
        switch choice {
        case .chrome(let p?):
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let pic = p.picture {
                        Image(nsImage: pic).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Color(nsColor: p.color)
                            Text(p.initial).font(.system(size: 32)).foregroundStyle(.white)
                        }
                    }
                }
                .frame(width: 70, height: 70)
                .clipShape(Circle())
                if p.managed {
                    Image(systemName: "building.2")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                        .overlay(Circle().stroke(Color.primary.opacity(0.12)))
                        .offset(x: 3, y: 2)
                }
            }
        case .guest:
            ZStack {
                Circle().fill(Color.primary.opacity(0.08))
                Image(systemName: "person.fill").font(.system(size: 30)).foregroundStyle(.secondary)
            }
            .frame(width: 70, height: 70)
        case .chrome(nil):
            appIcon(NSWorkspace.shared.urlForApplication(withBundleIdentifier: Target.chromeID).map { NSWorkspace.shared.icon(forFile: $0.path) })
        case .browser(let b):
            appIcon(b.icon)
        }
    }

    private func appIcon(_ image: NSImage?) -> some View {
        Group {
            if let image { Image(nsImage: image).resizable() } else { Image(systemName: "globe").resizable() }
        }
        .frame(width: 70, height: 70)
    }
}
