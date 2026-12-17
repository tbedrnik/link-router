import AppKit
import Carbon.HIToolbox

/// A global shortcut such as "ctrl+opt+cmd+n". Uses Carbon's `RegisterEventHotKey`, which, unlike an
/// `NSEvent` global monitor, needs no Accessibility permission and keeps the keystroke from reaching other apps.
struct HotKey {
    let keyCode: UInt32
    let modifiers: NSEvent.ModifierFlags
    /// The key as an `NSMenuItem.keyEquivalent`, so the menu can show the shortcut.
    let keyEquivalent: String

    /// Virtual key codes are positions on a US keyboard (like the picker's `digitKeys`).
    /// The index of a character in this string is its key code; 36 is Return.
    private static let ansiKeys = Array("asdfhgzxcv§bqweryt123465=97-80]ou[ip lj'k;\\,/nm.")
    private static let named: [String: (code: Int, equivalent: String)] = [
        "space": (kVK_Space, " "), "return": (kVK_Return, "\r"), "tab": (kVK_Tab, "\t"),
    ]
    private static let functionKeys = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
                                       kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12]

    init?(_ spec: String) {
        var mods: NSEvent.ModifierFlags = []
        var key: String?
        for part in spec.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command", "⌘": mods.insert(.command)
            case "ctrl", "control", "⌃": mods.insert(.control)
            case "opt", "option", "alt", "⌥": mods.insert(.option)
            case "shift", "⇧": mods.insert(.shift)
            default:
                guard key == nil else { return nil }
                key = part
            }
        }
        guard let key, !mods.isEmpty else { return nil }
        if let n = Self.named[key] {
            keyCode = UInt32(n.code)
            keyEquivalent = n.equivalent
        } else if key.hasPrefix("f"), let n = Int(key.dropFirst()), (1...12).contains(n) {
            keyCode = UInt32(Self.functionKeys[n - 1])
            keyEquivalent = String(Character(UnicodeScalar(NSF1FunctionKey + n - 1)!))
        } else if key.count == 1, key != " ", let code = Self.ansiKeys.firstIndex(of: Character(key)) {
            keyCode = UInt32(code)
            keyEquivalent = key
        } else {
            return nil
        }
        modifiers = mods
    }

    private static var registered: EventHotKeyRef?
    private static var action: (() -> Void)?

    /// Registers the shortcut for the whole system, replacing the previously registered one.
    /// `action` runs on the main thread. Returns false if macOS refuses the combination.
    func register(_ action: @escaping () -> Void) -> Bool {
        if Self.action == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                HotKey.action?()
                return noErr
            }, 1, &type, nil, nil)
        }
        Self.action = action
        if let old = Self.registered { UnregisterEventHotKey(old) }
        Self.registered = nil

        var carbon: UInt32 = 0
        if modifiers.contains(.command) { carbon |= UInt32(cmdKey) }
        if modifiers.contains(.control) { carbon |= UInt32(controlKey) }
        if modifiers.contains(.option) { carbon |= UInt32(optionKey) }
        if modifiers.contains(.shift) { carbon |= UInt32(shiftKey) }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x4C52_4B59), id: 1)  // "LRKY"
        let status = RegisterEventHotKey(keyCode, carbon, id, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            log.error("can't register hotkey: OSStatus \(status, privacy: .public)")
            return false
        }
        Self.registered = ref
        return true
    }
}
