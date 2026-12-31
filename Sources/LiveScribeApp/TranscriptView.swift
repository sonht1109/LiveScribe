import LiveScribeCore
import SwiftUI

struct TranscriptView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general
    @AppStorage("textSize") private var textSize = 18.0
    @AppStorage("showTimes") private var showTimes = true
    @AppStorage("keepOnTop") private var keepOnTop = false
    @AppStorage("theme") private var chosenTheme = Theme.standard
    @AppStorage("backgroundStrength") private var strength = 0.5
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("accent") private var accent = Accent.system
    @AppStorage("focusMode") private var focusMode = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var confirmClear = false
    @State private var pointerInside = false
    @State private var compact = false

    private var theme: Theme { reduceTransparency ? .solid : chosenTheme }

    private var listening: Bool { model.phase == .listening }

    /// Focus mode shows only the newest text. The pointer brings the other parts back.
    private var focused: Bool { focusMode && listening && !pointerInside }

    /// A small window has no space for text and controls together.
    private var hideControls: Bool { (focusMode || compact) && listening && !pointerInside }

    /// This does not change with the pointer, so the lines do not wrap again when the controls show.
    private var tight: Bool { compact || (focusMode && listening) }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea(edges: hideControls ? .top : [])
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !hideControls { ControlBar().padding(compact ? 8 : 16) }
            }
            .overlay(alignment: .top) { noticeBanner }
            .animation(.snappy, value: model.notice)
            .animation(.easeInOut(duration: 0.25), value: hideControls)
            .frame(minWidth: 280, minHeight: 120 - 52)
            .toolbar { toolbar }
            .navigationTitle("LiveScribe")
            .toolbarBackground(.hidden, for: .windowToolbar)
            .background {
                ThemeBackground(theme: theme, strength: strength)
                    .ignoresSafeArea()
                    .onGeometryChange(for: Bool.self) { $0.size.width < 440 || $0.size.height < 260 } action: { compact = $0 }
            }
            .background {
                WindowStyler(
                    onTop: keepOnTop, theme: theme, hideTitleBar: hideControls,
                    pointerInside: $pointerInside
                )
                .ignoresSafeArea()
            }
            .tint(accent.color)
            .onChange(of: appearance, initial: true) { appearance.apply() }
            .background(NoInitialFocus())
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                model.refresh()
            }
            .confirmationDialog("Clear the transcript?", isPresented: $confirmClear) {
                Button("Clear", role: .destructive) { model.clear() }
            } message: {
                Text(model.savesSessions ? "This does not change the saved session files." : "LiveScribe does not keep a copy.")
            }
    }

    @ViewBuilder private var content: some View {
        if compact, model.languages.isEmpty {
            Button("Add a Language…") {
                settingsTab = .models
                openSettings()
            }
        } else if compact, model.lines.isEmpty, !model.hasLiveText {
            Text(listening ? "Listening…" : "Ready").font(.title3).foregroundStyle(.secondary)
        } else if model.languages.isEmpty {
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
        } else if model.lines.isEmpty, !model.hasLiveText {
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
        FollowingScrollView {
            LazyVStack(alignment: .leading, spacing: textSize * 0.7) {
                ForEach(model.lines) { line in
                    let newest = !model.hasLiveText && line.id == model.lines.last?.id
                    row(time: line.time, text: line.text).opacity(focused && !newest ? 0.4 : 1)
                }
                if model.hasLiveText {
                    FastView(source: model.liveText) { row(time: nil, text: $0) }
                        .foregroundStyle(hideControls ? .primary : .secondary)
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, tight ? 14 : 24)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(hideControls ? .hidden : .automatic)
        // The title bar and the control bar are see-through, so the text must fade before them.
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: tight ? 12 : 20)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10)
            }
        }
    }

    private static let longestTime = Calendar.current.date(from: DateComponents(hour: 22, minute: 58, second: 58))!
        .formatted(date: .omitted, time: .standard)

    private func row(time: Date?, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: textSize * 0.7) {
            if showTimes {
                // The hidden text keeps the column as wide as the longest time in the user's time format.
                Text(Self.longestTime)
                    .hidden()
                    .overlay(alignment: .leadingFirstTextBaseline) {
                        Text(time?.formatted(date: .omitted, time: .standard) ?? "now")
                            .foregroundStyle(theme == .solid ? .tertiary : .secondary)
                    }
                    .font(.system(size: max(10, textSize * 0.62)).monospacedDigit())
                    .fixedSize()
            }
            Text(text)
                .font(.system(size: textSize))
                .lineSpacing(textSize * 0.25)
                .shadow(color: theme == .clear ? Color(nsColor: .textBackgroundColor) : .clear, radius: 3)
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
                    Button(compact ? "Settings" : "Open System Settings") { NSWorkspace.shared.open(page) }
                }
                Button("Close", systemImage: "xmark") { model.notice = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(12)
            .floatingSurface(cornerRadius: 12)
            .frame(maxWidth: 640)
            .padding(12)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            // The first items stay visible in a small window.
            Toggle("Keep on Top", systemImage: "pin", isOn: $keepOnTop)
                .help("Keep this window above other windows")
            Button("Settings", systemImage: "gearshape") { openSettings() }
                .help("Open the settings (Cmd-,)")
            Button("Copy All", systemImage: "doc.on.doc") { model.copy(times: showTimes) }
                .help("Copy all final text")
                .disabled(model.lines.isEmpty)
            Button("Save", systemImage: "square.and.arrow.down") { model.export(times: showTimes) }
                .help("Save the transcript as a text file")
                .disabled(model.lines.isEmpty)
            Button("Clear", systemImage: "trash") { confirmClear = true }
                .help("Clear the transcript")
                .disabled(model.lines.isEmpty)
            Menu("View", systemImage: "paintpalette") {
                Picker("Theme", selection: $chosenTheme) {
                    ForEach(Theme.available) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                }
                Divider()
                Toggle("Focus Mode", isOn: $focusMode)
            }
            .tint(.primary)
            .help("Change the theme and the window")
        }
    }
}

