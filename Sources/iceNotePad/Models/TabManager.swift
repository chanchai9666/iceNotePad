import Foundation
import Combine

@MainActor
public class TabManager: ObservableObject {
    @Published public var tabs: [NoteTab] = []
    @Published public var activeTabId: UUID?
    @Published public var untitledCounter: Int = 1

    public let storageURL: URL
    private var saveCancellable: AnyCancellable?
    /// Serialises session writes so an async save queued by the debounce
    /// cannot race the synchronous save performed on termination.
    private let saveQueue = DispatchQueue(label: "com.chanchai.iceNotePad.session-save", qos: .utility)

    nonisolated public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("iceNotePad", isDirectory: true)
        return dir.appendingPathComponent("session.json")
    }

    public var activeTab: NoteTab? {
        guard let activeTabId = activeTabId else { return tabs.first }
        return tabs.first(where: { $0.id == activeTabId })
    }

    public var activeTabIndex: Int? {
        guard let activeTabId = activeTabId else { return nil }
        return tabs.firstIndex(where: { $0.id == activeTabId })
    }

    public init(storageURL: URL = TabManager.defaultStorageURL, autoLoad: Bool = true) {
        self.storageURL = storageURL

        if autoLoad {
            loadSession()
            ensureAtLeastOneTab()
        }

        // Debounce auto-save whenever tabs or activeTabId changes
        saveCancellable = Publishers.Merge($tabs.map { _ in () }, $activeTabId.map { _ in () })
            .dropFirst()
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                self?.saveSession()
            }
    }

    public func ensureAtLeastOneTab() {
        if tabs.isEmpty {
            _ = newTab()
        } else if activeTabId == nil || !tabs.contains(where: { $0.id == activeTabId }) {
            activeTabId = tabs.first?.id
        }
    }

    @discardableResult
    public func newTab(title: String? = nil, content: String = "", fileURL: URL? = nil, encoding: TextEncoding = .utf8) -> NoteTab {
        let tabTitle: String
        if let title = title {
            tabTitle = title
        } else {
            tabTitle = "Untitled \(untitledCounter)"
            untitledCounter += 1
        }

        let newTab = NoteTab(
            id: UUID(),
            title: tabTitle,
            content: content,
            fileURL: fileURL,
            isModified: false,
            encoding: encoding
        )

        tabs.append(newTab)
        activeTabId = newTab.id
        return newTab
    }

    public func openDocument(url: URL, content: String, encoding: TextEncoding = .utf8) {
        let standardized = url.standardizedFileURL
        if let existing = tabs.first(where: { $0.fileURL?.standardizedFileURL == standardized }) {
            activeTabId = existing.id
            return
        }

        if let active = activeTab, active.content.isEmpty, active.fileURL == nil {
            updateContent(for: active.id, newContent: content)
            markSaved(id: active.id, fileURL: url)
            if let idx = tabs.firstIndex(where: { $0.id == active.id }) {
                tabs[idx].encoding = encoding
            }
        } else {
            let tab = newTab(title: url.lastPathComponent, content: content, fileURL: url, encoding: encoding)
            markSaved(id: tab.id, fileURL: url)
        }
    }

    public func needsSaveConfirmation(for id: UUID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == id }) else { return false }
        return tab.isModified && (!tab.content.isEmpty || tab.fileURL != nil)
    }

    public func closeTab(id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        tabs.remove(at: index)

        if activeTabId == id {
            if tabs.isEmpty {
                _ = newTab()
            } else {
                let newIndex = min(index, tabs.count - 1)
                activeTabId = tabs[newIndex].id
            }
        }
    }

    public func closeCurrentTab() {
        if let activeId = activeTabId {
            closeTab(id: activeId)
        }
    }

    public func selectTab(id: UUID) {
        if tabs.contains(where: { $0.id == id }) {
            activeTabId = id
        }
    }

    public func selectTab(index: Int) {
        guard index >= 0 && index < tabs.count else { return }
        activeTabId = tabs[index].id
    }

    public func selectNextTab() {
        guard tabs.count > 1, let currentIdx = activeTabIndex else { return }
        let nextIdx = (currentIdx + 1) % tabs.count
        activeTabId = tabs[nextIdx].id
    }

    public func selectPreviousTab() {
        guard tabs.count > 1, let currentIdx = activeTabIndex else { return }
        let prevIdx = (currentIdx - 1 + tabs.count) % tabs.count
        activeTabId = tabs[prevIdx].id
    }

    public func updateContent(for id: UUID, newContent: String) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs[index].content != newContent {
            tabs[index].content = newContent
            tabs[index].isModified = true
        }
    }

    public func updateCursor(for id: UUID, position: TextPosition) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if tabs[index].cursorPosition != position {
            tabs[index].cursorPosition = position
        }
    }

    public func updateCursor(for id: UUID, line: Int, column: Int) {
        updateCursor(for: id, position: TextPosition(line: line, column: column))
    }

    public func markSaved(id: UUID, fileURL: URL) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs[index].fileURL = fileURL
        tabs[index].title = fileURL.lastPathComponent
        tabs[index].isModified = false
        tabs[index].fileModificationDate = FileOperations.fileModificationDate(for: fileURL)
    }

    @discardableResult
    public func duplicateTab(id: UUID) -> NoteTab? {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        let original = tabs[index]

        let newTitle = "\(original.title) (Copy)"
        let duplicated = NoteTab(
            id: UUID(),
            title: newTitle,
            content: original.content,
            fileURL: nil,
            isModified: true,
            cursorPosition: original.cursorPosition,
            encoding: original.encoding
        )

        tabs.insert(duplicated, at: index + 1)
        activeTabId = duplicated.id
        return duplicated
    }

    public func renameTab(id: UUID, newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }

        if let currentURL = tabs[index].fileURL {
            // Only a single path component is a valid file name; this blocks
            // names such as "../escape.txt" or "sub/file.txt" from moving the
            // file outside its directory.
            guard Self.isValidFileName(trimmed) else {
                throw CocoaError(.fileWriteInvalidFileName)
            }

            let directory = currentURL.deletingLastPathComponent()
            let newURL = directory.appendingPathComponent(trimmed)
            if newURL != currentURL {
                try FileManager.default.moveItem(at: currentURL, to: newURL)
                tabs[index].fileURL = newURL
            }
        }

        tabs[index].title = trimmed
    }

    private static func isValidFileName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        if name.contains("/") || name.contains(":") || name.contains("\0") {
            return false
        }
        if name.rangeOfCharacter(from: .controlCharacters) != nil {
            return false
        }
        return (name as NSString).lastPathComponent == name
    }

    public func saveSession() {
        let state = SessionState(tabs: tabs, activeTabId: activeTabId, untitledCounter: untitledCounter)
        let url = storageURL
        saveQueue.async {
            Self.write(state, to: url)
        }
    }

    public func saveSessionSync() {
        let state = SessionState(tabs: tabs, activeTabId: activeTabId, untitledCounter: untitledCounter)
        let url = storageURL
        saveQueue.sync {
            Self.write(state, to: url)
        }
    }

    nonisolated private static func write(_ state: SessionState, to url: URL) {
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let data = try JSONEncoder().encode(state)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Silently ignore write failures if the directory was cleaned up or unavailable.
        }
    }

    public func loadSession() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            let state = try JSONDecoder().decode(SessionState.self, from: data)
            if !state.tabs.isEmpty {
                self.tabs = state.tabs
                self.activeTabId = state.activeTabId ?? state.tabs.first?.id
                self.untitledCounter = max(state.untitledCounter, state.tabs.count + 1)
            }
        } catch {
            print("Failed to load session: \(error)")
        }
    }
}