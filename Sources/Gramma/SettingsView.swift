import GrammaEngine
import SwiftUI

enum SettingsTab: String {
    case general, models, test
}

struct SettingsView: View {
    /// Registers a new global shortcut. Returns false if another app uses it.
    var shortcutChanged: (GlobalShortcut.Choice) -> Bool
    @AppStorage("settingsTab") private var tab = SettingsTab.general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings(shortcutChanged: shortcutChanged)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            ModelSettings()
                .tabItem { Label("Models", systemImage: "cpu") }
                .tag(SettingsTab.models)
            ModelTestView()
                .tabItem { Label("Model Test", systemImage: "checklist") }
                .tag(SettingsTab.test)
        }
        .padding(.top, 8)
        .frame(width: 600, height: 560)
    }
}

private struct GeneralSettings: View {
    @Environment(History.self) private var history
    var shortcutChanged: (GlobalShortcut.Choice) -> Bool

    @AppStorage(SettingsKey.shortcut) private var shortcut = GlobalShortcut.Choice.optionCommandG
    @AppStorage(SettingsKey.saveHistory) private var saveHistory = true
    @State private var shortcutTaken = false

    var body: some View {
        Form {
            Section("Shortcut") {
                Picker("Check Clipboard", selection: $shortcut) {
                    ForEach(GlobalShortcut.Choice.allCases) { Text($0.title).tag($0) }
                }
                .onChange(of: shortcut) { _, choice in shortcutTaken = !shortcutChanged(choice) }
                Text(shortcutTaken
                    ? "Another app uses this shortcut. Choose a different one."
                    : "Works in every app: opens Gramma with the text on the clipboard and checks it.")
                    .font(.caption)
                    .foregroundStyle(shortcutTaken ? .red : .secondary)
            }

            Section("History") {
                Toggle("Save each check", isOn: $saveHistory)
                LabeledContent("Database") {
                    Text(history.url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let summary = history.schemaSummary {
                    LabeledContent("Schema") {
                        Text(summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let message = history.errorMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                HStack {
                    Button("Reveal in Finder") { history.revealInFinder() }
                    if history.isUnavailable {
                        Button("Start New Database…") { history.confirmAndStartNew() }
                    }
                    Spacer()
                    Text("\(history.entries.count) saved checks")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }
}
