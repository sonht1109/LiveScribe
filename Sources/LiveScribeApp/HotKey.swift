import AppKit
import Carbon.HIToolbox
import SwiftUI

struct Shortcut: Codable, Equatable {
    let keyCode: UInt32
    /// Carbon flags, because the registration needs them.
    let modifiers: UInt32
    let key: String

    static let standard = Shortcut(
        keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | optionKey | cmdKey), key: "R")

    var label: String {
        let symbols = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
        return symbols.filter { modifiers & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    private static let keyNames: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]
}

extension Shortcut {
    /// Gives nil for a key that people use to type. Such a shortcut would block the key in all apps.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }

        let name = Self.keyNames[Int(event.keyCode)]
        let isFunctionKey = name?.first == "F"
        guard isFunctionKey || modifiers & (controlKey | cmdKey) != 0 else { return nil }
        guard let key = name ?? event.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: UInt32(modifiers), key: key)
    }
}

/// A shortcut that works in all apps. It needs no permission.
@MainActor
final class HotKey: ObservableObject {
    @Published private(set) var shortcut: Shortcut?
    @Published private(set) var failed = false
    var action: () -> Void = {}

    private var registered: EventHotKeyRef?
    private static let defaultsKey = "startShortcut"

    init() {
        // Empty data means that the user removed the shortcut.
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey) {
            shortcut = try? JSONDecoder().decode(Shortcut.self, from: data)
        } else {
            shortcut = .standard
        }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.action() }
            return noErr
        }, 1, &type, Unmanaged.passRetained(self).toOpaque(), nil)
        resume()
    }

    func set(_ new: Shortcut?) {
        shortcut = new
        UserDefaults.standard.set(new.flatMap { try? JSONEncoder().encode($0) } ?? Data(), forKey: Self.defaultsKey)
        resume()
    }

    /// Stops the shortcut while the user records a new one.
    func pause() {
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
    }

    func resume() {
        pause()
        failed = false
        guard let shortcut else { return }
        let id = EventHotKeyID(signature: 0x4C53_4352, id: 1)
        let status = RegisterEventHotKey(
            shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &registered)
        failed = status != noErr
    }
}

struct ShortcutRecorder: View {
    @ObservedObject var hotKey: HotKey
    @State private var monitor: Any?
    @State private var rejected = false

    var body: some View {
        LabeledContent("Start or stop") {
            HStack(spacing: 8) {
                Button(monitor != nil ? "Press the keys…" : hotKey.shortcut?.label ?? "Record Shortcut") {
                    monitor == nil ? record() : finish()
                }
                .help("Click, then press the new shortcut. Press Esc to cancel.")
                if hotKey.shortcut != nil, monitor == nil {
                    Button("Remove Shortcut", systemImage: "xmark.circle.fill") { hotKey.set(nil) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onDisappear(perform: finish)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in finish() }
        if rejected {
            Text("Use Control or Command with a key, or use a function key.").font(.callout).foregroundStyle(.red)
        } else if hotKey.failed {
            Text("macOS did not accept this shortcut. Record a different one.").font(.callout).foregroundStyle(.red)
        } else {
            Text("This shortcut works in all apps while LiveScribe is open.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func record() {
        rejected = false
        hotKey.pause()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let bare = event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift])
            if bare, Int(event.keyCode) == kVK_Escape {
                finish()
            } else if let new = Shortcut(event) {
                rejected = false
                hotKey.set(new)
                finish()
            } else {
                rejected = true
            }
            return nil
        }
    }

    private func finish() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        hotKey.resume()
    }
}
