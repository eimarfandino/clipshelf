import AppKit
import ClipShelfKit
import ServiceManagement
import SwiftData
import SwiftUI

/// The Settings window (Command-Comma). Same tabs as CopyClip's Preferences:
/// General, Ignored Apps, Clips Management; plus Appearance.
/// Each tab is a grouped Form that sizes to its content, so the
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
            case .ignoredApps: IgnoredAppsSettings()
            case .clips: ClipsSettings()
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
    case general, ignoredApps, clips, appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .ignoredApps: "Ignored Apps"
        case .clips: "Clips Management"
        case .appearance: "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .ignoredApps: "eye.slash"
        case .clips: "list.clipboard"
        case .appearance: "paintpalette"
        }
    }
}

// MARK: General

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @Query private var items: [ClipItem]
    @AppStorage(Prefs.maxItems) private var maxItems = 200
    @AppStorage(Prefs.maxImageMB) private var maxImageMB = 500
    @AppStorage(Prefs.menuItems) private var menuItems = 20
    @AppStorage(Prefs.menuChars) private var menuChars = 40
    @AppStorage(Prefs.sync) private var syncOn = false
    @AppStorage(Prefs.screenshotHotkey) private var screenshotOn = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var imageBytes: Int { items.reduce(0) { $0 + $1.imageBytes } }

    var body: some View {
        @Bindable var model = model
        Section("Clippings") {
            LabeledContent("Remember") { countField($maxItems, unit: "clippings") }
            LabeledContent("Display") { countField($menuItems, unit: "clippings") }
            LabeledContent("Characters per clip") { countField($menuChars, unit: "characters") }
        }
        .onChange(of: maxItems) {
            maxItems = min(max(maxItems, 1), 5_000)
            model.trim()
        }
        .onChange(of: menuItems) { menuItems = min(max(menuItems, 1), 100) }
        .onChange(of: menuChars) { menuChars = min(max(menuChars, 10), 200) }

        Section {
            Picker("Image storage limit", selection: $maxImageMB) {
                ForEach([100, 500, 1_000, 2_000], id: \.self) { Text("\($0) MB").tag($0) }
            }
            .onChange(of: maxImageMB) { model.trim() }
        } header: {
            Text("Images")
        } footer: {
            Text("Images use \(Int64(imageBytes).formatted(.byteCount(style: .file))) now. The oldest go first; pinned items are never removed.")
        }

        Section {
            Toggle("Sync through iCloud Drive", isOn: $syncOn)
                .onChange(of: syncOn) {
                    model.sync.settingChanged()
                    // No iCloud Drive on this Mac: switch back off and keep the message.
                    if syncOn, model.sync.status.hasPrefix("iCloud Drive is not available") { syncOn = false }
                }
            if syncOn {
                LabeledContent("Status") {
                    Text(model.sync.status)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                }
                Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") { model.sync.syncNow() }
            }
        } header: {
            Text("Sync")
        } footer: {
            Text("Clips, images included, are saved as files in iCloud Drive/ClipShelf and shared with your other Macs. Anyone who can open that folder can read them. Deleting a clip deletes it everywhere; history limits stay per Mac.")
        }

        Section {
            Toggle("Screenshot area to clipboard (⌘⇧2)", isOn: $screenshotOn)
                .help("Drag a rectangle anywhere on screen. The picture goes to the clipboard and your history, with no file saved. Space picks a window, Escape cancels.")
            Toggle("Start ClipShelf at system startup", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
            Toggle("Record clipboard history", isOn: Binding(get: { !model.isPaused }, set: { model.isPaused = !$0 }))
        } header: {
            Text("Options")
        } footer: {
            if screenshotOn, ScreenshotHotkey.shared.registrationFailed {
                Text("Another app already uses ⌘⇧2, so the shortcut is off. The menu item still works.")
            }
        }
    }

    private func countField(_ value: Binding<Int>, unit: String) -> some View {
        HStack(spacing: Space.sm) {
            TextField("", value: value, format: .number.grouping(.never))
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
            Text(unit)
                .foregroundStyle(.secondary)
                .frame(width: 80, alignment: .leading)
        }
    }
}

// MARK: Ignored apps

/// An installed app that can be ignored.
struct InstalledApp: Identifiable, Hashable {
    let id: String   // bundle id
    let name: String
    let path: String

