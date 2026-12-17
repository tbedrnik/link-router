import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let picker = PickerController()
    private let mailPicker = MailPickerController()
    private var statusItem: NSStatusItem?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Registered before launch finishes so the URL that cold-launched the app is caught too.
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ConfigStore.ensureExists()
        setUpStatusItem(hotkey: registerHotkey())
    }

    /// The `hotkey` from the config, registered. It's only read here, so changing it needs a restart.
    private func registerHotkey() -> HotKey? {
        guard case .success(let config) = ConfigStore.load(), let spec = config.hotkey else { return nil }
        guard let hotkey = HotKey(spec), hotkey.register({ [weak self] in self?.picker.show(nil) }) else {
            let alert = NSAlert()
            alert.messageText = "Link Router can't use the shortcut \"\(spec)\""
            alert.informativeText = "Use modifiers (cmd, ctrl, opt, shift) and one key, such as \"ctrl+opt+cmd+n\". "
                + "macOS doesn't allow shortcuts whose only modifiers are opt or opt+shift."
            NSApp.activate()
            alert.runModal()
            return nil
        }
        return hotkey
    }

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string) else { return }
        let pid = event.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value
        let source = pid.flatMap { NSRunningApplication(processIdentifier: $0) }
        // Holding ⌥ while clicking a link always shows the picker, even if a rule matches.
        route(LinkRequest(url: url, source: source), forcePicker: NSEvent.modifierFlags.contains(.option))
    }

    private func route(_ request: LinkRequest, forcePicker: Bool) {
        if request.url.scheme?.lowercased() == "link-router" {
            runCommand(request.url)
        } else if request.url.scheme?.lowercased() == "mailto" {
            mailPicker.show(request)
        } else if !forcePicker, case .success(let config) = ConfigStore.load(),
           let target = config.target(for: request.url, source: request.source?.bundleIdentifier) {
            Launcher.open(request.url, in: target)
        } else {
            picker.show(request)
        }
    }

    /// `link-router://new` shows the picker for a new window. With `profile`, `app`, `private` or `guest`
    /// (same meaning as a rule's target) it opens that window directly. For launchers like Raycast.
    private func runCommand(_ url: URL) {
        guard url.host?.lowercased() == "new" else {
            log.error("unknown command \(url.absoluteString, privacy: .public)")
            NSSound.beep()
            return
        }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value.flatMap { $0.isEmpty ? nil : $0 } }
        // "private", "private=1" and "private=true" all count.
        func flag(_ name: String) -> Bool? {
            guard let item = items.first(where: { $0.name == name }) else { return nil }
            return ["", "1", "true", "yes"].contains((item.value ?? "").lowercased()) ? true : nil
        }
        let target = Target(app: value("app") ?? Target.chromeID, profile: value("profile"),
                            private: flag("private"), guest: flag("guest"))
        if value("app") == nil, target.profile == nil, target.private == nil, target.guest == nil {
            picker.show(nil)
        } else {
            Launcher.open(nil, in: target)
        }
    }

    // MARK: Menu bar

    private func setUpStatusItem(hotkey: HotKey?) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Link Router")
        let menu = NSMenu()
        let newWindow = menu.addItem(withTitle: "New Window…", action: #selector(showNewWindowPicker),
                                     keyEquivalent: hotkey?.keyEquivalent ?? "")
        newWindow.keyEquivalentModifierMask = hotkey?.modifiers ?? []
        newWindow.target = self
        menu.addItem(withTitle: "Open Link from Clipboard", action: #selector(openClipboard), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Edit Rules…", action: #selector(openConfig), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Reload Chrome Profiles", action: #selector(reloadProfiles), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Set as Default Browser", action: #selector(setDefaultBrowser), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Set as Default Email App", action: #selector(setDefaultMail), keyEquivalent: "").target = self
        let login = menu.addItem(withTitle: "Launch at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Link Router", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }

    @objc private func showNewWindowPicker() {
        // After the menu has closed, like openClipboard.
        DispatchQueue.main.async { self.picker.show(nil) }
    }

    @objc private func openClipboard() {
        guard let s = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = MailtoLink.fromClipboard(s) ?? URL(string: s).flatMap({ $0.scheme?.hasPrefix("http") == true ? $0 : nil })
        else { NSSound.beep(); return }
        // After the menu has closed, so the picker isn't shown while menu tracking still owns the screen.
        DispatchQueue.main.async { self.route(LinkRequest(url: url, source: nil), forcePicker: true) }
    }

    @objc private func reloadProfiles() {
        let alert = NSAlert()
        do {
            let profiles = try ChromeProfiles.load(refresh: true)
            alert.messageText = "Loaded \(profiles.count) Chrome profiles"
            alert.informativeText = profiles.map { "\($0.name) (\($0.dir))" }.joined(separator: "\n")
        } catch {
            alert.messageText = "Can't read Chrome's profiles"
            alert.informativeText = "\(error.localizedDescription)\n\nIf macOS didn't ask for access to Chrome's data, run "
                + "`tccutil reset SystemPolicyAppDataDetailed cz.bedrnik.LinkRouter` and try again."
        }
        NSApp.activate()
        alert.runModal()
    }

    @objc private func setDefaultMail() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "mailto") { _ in }
    }

    @objc private func openConfig() {
        ConfigStore.ensureExists()
        NSWorkspace.shared.open(ConfigStore.file)
    }

    @objc private func setDefaultBrowser() {
        let app = Bundle.main.bundleURL
        // macOS asks the user to confirm the change.
        NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "http") { _ in
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "https") { _ in }
        }
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSAlert(error: error).runModal()
        }
        sender.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }
}
