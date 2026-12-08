import AppKit
import ClipShelfKit
import SwiftData
import SwiftUI

/// The clipboard history: search, filter tabs, the list, and a footer.
/// It is the content of the menu bar popover and of the History window.
struct HistoryView: View {
    enum Style { case popover, window }

    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Query(sort: \ClipItem.createdAt, order: .reverse) private var items: [ClipItem]
    @State private var confirmClear = false
    let style: Style

    private var visible: [ClipItem] {
        let query = model.search.trimmingCharacters(in: .whitespaces)
        let matches = items.filter { item in
            model.filter.matches(item)
                && (query.isEmpty || (item.text ?? "").localizedStandardContains(query)
                    || (item.sourceApp ?? "").localizedStandardContains(query))
        }
        // Pinned items stay on top, newest first inside each group.
        return matches.filter(\.isPinned) + matches.filter { !$0.isPinned }
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            VStack(spacing: Space.sm) {
                TextField("Search", text: $model.search)
                    .textFieldStyle(.roundedBorder)
                    .gridProbe("search", area: "history", edge: "lead")
                Picker("Show", selection: $model.filter) {
                    ForEach(ClipFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .gridProbe("filter", area: "history", edge: "lead")
            }
            .padding(Space.md)

            Divider()

            List(visible) { item in
                ClipRow(item: item) {
                    model.copyBack(item)
                    if style == .popover { NSApp.keyWindow?.orderOut(nil) }
                }
                .listRowSeparator(.visible)
            }
            .listStyle(.plain)
            .overlay {
                if visible.isEmpty { emptyState }
            }

            Divider()
            footer
        }
        .frame(width: 380, height: 520)
        .gridArea("history", inset: Space.md)
        .noInitialFocus()
        .confirmationDialog("Clear the history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("Pinned items stay. This cannot be undone.")
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if items.isEmpty {
            ContentUnavailableView(
                "Nothing Copied Yet",
                systemImage: "paperclip",
                description: Text("Copy some text or an image and it shows up here.")
            )
        } else {
            ContentUnavailableView.search(text: model.search)
        }
    }

    private var footer: some View {
        HStack(spacing: Space.sm) {
            Button(model.isPaused ? "Resume" : "Pause", systemImage: model.isPaused ? "play.fill" : "pause.fill") {
                model.isPaused.toggle()
            }
            .help(model.isPaused ? "Record copies again" : "Stop recording copies")
            Button("Clear", systemImage: "trash") { confirmClear = true }
                .help("Remove everything except pinned items")
            Spacer()
            if style == .popover {
                Button("History Window", systemImage: "macwindow") {
                    openWindow(id: "history")
                    NSApp.activate()
                }
                .help("Open the history in its own window")
            }
            Button("Settings", systemImage: "gearshape") {
                NSApp.activate()
                openSettings()
            }
            .keyboardShortcut(",")
            .help("Open Settings (Command-Comma)")
            Button("Quit", systemImage: "power") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .help("Quit ClipShelf (Command-Q)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
    }
}

/// One history row: a thumbnail or text icon, the content, and a pin button.
struct ClipRow: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    let item: ClipItem
    let onCopy: () -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            leading
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                    .lineLimit(2)
                    .truncationMode(.tail)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: Space.sm)
            if item.isPinned || hovering {
                Button(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.fill" : "pin") {
                    model.togglePin(item)
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(item.isPinned ? Palette.accent : .secondary)
                .help(item.isPinned ? "Unpin" : "Pin: keep this item and put it on top")
            }
        }
        .padding(.vertical, Space.xs)
        .contentShape(Rectangle())
        .onTapGesture(perform: onCopy)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc", action: onCopy)
            Button(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin") {
                model.togglePin(item)
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) { model.delete(item) }
        }
        .help(item.kind == .text ? "Click to copy" : "Click to copy the image")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var leading: some View {
        if item.kind == .image, let image = ThumbnailCache.image(for: item) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 48, height: 48)
                .clipShape(.rect(cornerRadius: Space.sm))
                .overlay(RoundedRectangle(cornerRadius: Space.sm).strokeBorder(.separator))
        } else {
            Image(systemName: item.kind == .image ? "photo" : "text.alignleft")
                .foregroundStyle(.secondary)
                .frame(width: 48, height: 48)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: Space.sm))
        }
    }

    private var title: String {
        switch item.kind {
        case .text: ClipText.preview(item.text ?? "", maxLength: 160)
        case .image: "Image \(item.pixelWidth) × \(item.pixelHeight)"
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if item.kind == .image { parts.append(Int64(item.imageBytes).formatted(.byteCount(style: .file))) }
        if let app = item.sourceApp { parts.append(app) }
        parts.append(item.createdAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))
        return parts.joined(separator: " · ")
    }
}
