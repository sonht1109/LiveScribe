import SwiftUI

@main
struct LiveScribeApp: App {
    @StateObject private var model = AppModel()
    @AppStorage("showTimes") private var showTimes = true

    var body: some Scene {
        Window("LiveScribe", id: "main") {
            TranscriptView().environmentObject(model)
        }
        .defaultSize(width: 760, height: 560)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .saveItem) {
                Button("Save Transcript…") { model.export(times: showTimes) }
                    .keyboardShortcut("s")
                    .disabled(model.lines.isEmpty)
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
