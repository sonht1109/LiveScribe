import LiveScribeCore
import SwiftUI

enum SettingsTab: String { case general, appearance, models }

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("settingsTab") private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .background(NoInitialFocus())
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            AppearanceSettings()
                .background(NoInitialFocus())
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
                .tag(SettingsTab.appearance)
            ModelSettings()
                .tabItem { Label("Models", systemImage: "square.and.arrow.down") }
                .tag(SettingsTab.models)
        }
        .frame(width: 520, height: 560)
        .onAppear { model.refresh() }
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var model: AppModel
    /// Shows the selected app also when it is not open.
    private var apps: [AudioApp] {
        guard let app = model.app, !model.openApps.contains(app) else { return model.openApps }
        return [app] + model.openApps
    }

    var body: some View {
        Form {
            Section("Sound") {
                Picker("Listen to", selection: $model.sourceKind) {
                    Text("All apps").tag(AppModel.SourceKind.allApps)
                    Text("One app").tag(AppModel.SourceKind.oneApp)
                    Text("Microphone").tag(AppModel.SourceKind.microphone)
                }
                if model.sourceKind == .oneApp {
                    Picker("App", selection: $model.app) {
                        Text("Select an app").tag(AudioApp?.none)
                        ForEach(apps, id: \.self) { AppLabel(app: $0).tag(AudioApp?.some($0)) }
                    }
                    Text("The list shows open apps. LiveScribe remembers your selection.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Picker("Language", selection: $model.languageID) {
                    if model.languages.isEmpty {
                        Text("No model").tag(String?.none)
                    } else {
                        Text("Auto").tag(String?.some(AppModel.auto))
                    }
                    ForEach(model.languages) { Text(model.label($0)).tag(String?.some($0.id)) }
                }
            }
            Section("Sessions") {
                Toggle("Save each session to a file", isOn: $model.savesSessions)
                if model.savesSessions {
                    LabeledContent("Folder") {
                        Text((model.sessionFolder.path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(model.sessionFolder.path)
                        Button("Select…") { model.chooseSessionFolder() }
                        Button("Show") { NSWorkspace.shared.open(model.sessionFolder) }
                            .help("Show the folder in Finder")
                    }
                    if let error = model.sessionFolderError { Text(error).font(.callout).foregroundStyle(.red) }
                    Text("Each start makes a new file. The name has the date and the time, so the files sort by time.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Section("Keyboard shortcut") { ShortcutRecorder(hotKey: model.hotKey) }
        }
        .formStyle(.grouped)
    }
}

private struct AppearanceSettings: View {
    @AppStorage("theme") private var theme = Theme.standard
    @AppStorage("backgroundStrength") private var strength = 0.5
    @AppStorage("appearance") private var appearance = Appearance.system
    @AppStorage("accent") private var accent = Accent.system
    @AppStorage("focusMode") private var focusMode = false
    @AppStorage("textSize") private var textSize = 18.0
    @AppStorage("showTimes") private var showTimes = true
    @AppStorage("keepOnTop") private var keepOnTop = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Form {
            Section("Theme") {
                HStack(spacing: 12) {
                    ForEach(Theme.available) { item in
                        Button { theme = item } label: {
                            ThemeCard(theme: item, selected: item == theme, accent: accent.color)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(item == theme ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity)
                if reduceTransparency {
                    Text("Reduce Transparency is on in System Settings, so the window stays solid.")
                        .font(.callout).foregroundStyle(.secondary)
                } else if theme != .solid {
                    LabeledContent("Background") {
                        Slider(value: $strength, in: 0...0.95) {
                            EmptyView()
                        } minimumValueLabel: {
                            Text("Clear").font(.caption)
                        } maximumValueLabel: {
                            Text("Strong").font(.caption)
                        }
                        .frame(width: 260)
                    }
                }
                Picker("Appearance", selection: $appearance) {
                    ForEach(Appearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                LabeledContent("Accent color") {
                    HStack(spacing: 8) { ForEach(Accent.allCases, content: swatch) }
                }
            }
            Section("Text") {
                LabeledContent("Text size") {
                    Slider(value: $textSize, in: 12...40, step: 1) {
                        EmptyView()
                    } minimumValueLabel: {
                        Text("A").font(.system(size: 11))
                    } maximumValueLabel: {
                        Text("A").font(.system(size: 18))
                    }
                    .frame(width: 220)
                }
                Text("This is the size of the transcript.").font(.system(size: textSize))
                Toggle("Show the time of each sentence", isOn: $showTimes)
            }
            Section("Window") {
                Toggle("Focus mode", isOn: $focusMode)
                Text("While LiveScribe listens, old text is dim and the controls hide. Move the pointer over the window to show them.")
                    .font(.callout).foregroundStyle(.secondary)
                Toggle("Keep the window above other windows", isOn: $keepOnTop)
            }
        }
        .formStyle(.grouped)
    }

    private func swatch(_ item: Accent) -> some View {
        Button { accent = item } label: {
            Circle().fill(item.color).frame(width: 18, height: 18)
                .overlay {
                    if item == accent { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white) }
                }
        }
        .buttonStyle(.plain)
        .help(item == .system ? "Same as macOS" : item.rawValue.capitalized)
        .accessibilityLabel(item == .system ? "Same as macOS" : item.rawValue.capitalized)
        .accessibilityAddTraits(item == accent ? .isSelected : [])
    }
}

/// A small window above a colored desktop.
private struct ThemeCard: View {
    let theme: Theme
    let selected: Bool
    let accent: Color

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                LinearGradient(colors: [.orange, .pink, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().frame(width: 34, height: 4).opacity(0.5)
                    Capsule().frame(width: 50, height: 4)
                    Capsule().frame(width: 42, height: 4)
                }
                .padding(10)
                .background { surface }
            }
            .frame(width: 98, height: 64)
            .clipShape(.rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? accent : .primary.opacity(0.15), lineWidth: selected ? 3 : 1)
            }
            Text(theme.title).font(.caption).fontWeight(selected ? .semibold : .regular)
        }
        .contentShape(.rect)
    }

    @ViewBuilder private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        switch theme {
        case .solid: shape.fill(Color(nsColor: .textBackgroundColor))
        case .frosted: shape.fill(.regularMaterial)
        case .glass: Color.clear.floatingSurface(cornerRadius: 8)
        case .clear: shape.fill(Color(nsColor: .textBackgroundColor).opacity(0.25))
        }
    }
}

private struct ModelSettings: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var toRemove: Model?

    private var found: [Model] {
        let all = model.catalog?.models ?? []
        guard !search.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(search) || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        let onMac = found.filter { model.installed.contains($0.name) }
        let others = found.filter { !model.installed.contains($0.name) }
        VStack(spacing: 0) {
            TextField("Search for a language", text: $search, prompt: Text("Search for a language"))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 8)
            Form {
                if !onMac.isEmpty { Section("On this Mac") { ForEach(onMac, content: row) } }
                if !others.isEmpty { Section("Available") { ForEach(others, content: row) } }
            }
            .formStyle(.grouped)
            .overlay { if found.isEmpty { ContentUnavailableView.search(text: search) } }
        }
        .confirmationDialog(
            "Remove \(toRemove?.title ?? "")?", isPresented: .constant(toRemove != nil), presenting: toRemove
        ) { item in
            Button("Remove", role: .destructive) {
                model.remove(item)
                toRemove = nil
            }
            Button("Cancel", role: .cancel) { toRemove = nil }
        } message: { _ in
            Text("You can download it again later.")
        }
    }

    private func row(_ item: Model) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                if let error = model.modelErrors[item.name] {
                    Text(error).font(.caption).foregroundStyle(.red)
                } else {
                    Text("\(item.name) · \(item.megabytes) MB download").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            action(item)
        }
    }

    @ViewBuilder private func action(_ item: Model) -> some View {
        if let progress = model.downloads[item.name] {
            ProgressView(value: progress).frame(width: 80)
            Button("Cancel", systemImage: "xmark.circle.fill") { model.cancelDownload(item) }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
        } else if model.installed.contains(item.name) {
            Button("Remove") { toRemove = item }
                .disabled(model.isInUse(item))
                .help(model.isInUse(item) ? "Stop listening first" : "Delete this model from the Mac")
        } else {
            Button(model.modelErrors[item.name] == nil ? "Download" : "Try Again") { model.download(item) }
        }
    }
}
