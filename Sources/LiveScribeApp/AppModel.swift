import AppKit
import LiveScribeCore

struct Line: Identifiable {
    let id = UUID()
    let time: Date
    let text: String

    func text(times: Bool) -> String {
        times ? "[\(time.formatted(date: .omitted, time: .standard))] \(text)" : text
    }
}

/// A value that changes many times each second. It is not in `AppModel`,
/// because each change there draws the full transcript again.
@MainActor
final class FastValue<Value>: ObservableObject {
    @Published fileprivate(set) var value: Value

    init(_ value: Value) { self.value = value }
}

/// The state of the app. The settings stay after the app closes.
@MainActor
final class AppModel: ObservableObject {
    enum Phase { case stopped, starting, listening, stopping }
    enum SourceKind: String, CaseIterable { case allApps, oneApp, microphone }

    struct Notice: Equatable {
        let text: String
        var isError = false
        var settingsPage: URL?
    }

    @Published private(set) var phase = Phase.stopped {
        didSet { NSApp.applicationIconImage = phase == .listening ? StatusIcon.dockListening : nil }
    }
    @Published private(set) var lines: [Line] = []
    @Published private(set) var hasLiveText = false
    let liveText = FastValue("")
    let levels = FastValue([Float](repeating: 0, count: 24))
    /// The language that "Auto" found in this session.
    @Published private(set) var detected: Language?
    @Published private(set) var startedAt: Date?
    @Published var notice: Notice?

    @Published private(set) var installed: Set<String> = []
    @Published private(set) var downloads: [String: Double] = [:]
    @Published private(set) var modelErrors: [String: String] = [:]
    @Published private(set) var openApps: [AudioApp] = []

    @Published var sourceKind: SourceKind { didSet { save(sourceKind.rawValue, "source"); restartIfNeeded(oldValue != sourceKind) } }
    @Published var app: AudioApp? {
        didSet {
            save(app?.name, "appName")
            save(app?.bundleID, "appBundleID")
            restartIfNeeded(oldValue != app && sourceKind == .oneApp)
        }
    }
    @Published var languageID: String? { didSet { save(languageID, "language"); restartIfNeeded(oldValue != languageID) } }

    /// Saves the text of each session to its own file in `sessionFolder`. A change applies from the next sentence.
    @Published var savesSessions: Bool {
        didSet {
            UserDefaults.standard.set(savesSessions, forKey: "savesSessions")
            prepareSessionFolder()
        }
    }
    @Published var sessionFolder: URL {
        didSet {
            save(sessionFolder.path, "sessionFolder")
            prepareSessionFolder()
        }
    }
    @Published private(set) var sessionFolderError: String?

    /// A value for `languageID`.
    static let auto = "auto"

    let hotKey = HotKey()
    let catalog: Catalog?
    private var transcriber: Transcriber?
    private var liveSince: Date?
    private var sessionFile: SessionFile?
    private var restartWanted = false
    private var appObservers: [NSObjectProtocol] = []
    private var downloadTasks: [String: Task<Void, Never>] = [:]

