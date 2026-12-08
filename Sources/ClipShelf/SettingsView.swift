import AppKit
import ServiceManagement
import SwiftData
import SwiftUI

/// The Settings window (Command-Comma). One tab per topic, at most about
/// six. Each tab is a grouped Form that sizes to its content, so the
/// window grows to fit and shows no scroll bar it does not need.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .noInitialFocus()
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        Form {
            switch tab {
            case .general: GeneralSettings()
            case .privacy: PrivacySettings()
            case .appearance: AppearanceSettings()
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .frame(width: 520)
    }
}

/// The Settings tabs. Snapshot mode walks through every case.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general, privacy, appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .privacy: "Privacy"
        case .appearance: "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .privacy: "hand.raised"
        case .appearance: "paintpalette"
        }
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @Query private var items: [ClipItem]
    @AppStorage(Prefs.maxItems) private var maxItems = 100
    @AppStorage(Prefs.maxImageMB) private var maxImageMB = 500
    @AppStorage(Prefs.menuItems) private var menuItems = 18
    @AppStorage(Prefs.menuChars) private var menuChars = 40
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var imageBytes: Int { items.reduce(0) { $0 + $1.imageBytes } }

    var body: some View {
        Section {
            Picker("Items to keep", selection: $maxItems) {
                ForEach([25, 50, 100, 200, 500], id: \.self) { Text("\($0)").tag($0) }
            }
            Picker("Image storage limit", selection: $maxImageMB) {
                ForEach([100, 500, 1_000, 2_000], id: \.self) { Text("\($0) MB").tag($0) }
            }
        } header: {
            Text("History")
        } footer: {
            Text("Images use \(Int64(imageBytes).formatted(.byteCount(style: .file))) now. The oldest items go first. Pinned items are never removed.")
        }
        .onChange(of: maxItems) { model.trim() }
        .onChange(of: maxImageMB) { model.trim() }

        Section {
            Picker("Clips in the menu", selection: $menuItems) {
                ForEach([10, 18, 25, 40], id: \.self) { Text("\($0)").tag($0) }
            }
            Picker("Characters per clip", selection: $menuChars) {
                ForEach([30, 40, 60, 80], id: \.self) { Text("\($0)").tag($0) }
            }
        } header: {
            Text("Menu")
        } footer: {
            Text("The first ten clips get the shortcuts Command-0 to Command-9 while the menu is open.")
        }

        Section {
            Toggle("Open at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
        } header: {
            Text("Startup")
        }
    }
}

struct PrivacySettings: View {
    @State private var ignored: [String] = UserDefaults.standard.stringArray(forKey: Prefs.ignoredApps) ?? []

    var body: some View {
        Section {
            Text("Copies that a password manager marks as secret are never recorded. Everything stays on this Mac.")
                .foregroundStyle(.secondary)
        } header: {
            Text("Passwords")
        }

        Section {
            if ignored.isEmpty {
                Text("No apps ignored")
                    .foregroundStyle(.secondary)
            }
            ForEach(ignored, id: \.self) { id in
                HStack {
                    Label(Self.name(of: id), systemImage: "app")
                    Spacer()
                    Button("Remove", systemImage: "minus.circle") { remove(id) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .help("Record copies from \(Self.name(of: id)) again")
                }
            }
            Button("Add App…", systemImage: "plus") { add() }
        } header: {
            Text("Ignored apps")
        } footer: {
            Text("Anything copied while one of these apps is in front is not recorded.")
        }
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = "Ignore"
        guard panel.runModal() == .OK, let url = panel.url,
              let id = Bundle(url: url)?.bundleIdentifier, !ignored.contains(id) else { return }
        ignored.append(id)
        UserDefaults.standard.set(ignored, forKey: Prefs.ignoredApps)
    }

    private func remove(_ id: String) {
        ignored.removeAll { $0 == id }
        UserDefaults.standard.set(ignored, forKey: Prefs.ignoredApps)
    }

    private static func name(of bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
