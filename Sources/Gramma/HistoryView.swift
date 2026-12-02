import AppKit
import GrammaCore
import SwiftUI

/// The saved checks: a searchable list, and the selected check with its changes.
struct HistoryView: View {
    @Environment(History.self) private var history
    var open: (HistoryEntry) -> Void
    @State private var selection: HistoryEntry.ID?

    var body: some View {
        @Bindable var history = history

        NavigationSplitView {
            List(history.entries, selection: $selection) { entry in
                HistoryRow(entry: entry)
            }
            .overlay {
                if history.entries.isEmpty {
                    if history.isUnavailable {
                        ContentUnavailableView(
                            "History Unavailable", systemImage: "exclamationmark.triangle",
                            description: Text("The history database did not open. See the message below."))
                    } else if history.search.isEmpty {
                        ContentUnavailableView(
                            "No History", systemImage: "clock",
                            description: Text("Gramma saves each check here."))
                    } else {
                        ContentUnavailableView.search(text: history.search)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 400)
        } detail: {
            if let entry = history.entries.first(where: { $0.id == selection }) {
                HistoryDetail(entry: entry, open: open)
            } else {
                ContentUnavailableView("Select a Check", systemImage: "text.magnifyingglass")
            }
        }
        .searchable(text: $history.search, placement: .sidebar, prompt: "Search texts")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("Advanced", systemImage: "cylinder.split.1x2") {
                    AdvancedMenuItems(history: history)
                }
                .help("History database tools")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let message = history.errorMessage {
                HStack {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                    Spacer()
                    if history.isUnavailable {
                        Button("Start New Database…") { history.confirmAndStartNew() }
                            .controlSize(.small)
                    }
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.bar)
            }
        }
        .onAppear {
            history.reload()
            if selection == nil { selection = history.entries.first?.id }
        }
    }
}

private struct HistoryRow: View {
    var entry: HistoryEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.original.trimmingCharacters(in: .whitespacesAndNewlines))
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(entry.date, format: .relative(presentation: .named))
                Text("·")
                Text(entry.editCount == 1 ? "1 change" : "\(entry.editCount) changes")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

private struct HistoryDetail: View {
    @Environment(History.self) private var history
    var entry: HistoryEntry
    var open: (HistoryEntry) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.date, format: .dateTime.weekday(.wide).day().month(.wide).hour().minute())
                            .font(.title3.weight(.semibold))
                        Text(details)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Open in Editor", systemImage: "square.and.pencil") { open(entry) }
                    Button("Copy", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(entry.corrected, forType: .string)
                    }
                    .help("Copy the corrected text")
                    Button("Delete", systemImage: "trash", role: .destructive) { history.delete(entry) }
                        .labelStyle(.iconOnly)
                        .help("Delete this check")
                }

                Text(DiffText.attributed(TextDiff.diff(from: entry.original, to: entry.corrected)))
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))

                let changes = entry.changes
                if !changes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CHANGES")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(Array(changes.enumerated()), id: \.offset) { index, change in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16, alignment: .trailing)
                                VStack(alignment: .leading, spacing: 2) {
                                    ChangeTitle(edit: change.edit)
                                    if !change.reason.isEmpty {
                                        Text(change.reason)
                                            .font(.callout)
                                            .foregroundStyle(.secondary)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
    }

    private var details: String {
        let mode = CheckMode(rawValue: entry.mode)?.title ?? entry.mode
        var parts = [mode]
        if let language = Language(rawValue: entry.language) { parts.append(language.title) }
        parts.append(modelDisplayName(entry.model))
        if entry.tokensPerSecond > 0 {
            parts.append("\(Int(entry.tokensPerSecond.rounded())) tok/s")
            parts.append(String(format: "%.1f s", entry.seconds))
        }
        return parts.joined(separator: " · ")
    }
}
