import SwiftUI

@main
struct LiveScribeApp: App {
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
    }
}
