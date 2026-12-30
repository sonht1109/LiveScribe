import LiveScribeCore
import SwiftUI

struct TranscriptView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general
    @AppStorage("textSize") private var textSize = 18.0
    @AppStorage("showTimes") private var showTimes = true
    @AppStorage("keepOnTop") private var keepOnTop = false
    @State private var confirmClear = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .textBackgroundColor))
            .safeAreaInset(edge: .bottom) { ControlBar().padding(16) }
            .overlay(alignment: .top) { noticeBanner }
            .animation(.snappy, value: model.notice)
            .frame(minWidth: 460, minHeight: 320)
            .toolbar { toolbar }
            .navigationTitle("LiveScribe")
            .background(WindowLevel(onTop: keepOnTop))
            .background(NoInitialFocus())
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refresh()
            }
            .confirmationDialog("Clear the transcript?", isPresented: $confirmClear) {
                Button("Clear", role: .destructive) { model.clear() }
            } message: {
                Text("LiveScribe does not keep a copy.")
            }
    }

    @ViewBuilder private var content: some View {
        if model.languages.isEmpty {
            ContentUnavailableView {
                Label("Add a language", systemImage: "character.bubble")
            } description: {
                Text("LiveScribe needs a language model. It is about 35 MB and runs only on this Mac.")
            } actions: {
                Button("Select a Model…") {
                    settingsTab = .models
                    openSettings()
                }
                .buttonStyle(.borderedProminent)
            }
        } else if model.lines.isEmpty, model.liveText.isEmpty {
            ContentUnavailableView {
                Label(
                    model.phase == .listening ? "Listening…" : "Ready",
                    systemImage: model.phase == .listening ? "waveform" : "captions.bubble")
            } description: {
                Text(model.phase == .listening
                    ? "The text shows here when somebody speaks."
                    : "Press Start to change speech to text.")
            }
        } else {
            transcript
        }
    }

    private var transcript: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: textSize * 0.7) {
                ForEach(model.lines) { row(time: $0.time, text: $0.text) }
                if !model.liveText.isEmpty {
                    row(time: nil, text: model.liveText).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity)
        }
        // Follows new text, but not when the user scrolls up.
        .defaultScrollAnchor(.bottom)
    }

    private func row(time: Date?, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            if showTimes {
                Text(time?.formatted(date: .omitted, time: .standard) ?? "now")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 72, alignment: .trailing)
            }
            Text(text)
                .font(.system(size: textSize))
                .lineSpacing(textSize * 0.25)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var noticeBanner: some View {
        if let notice = model.notice {
            HStack(spacing: 10) {
                Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                    .foregroundStyle(notice.isError ? .orange : .secondary)
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let page = notice.settingsPage {
                    Button("Open System Settings") { NSWorkspace.shared.open(page) }
                }
                Button("Close", systemImage: "xmark") { model.notice = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(12)
            .background(.regularMaterial, in: .rect(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator) }
            .frame(maxWidth: 640)
            .padding(12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Copy All", systemImage: "doc.on.doc") { model.copy(times: showTimes) }
                .help("Copy all final text")
                .disabled(model.lines.isEmpty)
            Button("Save", systemImage: "square.and.arrow.down") { model.export(times: showTimes) }
                .help("Save the transcript as a text file")
                .disabled(model.lines.isEmpty)
            Button("Clear", systemImage: "trash") { confirmClear = true }
                .help("Clear the transcript")
                .disabled(model.lines.isEmpty)
            Toggle("Keep on Top", systemImage: "pin", isOn: $keepOnTop)
                .help("Keep this window above other windows")
            Button("Settings", systemImage: "gearshape") { openSettings() }
                .help("Open the settings")
        }
    }
}

/// Source, language, sound level, and the Start button.
private struct ControlBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // In a small window, first hide the sound level, then the menu titles.
        ViewThatFits(in: .horizontal) {
            bar(showLevel: true, showTitles: true)
            bar(showLevel: false, showTitles: true)
            bar(showLevel: false, showTitles: false)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Color.primary.opacity(0.12)) }
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .frame(maxWidth: 640)
    }

    private func bar(showLevel: Bool, showTitles: Bool) -> some View {
        HStack(spacing: 14) {
            SourceMenu(showTitle: showTitles)
            LanguageMenu(showTitle: showTitles)
            Spacer(minLength: 0)
            if model.phase == .listening {
                if showLevel { LevelMeter(levels: model.levels) }
                if let start = model.startedAt {
                    Text(start, style: .timer).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                }
            }
            Button(action: model.toggle) {
                Group {
                    switch model.phase {
                    case .starting, .stopping: ProgressView().controlSize(.small)
                    case .listening: Label("Stop", systemImage: "stop.fill")
                    case .stopped: Label("Start", systemImage: "play.fill")
                    }
                }
                .frame(minWidth: 64)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .tint(model.phase == .listening ? .red : .accentColor)
            .disabled(model.phase == .starting || model.phase == .stopping || model.language == nil)
        }
    }
}

