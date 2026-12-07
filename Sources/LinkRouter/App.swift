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
        setUpStatusItem()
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
        if request.url.scheme?.lowercased() == "mailto" {
            mailPicker.show(request)
        } else if !forcePicker, case .success(let config) = ConfigStore.load(),
           let target = config.target(for: request.url, source: request.source?.bundleIdentifier) {
            Launcher.open(request.url, in: target)
        } else {
            picker.show(request)
        }
    }

    // MARK: Menu bar

    private func setUpStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Link Router")
        let menu = NSMenu()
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
