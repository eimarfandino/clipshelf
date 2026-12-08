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
    case general, appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        }
    }
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @Query private var items: [ClipItem]
    @AppStorage(Prefs.maxItems) private var maxItems = 100
    @AppStorage(Prefs.maxImageMB) private var maxImageMB = 500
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

        Section {
            Text("Copies that a password manager marks as secret are never recorded. Everything stays on this Mac.")
                .foregroundStyle(.secondary)
        } header: {
            Text("Privacy")
        }
    }
}