private struct MenuLabel: View {
    let title: String
    let icon: String
    let showTitle: Bool

    var body: some View {
        if showTitle {
            Label(title, systemImage: icon).labelStyle(.titleAndIcon).lineLimit(1)
        } else {
            Label(title, systemImage: icon).labelStyle(.iconOnly)
        }
    }
}

private struct SourceMenu: View {
    let showTitle: Bool
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Menu {
            Button("All apps", systemImage: "speaker.wave.2") { model.sourceKind = .allApps }
            Button("Microphone", systemImage: "mic") { model.sourceKind = .microphone }
            Section("Only one app") {
                ForEach(model.openApps, id: \.self) { app in
                    Button { model.select(app: app) } label: { AppLabel(app: app) }
                }
            }
        } label: {
            MenuLabel(title: model.sourceLabel, icon: icon, showTitle: showTitle)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("The sound to change to text")
    }

    private var icon: String {
        switch model.sourceKind {
        case .allApps: "speaker.wave.2"
        case .oneApp: "macwindow"
        case .microphone: "mic"
        }
    }
}

private struct LanguageMenu: View {
    let showTitle: Bool
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general

    var body: some View {
        Menu {
            ForEach(model.languages) { language in
                Button(model.label(language)) { model.languageID = language.id }
            }
            Divider()
            Button("Add a Language…") {
                settingsTab = .models
                openSettings()
            }
        } label: {
            MenuLabel(title: model.language.map(model.label) ?? "No language", icon: "character.bubble", showTitle: showTitle)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("The language of the speech")
    }
}

struct AppLabel: View {
    let app: AudioApp

    var body: some View {
        Label {
            Text(app.name)
        } icon: {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) {
                Image(nsImage: icon(url))
            }
        }
    }

    private func icon(_ url: URL) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: url.path)
        image.size = NSSize(width: 16, height: 16)
        return image
    }
}

private struct LevelMeter: View {
    let levels: [Float]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(levels.indices, id: \.self) { index in
                // The square root makes quiet speech visible.
                Capsule().frame(width: 2, height: 3 + 19 * CGFloat(levels[index].squareRoot()))
            }
        }
        .foregroundStyle(.red.opacity(0.8))
        .frame(height: 22)
        .animation(.linear(duration: 0.1), value: levels)
        .accessibilityLabel("Sound level")
    }
}

/// SwiftUI has no window level for macOS 14, so this sets it with AppKit.
private struct WindowLevel: NSViewRepresentable {
    let onTop: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        // The view has no window before the first layout.
        DispatchQueue.main.async { view.window?.level = onTop ? .floating : .normal }
    }
}

/// With keyboard navigation on, macOS gives focus to the first menu and draws a ring on it.
/// `focusEffectDisabled` has no effect on an AppKit menu, so this clears the first focus. The Tab key still works.
private struct NoInitialFocus: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { FocusView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class FocusView: NSView {
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            guard let window else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stopObserving()
                    // SwiftUI sets the focus after this notification.
                    DispatchQueue.main.async { self?.window?.makeFirstResponder(nil) }
                }
            }
        }

        private func stopObserving() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }
    }
}
