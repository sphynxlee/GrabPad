import AppKit
import Carbon
import Foundation

@MainActor
final class HotkeyCenter {
    var onPress: (() -> Void)?
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private(set) var keyCode: UInt32
    private(set) var modifiers: UInt32
    private(set) var registrationFailed = false

    init() {
        let storedCode = UserDefaults.standard.object(forKey: Keys.keyCode) as? Int
        let storedMods = UserDefaults.standard.object(forKey: Keys.mods) as? Int
        keyCode = UInt32(storedCode ?? Int(kVK_Space))
        modifiers = UInt32(storedMods ?? Int(optionKey))
    }

    func install() {
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        center.onPress?()
                    }
                }
                return noErr
            },
            1,
            &spec,
            selfPointer,
            &handler
        )
        _ = register(keyCode: keyCode, modifiers: modifiers)
    }

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32) -> Bool {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == noErr, let ref else {
            registrationFailed = true
            return false
        }
        hotKey = ref
        self.keyCode = keyCode
        self.modifiers = modifiers
        registrationFailed = false
        UserDefaults.standard.set(Int(keyCode), forKey: Keys.keyCode)
        UserDefaults.standard.set(Int(modifiers), forKey: Keys.mods)
        return true
    }

    func unregister() {
        if let hotKey {
            UnregisterEventHotKey(hotKey)
            self.hotKey = nil
        }
    }

    var label: String {
        Self.describe(keyCode: keyCode, modifiers: modifiers)
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var value: UInt32 = 0
        if flags.contains(.command) { value |= UInt32(cmdKey) }
        if flags.contains(.shift) { value |= UInt32(shiftKey) }
        if flags.contains(.option) { value |= UInt32(optionKey) }
        if flags.contains(.control) { value |= UInt32(controlKey) }
        return value
    }

    static func describe(keyCode: UInt32, modifiers: UInt32) -> String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        text += keyName(keyCode)
        return text
    }

    private static func keyName(_ keyCode: UInt32) -> String {
        if keyCode == UInt32(kVK_Space) { return "Space" }
        if let scalar = Self.character(for: keyCode) {
            return String(Character(scalar)).uppercased()
        }
        return "#\(keyCode)"
    }

    private static func character(for keyCode: UInt32) -> UnicodeScalar? {
        guard let input = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let layoutData = TISGetInputSourceProperty(input, kTISPropertyUnicodeKeyLayoutData)
        else { return nil }
        let data = unsafeBitCast(layoutData, to: CFData.self)
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKey: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(
            layout,
            UInt16(keyCode),
            UInt16(kUCKeyActionDisplay),
            0,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKey,
            chars.count,
            &length,
            &chars
        )
        guard status == noErr, length > 0 else { return nil }
        return UnicodeScalar(chars[0])
    }

    private static var signature: OSType {
        let scalars = Array("GRAB".unicodeScalars.prefix(4))
        return scalars.reduce(OSType(0)) { ($0 << 8) + OSType($1.value) }
    }
}

private enum Keys {
    static let keyCode = "hotkeyKeyCode"
    static let mods = "hotkeyMods"
}
