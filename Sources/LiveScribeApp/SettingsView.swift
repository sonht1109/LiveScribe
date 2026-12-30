import LiveScribeCore
import SwiftUI

enum SettingsTab: String { case general, models }

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("settingsTab") private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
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
    @AppStorage("textSize") private var textSize = 18.0
    @AppStorage("showTimes") private var showTimes = true
    @AppStorage("keepOnTop") private var keepOnTop = false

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
                    if model.languages.isEmpty { Text("No model").tag(String?.none) }
                    ForEach(model.languages) { Text(model.label($0)).tag(String?.some($0.id)) }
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
                Toggle("Keep the window above other windows", isOn: $keepOnTop)
            }
        }
        .formStyle(.grouped)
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