    init() {
        let defaults = UserDefaults.standard
        sourceKind = defaults.string(forKey: "source").flatMap(SourceKind.init) ?? .allApps
        languageID = defaults.string(forKey: "language")
        savesSessions = defaults.bool(forKey: "savesSessions")
        sessionFolder = defaults.string(forKey: "sessionFolder").map { URL(filePath: $0, directoryHint: .isDirectory) }
            ?? .documentsDirectory.appending(path: "LiveScribe", directoryHint: .isDirectory)
        if let name = defaults.string(forKey: "appName"), let bundleID = defaults.string(forKey: "appBundleID") {
            app = AudioApp(name: name, bundleID: bundleID)
        }
        catalog = Bundle.main.url(forResource: "models", withExtension: "txt")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            .flatMap { try? Catalog($0) }
        if catalog == nil { notice = Notice(text: "The model list is missing. Build the app again with build-app.sh.", isError: true) }
        hotKey.action = { [weak self] in self?.toggle() }
        refresh()
        // The menu bar menu can open while this app is not active, so the list of apps must stay correct.
        appObservers = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map {
            NSWorkspace.shared.notificationCenter.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.commitLiveText()
                self?.sessionFile?.finish()
            }
        }
    }

    // MARK: Choices

    var languages: [Language] {
        (catalog?.models ?? []).filter { installed.contains($0.name) }.flatMap(\.languages)
            .sorted { ($0.name, $0.model) < ($1.name, $1.model) }
    }

    /// `nil` for "Auto" too.
    var language: Language? { languages.first { $0.id == languageID } }

    var isAuto: Bool { languageID == Self.auto && !languages.isEmpty }

    var languageLabel: String {
        if isAuto { return detected.map { "Auto (\($0.name))" } ?? "Auto" }
        return language.map(label) ?? "No language"
    }

    /// Two models can have the same language. Then the label shows the model too.
    func label(_ language: Language) -> String {
        languages.filter { $0.name == language.name }.count > 1 ? "\(language.name) (\(language.model))" : language.name
    }

    var sourceLabel: String {
        switch sourceKind {
        case .allApps: "All apps"
        case .oneApp: app?.name ?? "Select an app"
        case .microphone: "Microphone"
        }
    }

    func select(app: AudioApp) {
        // Set the app first: each change can start the capture again.
        self.app = app
        sourceKind = .oneApp
    }

    /// Reads the open apps and the model files again. The files can change outside the app.
    func refresh() {
        let apps = AudioApp.openApps()
        if apps != openApps { openApps = apps }
        let files = ModelFiles.installed()
        if files != installed { installed = files }
        if language == nil, !isAuto { languageID = (languages.first { $0.code == "en" } ?? languages.first)?.id }
    }

    // MARK: Listening

    func toggle() {
        switch phase {
        case .stopped: start()
        case .listening: stop()
        case .starting, .stopping: break
        }
    }

    private func start() {
        guard phase == .stopped else { return }
        let (language, languages, isAuto) = (language, languages, isAuto)
        guard language != nil || isAuto else {
            notice = Notice(text: "Download a model first.", isError: true)
            return
        }
        if sourceKind == .oneApp, app == nil {
            notice = Notice(text: "Select an app first.", isError: true)
            return
        }
        let source: Transcriber.Source = sourceKind == .microphone ? .microphone : .system(sourceKind == .oneApp ? app : nil)
        phase = .starting
        notice = nil
        detected = nil
        sessionFile = nil
        Task {
            // If this fails, the session uses the fallback language and shows a note.
            if isAuto, languages.count > 1, let catalog { try? await ModelFiles.downloadLanguageDetector(from: catalog) }
            // The model load and the permission question can take some time.
            let result = await Task.detached(priority: .userInitiated) { () -> Result<Transcriber, Error> in
                Result {
                    let recognizer: any Recognizing
                    if let language {
                        recognizer = try Recognizer(
                            modelPath: ModelFiles.path(language.model),
                            vadPath: ModelFiles.folder.appending(path: ModelFiles.speechDetector).path,
                            language: language.code)
                    } else {
                        recognizer = AutoRecognizer(languages: languages, folder: ModelFiles.folder) { found, note in
                            DispatchQueue.main.async {
                                self.detected = found
                                if let note { self.notice = Notice(text: note) }
                            }
                        }
                    }
                    let transcriber = Transcriber(recognizer, source: source) { update in
                        DispatchQueue.main.async { self.receive(update) }
                    }
                    try transcriber.start()
                    return transcriber
                }
            }.value
            switch result {
            case .success(let transcriber):
                self.transcriber = transcriber
                startedAt = Date()
                phase = .listening
                if restartWanted { stop() }
            case .failure(let error):
                phase = .stopped
                restartWanted = false
                notice = Notice(
                    text: "\(error)", isError: true, settingsPage: source == .microphone ? Self.settingsPage(source) : nil)
            }
        }
    }

    private func stop() {
        guard phase == .listening, let transcriber else { return }
        phase = .stopping
        self.transcriber = nil
        Task {
            await Task.detached(priority: .userInitiated) { transcriber.stop() }.value
            commitLiveText()
            levels.value = levels.value.map { _ in 0 }
            startedAt = nil
            phase = .stopped
            if restartWanted {
                restartWanted = false
                start()
            }
        }
    }

    /// "Auto" selects the language one time in a session.
    func detectAgain() { restartIfNeeded(isAuto) }

    /// A session has one source and one language, so a change needs a new session.
    private func restartIfNeeded(_ changed: Bool) {
        guard changed, phase == .starting || phase == .listening else { return }
        restartWanted = true
        stop()
    }

    private func receive(_ update: Transcriber.Update) {
        switch update {
        case .events(let events): events.forEach(receive)
        case .level(let level):
            guard phase == .listening else { return }
            levels.value = levels.value.dropFirst() + [level]
            if level > 0, notice?.settingsPage != nil { notice = nil }
        case .note(let note):
            var page: URL?
            if case .noSound(let source) = note { page = Self.settingsPage(source) }
            notice = Notice(text: note.text, settingsPage: page)
        case .failed(let text):
            stop()
            notice = Notice(text: text, isError: true)
        }
    }

    private func receive(_ event: Event) {
        switch event.type {
        case "commit":
            let text = joined(event.words ?? [])
            guard !text.isEmpty else { return }
            add(text)
        case "partial": setLiveText(joined((event.open ?? []) + (event.tail ?? [])))
        default: break
        }
    }

    /// Adds final text, which replaces the live text.
    private func add(_ text: String) {
        let line = Line(time: liveSince ?? Date(), text: text)
        lines.append(line)
        setLiveText("")
        guard savesSessions else { return }
        let file = sessionFile ?? SessionFile(folder: sessionFolder, start: startedAt ?? line.time) { error in
            DispatchQueue.main.async {
                self.notice = Notice(
                    text: "Cannot save the session: \(error.localizedDescription) LiveScribe tries again with the next sentence.",
                    isError: true)
            }
        }
        sessionFile = file
        file.add(line.text(times: UserDefaults.standard.object(forKey: "showTimes") as? Bool ?? true))
    }

    private func setLiveText(_ text: String) {
        liveText.value = text
        if text.isEmpty { liveSince = nil } else if liveSince == nil { liveSince = Date() }
        // An equal value also draws the views again.
        if hasLiveText == text.isEmpty { hasLiveText = !text.isEmpty }
    }

    /// Normally the last event of a session makes all text final. This keeps the text if it does not.
    private func commitLiveText() {
        if hasLiveText { add(liveText.value) }
    }

    private static func settingsPage(_ source: Transcriber.Source) -> URL? {
        let page = source == .microphone ? "Privacy_Microphone" : "Privacy_ScreenCapture"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")
    }

    // MARK: Transcript

    func clear() { lines = [] }

    func transcript(times: Bool) -> String {
        lines.map { $0.text(times: times) }.joined(separator: "\n")
    }

    func chooseSessionFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = sessionFolder
        panel.prompt = "Select"
        if panel.runModal() == .OK, let url = panel.url { sessionFolder = url }
    }

    /// Finds a problem with the folder before the first sentence. macOS can also ask for permission here.
    private func prepareSessionFolder() {
        sessionFile = nil
        sessionFolderError = nil
        guard savesSessions else { return }
        let folder = sessionFolder
        Task {
            let result = await Task.detached { Result { try SessionFile.prepare(folder) } }.value
            guard savesSessions, folder == sessionFolder, case .failure(let error) = result else { return }
            sessionFolderError = "Cannot save in this folder: \(error.localizedDescription)"
        }
    }

    func copy(times: Bool) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript(times: times), forType: .string)
    }

    func export(times: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Transcript \(Date().formatted(.iso8601.year().month().day())).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try (transcript(times: times) + "\n").write(to: url, atomically: true, encoding: .utf8)
        } catch {
            notice = Notice(text: "Cannot save the transcript: \(error.localizedDescription)", isError: true)
        }
    }

    // MARK: Models

    func isInUse(_ model: Model) -> Bool {
        guard phase != .stopped else { return false }
        // Before the result, "Auto" can select each model.
        guard let used = isAuto ? detected : language else { return true }
        return used.model == model.name
    }

    func download(_ model: Model) {
        guard let catalog, downloadTasks[model.name] == nil else { return }
        modelErrors[model.name] = nil
        downloads[model.name] = 0
        downloadTasks[model.name] = Task {
            do {
                try await ModelFiles.download(model, from: catalog) { value in
                    DispatchQueue.main.async {
                        // Update the view only for a visible change.
                        guard let old = self.downloads[model.name], value - old >= 0.01 else { return }
                        self.downloads[model.name] = value
                    }
                }
            } catch {
                if !Task.isCancelled {
                    modelErrors[model.name] = (error as? AppError)?.description ?? error.localizedDescription
                }
            }
            downloads[model.name] = nil
            downloadTasks[model.name] = nil
            refresh()
        }
    }

    func cancelDownload(_ model: Model) { downloadTasks[model.name]?.cancel() }

    func remove(_ model: Model) {
        guard !isInUse(model) else { return }
        do {
            try ModelFiles.remove(model.name)
            modelErrors[model.name] = nil
        } catch {
            modelErrors[model.name] = error.localizedDescription
        }
        refresh()
    }

    private func save(_ value: String?, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}