    /// Apps in the usual folders, sorted by name. Helpers and agents are included, as in CopyClip.
    static func scan() -> [InstalledApp] {
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        var found: [String: InstalledApp] = [:]
        for folder in folders {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".app") {
                let path = folder + "/" + name
                guard let id = Bundle(path: path)?.bundleIdentifier, found[id] == nil else { continue }
                found[id] = InstalledApp(id: id, name: String(name.dropLast(4)), path: path)
            }
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct IgnoredAppsSettings: View {
    @State private var apps: [InstalledApp] = []
    @State private var ignored: Set<String> = Set(UserDefaults.standard.stringArray(forKey: Prefs.ignoredApps) ?? [])

    var body: some View {
        Section {
            List(apps) { app in
                Toggle(isOn: binding(for: app.id)) {
                    HStack(spacing: Space.sm) {
                        Image(nsImage: icon(of: app))
                        Text(app.name)
                    }
                }
            }
            .frame(height: 280)
            Button("Add App…", systemImage: "plus") { add() }
        } header: {
            Text("Copies made in checked apps are not recorded")
        } footer: {
            Text("Copies that a password manager marks as secret are never recorded, whatever you check here.")
        }
        .task {
            apps = InstalledApp.scan()
            // Ignored apps outside the usual folders still show up, checked.
            for id in ignored where !apps.contains(where: { $0.id == id }) {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    apps.append(InstalledApp(id: id, name: url.deletingPathExtension().lastPathComponent, path: url.path))
                }
            }
        }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding {
            ignored.contains(id)
        } set: { on in
            if on { ignored.insert(id) } else { ignored.remove(id) }
            UserDefaults.standard.set(ignored.sorted(), forKey: Prefs.ignoredApps)
        }
    }

    private func icon(of app: InstalledApp) -> NSImage {
        let image = NSWorkspace.shared.icon(forFile: app.path)
        image.size = NSSize(width: 20, height: 20)
        return image
    }

    private func add() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        panel.prompt = "Ignore"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        if !apps.contains(where: { $0.id == id }) {
            apps.append(InstalledApp(id: id, name: url.deletingPathExtension().lastPathComponent, path: url.path))
            apps.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        ignored.insert(id)
        UserDefaults.standard.set(ignored.sorted(), forKey: Prefs.ignoredApps)
    }
}

// MARK: Clips management

struct ClipsSettings: View {
    @Environment(AppModel.self) private var model
    @Query(sort: \ClipItem.createdAt, order: .reverse) private var items: [ClipItem]
    @AppStorage(Confirm.key) private var confirmDelete = true
    @State private var selection: Set<UUID> = []

    var body: some View {
        Section {
            List(items, id: \.uuid, selection: $selection) { item in
                HStack(spacing: Space.sm) {
                    if item.kind == .image, let image = MenuImage.thumbnail(for: item) {
                        Image(nsImage: image)
                        Text("Image \(item.pixelWidth) × \(item.pixelHeight)")
                    } else {
                        Text(ClipText.preview(item.text ?? "", maxLength: 80))
                    }
                    Spacer()
                    if item.isPinned { Image(systemName: "pin.fill").foregroundStyle(.secondary) }
                }
                .lineLimit(1)
            }
            .frame(height: 280)
            .overlay { if items.isEmpty { Text("Nothing copied yet").foregroundStyle(.secondary) } }
        } header: {
            Text("Select clips to delete")
        }

        Section {
            Toggle("Confirm before deleting", isOn: $confirmDelete)
            Button("Delete", systemImage: "trash", role: .destructive) { deleteSelected() }
                .disabled(selection.isEmpty)
        }
    }

    private func deleteSelected() {
        let doomed = items.filter { selection.contains($0.uuid) }
        guard !doomed.isEmpty,
              Confirm.delete("Delete \(doomed.count) clip\(doomed.count == 1 ? "" : "s")?", detail: "This cannot be undone.")
        else { return }
        doomed.forEach(model.delete)
        selection = []
    }
}

/// "Confirm before deleting" (Settings > Clips Management).
@MainActor
enum Confirm {
    static let key = "confirmDelete"

    /// True when the person agrees, or has turned confirmation off.
    static func delete(_ message: String, detail: String) -> Bool {
        guard UserDefaults.standard.object(forKey: key) as? Bool ?? true else { return true }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
