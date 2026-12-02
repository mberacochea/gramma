import Carbon.HIToolbox
import SwiftUI

/// A keyboard shortcut that works in every app. Carbon hot keys need no Accessibility permission.
@MainActor
final class GlobalShortcut {
    enum Choice: String, CaseIterable, Identifiable {
        case optionCommandG
        case controlOptionG
        case controlOptionCommandG
        case off

        var id: String { rawValue }

        var title: String {
            switch self {
            case .optionCommandG: "⌥⌘G"
            case .controlOptionG: "⌃⌥G"
            case .controlOptionCommandG: "⌃⌥⌘G"
            case .off: "Off"
            }
        }

        /// The same shortcut for display in SwiftUI menus.
        var keyboardShortcut: KeyboardShortcut? {
            switch self {
            case .optionCommandG: KeyboardShortcut("g", modifiers: [.option, .command])
            case .controlOptionG: KeyboardShortcut("g", modifiers: [.control, .option])
            case .controlOptionCommandG: KeyboardShortcut("g", modifiers: [.control, .option, .command])
            case .off: nil
            }
        }

        fileprivate var carbonModifiers: UInt32? {
            switch self {
            case .optionCommandG: UInt32(optionKey | cmdKey)
            case .controlOptionG: UInt32(controlKey | optionKey)
            case .controlOptionCommandG: UInt32(controlKey | optionKey | cmdKey)
            case .off: nil
            }
        }

        static var saved: Choice {
            Choice(rawValue: UserDefaults.standard.string(forKey: SettingsKey.shortcut) ?? "") ?? .optionCommandG
        }
    }

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    init(action: @escaping () -> Void) {
        self.action = action
    }

    /// Registers the shortcut. Returns false if another app already uses it.
    @discardableResult
    func register(_ choice: Choice) -> Bool {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let modifiers = choice.carbonModifiers else { return true }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x4752_4D41), id: 1)  // "GRMA"
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_G), modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        if status == noErr {
            log.info("Registered shortcut \(choice.title, privacy: .public)")
        } else {
            log.error("Could not register shortcut \(choice.title, privacy: .public): \(status)")
        }
        return status == noErr
    }

    private func installHandler() {
        guard handler == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let context = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let shortcut = Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue()
            // Carbon calls this on the main thread.
            MainActor.assumeIsolated { shortcut.action() }
            return noErr
        }, 1, &eventType, context, &handler)
    }
}
