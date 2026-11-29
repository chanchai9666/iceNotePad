import Foundation

public struct SavedFileEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var url: URL
    public var title: String
    public var lastSavedAt: Date

    public init(url: URL, lastSavedAt: Date = Date()) {
        let standardized = url.standardizedFileURL
        self.id = standardized.path
        self.url = standardized
        self.title = standardized.lastPathComponent
        self.lastSavedAt = lastSavedAt
    }
}

@MainActor
public class RecentFilesManager: ObservableObject {
    @Published public private(set) var entries: [SavedFileEntry] = []

    public let storageURL: URL
    private let maxEntries: Int
    private let saveQueue = DispatchQueue(label: "com.chanchai.iceNotePad.recent-files-save", qos: .utility)

    nonisolated public static var defaultStorageURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("iceNotePad", isDirectory: true)
        return dir.appendingPathComponent("recent_files.json")
    }

    public init(
        storageURL: URL = RecentFilesManager.defaultStorageURL,
        maxEntries: Int = 100,
        autoLoad: Bool = true
    ) {
        self.storageURL = storageURL
        self.maxEntries = maxEntries
        if autoLoad {
            load()
        }
    }

    public func record(url: URL, date: Date = Date()) {
        let entry = SavedFileEntry(url: url, lastSavedAt: date)
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries.removeLast(entries.count - maxEntries)
        }
        save()
    }

    public func rename(from oldURL: URL, to newURL: URL) {
        let oldId = oldURL.standardizedFileURL.path
        if entries.contains(where: { $0.id == oldId }) {
            entries.removeAll { $0.id == oldId }
            record(url: newURL)
        }
    }

    public func remove(id: String) {
        entries.removeAll { $0.id == id }
        save()
    }

    public func clear() {
        entries.removeAll()
        save()
    }

    public func fileExists(_ entry: SavedFileEntry) -> Bool {
        FileManager.default.fileExists(atPath: entry.url.path)
    }

    public func save() {
        let snapshot = entries
        let url = storageURL
        saveQueue.async {
            Self.write(snapshot, to: url)
        }
    }

    public func saveSync() {
        let snapshot = entries
        let url = storageURL
        saveQueue.sync {
            Self.write(snapshot, to: url)
        }
    }

    nonisolated private static func write(_ entries: [SavedFileEntry], to url: URL) {
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let data = try JSONEncoder().encode(entries)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Ignore write errors when storage directory is unavailable.
        }
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }
        do {
            let data = try Data(contentsOf: storageURL)
            entries = try JSONDecoder().decode([SavedFileEntry].self, from: data)
        } catch {
            entries = []
        }
    }
}