/// Draws only its own content again when the value changes.
private struct FastView<Value, Content: View>: View {
    @ObservedObject var source: FastValue<Value>
    @ViewBuilder let content: (Value) -> Content

    var body: some View { content(source.value) }
}

/// Shows the end of the content after new text or a new window size, but not when the user scrolls up.
/// `defaultScrollAnchor` alone loses the end when the window becomes smaller.
private struct FollowingScrollView<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var following = true
    @State private var input = UserInput()

    /// Keeps the time of the last input that can scroll. It is a class, so that an input does not draw the view again.
    private final class UserInput {
        private var last = -Double.infinity
        private var monitor: Any?

        var isRecent: Bool { ProcessInfo.processInfo.systemUptime - last < 0.5 }

        func start() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .leftMouseDown, .leftMouseDragged, .keyDown]) { [weak self] event in
                self?.last = ProcessInfo.processInfo.systemUptime
                return event
            }
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    private struct Position: Equatable {
        var height: CGFloat
        var visible: CGRect
        var atEnd: Bool { height - visible.maxY < 24 }
    }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                content
                    .id("content")
                    .background {
                        GeometryReader { proxy in
                            let position = Position(height: proxy.size.height, visible: proxy.bounds(of: .scrollView) ?? .zero)
                            Color.clear.onChange(of: position) { old, new in follow(old, new, reader) }
                        }
                    }
            }
            .defaultScrollAnchor(.bottom)
        }
        .onAppear { input.start() }
        .onDisappear { input.stop() }
    }

    private func follow(_ old: Position, _ new: Position, _ reader: ScrollViewProxy) {
        // A new size also moves the text, sometimes later. So a move up is from the user only soon after an input.
        let resized = old.visible.size != new.visible.size || old.height != new.height
        if new.atEnd {
            following = true
        } else if !resized, new.visible.minY < old.visible.minY - 1, input.isRecent {
            following = false
        }
        if following, !new.atEnd || resized { reader.scrollTo("content", anchor: .bottom) }
    }
}

/// Source, language, sound level, and the Start button.
private struct ControlBar: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("accent") private var accent = Accent.system

    var body: some View {
        // In a small window, first hide the sound level, then the menu titles, then the timer.
        ViewThatFits(in: .horizontal) {
            bar(showLevel: true, showTitles: true)
            bar(showLevel: false, showTitles: true)
            bar(showLevel: false, showTitles: false)
            bar(showLevel: false, showTitles: false, showTimer: false)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .floatingSurface(cornerRadius: 24)
        .frame(maxWidth: 640)
    }

    private func bar(showLevel: Bool, showTitles: Bool, showTimer: Bool = true) -> some View {
        HStack(spacing: 14) {
            SourceMenu(showTitle: showTitles)
            LanguageMenu(showTitle: showTitles)
            Spacer(minLength: 0)
            if model.phase == .listening {
                if showLevel { FastView(source: model.levels) { LevelMeter(levels: $0) } }
                if showTimer, let start = model.startedAt {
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
            .tint(model.phase == .listening ? .red : accent.color)
            .disabled(model.phase == .starting || model.phase == .stopping || model.languages.isEmpty)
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
            SourceChoices()
        } label: {
            MenuLabel(title: model.sourceLabel, icon: icon, showTitle: showTitle)
        }
        .menuStyle(.borderlessButton)
        .tint(.primary)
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

/// The window and the menu bar icon use the same choices.
struct SourceChoices: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Button("All apps", systemImage: "speaker.wave.2") { model.sourceKind = .allApps }
        Button("Microphone", systemImage: "mic") { model.sourceKind = .microphone }
        Section("Only one app") {
            ForEach(model.openApps, id: \.self) { app in
                Button { model.select(app: app) } label: { AppLabel(app: app) }
            }
        }
    }
}

struct LanguageChoices: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openSettings) private var openSettings
    @AppStorage("settingsTab") private var settingsTab = SettingsTab.general

    var body: some View {
        if !model.languages.isEmpty {
            Button("Auto") { model.languageID = AppModel.auto }
            if model.isAuto {
                Button("Detect Again") { model.detectAgain() }.disabled(model.phase != .listening)
            }
            Divider()
        }
        ForEach(model.languages) { language in
            Button(model.label(language)) { model.languageID = language.id }
        }
        Divider()
        Button("Add a Language…") {
            settingsTab = .models
            NSApp.activate()
            openSettings()
        }
    }
}

private struct LanguageMenu: View {
    let showTitle: Bool
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Menu {
            LanguageChoices()
        } label: {
            MenuLabel(title: model.languageLabel, icon: "character.bubble", showTitle: showTitle)
        }
        .menuStyle(.borderlessButton)
        .tint(.primary)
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

/// With keyboard navigation on, macOS gives focus to the first control and draws a ring on it.
/// `focusEffectDisabled` has no effect on an AppKit menu, so this clears the first focus. The Tab key still works.
struct NoInitialFocus: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { FocusView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class FocusView: NSView {
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObserving()
            guard let window else { return }
            // A settings tab comes into a window that is already open.
            if window.isKeyWindow { clearFocus() }
            observer = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.stopObserving()
                    self?.clearFocus()
                }
            }
        }

        private func clearFocus() {
            // SwiftUI sets the focus first.
            DispatchQueue.main.async { [weak self] in self?.window?.makeFirstResponder(nil) }
        }

        private func stopObserving() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }
    }
}
