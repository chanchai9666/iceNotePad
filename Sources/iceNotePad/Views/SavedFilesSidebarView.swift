import SwiftUI
import AppKit

public struct SavedFilesSidebarView: View {
    @ObservedObject public var recentFilesManager: RecentFilesManager
    @ObservedObject public var tabManager: TabManager
    public var onOpenURL: (URL) -> Void

    @State private var filterText: String = ""
    @State private var isShowingClearConfirmation: Bool = false

    public init(
        recentFilesManager: RecentFilesManager,
        tabManager: TabManager,
        onOpenURL: @escaping (URL) -> Void
    ) {
        self.recentFilesManager = recentFilesManager
        self.tabManager = tabManager
        self.onOpenURL = onOpenURL
    }

    private var filteredEntries: [SavedFileEntry] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return recentFilesManager.entries }
        return recentFilesManager.entries.filter {
            $0.title.localizedCaseInsensitiveContains(query) ||
            $0.url.path.localizedCaseInsensitiveContains(query)
        }
    }

    private func isCurrentlyOpen(_ entry: SavedFileEntry) -> Bool {
        tabManager.tabs.contains { $0.fileURL?.standardizedFileURL == entry.url.standardizedFileURL }
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Saved Files")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                    .textCase(.uppercase)

                Spacer()

                if !recentFilesManager.entries.isEmpty {
                    Button("Clear") {
                        isShowingClearConfirmation = true
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .help("Clear Saved Files History")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 6)

            // Search / Filter
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)

                TextField("Filter", text: $filterText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))

                if !filterText.isEmpty {
                    Button {
                        filterText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color(NSColor.controlBackgroundColor))
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color(NSColor.separatorColor).opacity(0.6), lineWidth: 1)
            )
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Divider()

            // File List
            if filteredEntries.isEmpty {
                VStack(spacing: 6) {
                    Spacer()
                    Image(systemName: "doc.text")
                        .font(.system(size: 22))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text(recentFilesManager.entries.isEmpty ? "No saved files yet" : "No matching files")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                    if recentFilesManager.entries.isEmpty {
                        Text("Files you save will appear here.")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary.opacity(0.8))
                            .multilineTextAlignment(.center)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredEntries) { entry in
                            SavedFileRowView(
                                entry: entry,
                                isOpen: isCurrentlyOpen(entry),
                                existsOnDisk: recentFilesManager.fileExists(entry),
                                onSelect: {
                                    onOpenURL(entry.url)
                                },
                                onRevealInFinder: {
                                    NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                                },
                                onRemove: {
                                    recentFilesManager.remove(id: entry.id)
                                }
                            )
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(width: 220)
        .background(Color(NSColor.windowBackgroundColor))
        .alert("Clear Saved Files History?", isPresented: $isShowingClearConfirmation) {
            Button("Clear", role: .destructive) {
                recentFilesManager.clear()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all entries from the Saved Files list. Your files on disk will not be deleted.")
        }
    }
}

private struct SavedFileRowView: View {
    let entry: SavedFileEntry
    let isOpen: Bool
    let existsOnDisk: Bool
    let onSelect: () -> Void
    let onRevealInFinder: () -> Void
    let onRemove: () -> Void

    @State private var isHovering = false

    private var folderLabel: String {
        let parent = entry.url.deletingLastPathComponent().lastPathComponent
        return parent.isEmpty ? entry.url.path : parent
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: existsOnDisk ? "doc.text" : "exclamationmark.triangle")
                .font(.system(size: 12))
                .foregroundColor(existsOnDisk ? (isOpen ? .accentColor : .secondary) : .orange)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(entry.title)
                        .font(.system(size: 12, weight: isOpen ? .semibold : .regular))
                        .foregroundColor(existsOnDisk ? .primary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if isOpen {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 5, height: 5)
                    }
                }

                Text(folderLabel)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(isHovering ? Color.primary.opacity(0.08) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            onSelect()
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .help(entry.url.path)
        .contextMenu {
            Button(action: onSelect) {
                Label("Open", systemImage: "doc.text")
            }
            if existsOnDisk {
                Button(action: onRevealInFinder) {
                    Label("Reveal in Finder", systemImage: "folder")
                }
            }
            Divider()
            Button(action: onRemove) {
                Label("Remove from List", systemImage: "trash")
            }
        }
    }
}
