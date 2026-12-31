import SwiftUI

@main
struct LiveScribeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var model = AppModel()
    @AppStorage("showTimes") private var showTimes = true
    @AppStorage("focusMode") private var focusMode = false

    var body: some Scene {
        Window("LiveScribe", id: "main") {
            TranscriptView().environmentObject(model)
        }
        .defaultSize(width: 760, height: 560)
        // Without the title, all toolbar buttons fit in a small window.
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Save Transcript…") { model.export(times: showTimes) }
                    .keyboardShortcut("s")
                    .disabled(model.lines.isEmpty)
            }
            CommandGroup(before: .toolbar) {
                Toggle("Focus Mode", isOn: $focusMode).keyboardShortcut("f", modifiers: [.command, .shift])
            }
            CommandMenu("Transcript") {
                Button(model.phase == .listening ? "Stop" : "Start") { model.toggle() }
                    .keyboardShortcut("r")
                    .disabled(model.phase == .starting || model.phase == .stopping)
                Button("Copy All") { model.copy(times: showTimes) }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(model.lines.isEmpty)
            }
        }

        Settings {
            SettingsView().environmentObject(model)
        }

        MenuBarExtra {
            StatusMenu().environmentObject(model)
        } label: {
            Image(nsImage: model.phase == .listening ? StatusIcon.menuBarListening : StatusIcon.menuBar)
                .accessibilityLabel(model.phase == .listening ? "LiveScribe, listening" : "LiveScribe")
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The menu bar icon still controls the app without a window.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

/// The menu of the menu bar icon.
private struct StatusMenu: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        if let notice = model.notice {
            Text(notice.text)
            Divider()
        }
        Button(model.phase == .listening ? "Stop" : "Start") { model.toggle() }
            .disabled(model.phase == .starting || model.phase == .stopping || model.languages.isEmpty)
        Divider()
        Menu("Sound: \(model.sourceLabel)") { SourceChoices() }
        Menu("Language: \(model.languageLabel)") { LanguageChoices() }
        Divider()
        Button("Show Window") {
            NSApp.activate()
            openWindow(id: "main")
        }
        Button("Settings…") {
            NSApp.activate()
            openSettings()
        }
        Button("Quit LiveScribe") { NSApp.terminate(nil) }
    }
}
