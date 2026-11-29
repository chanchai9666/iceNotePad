import XCTest
@testable import iceNotePad

@MainActor
final class RecentFilesManagerTests: XCTestCase {
    var tempDirectory: URL!
    var storageURL: URL!

    override func setUp() {
        super.setUp()
        tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        storageURL = tempDirectory.appendingPathComponent("recent_files.json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: tempDirectory)
        super.tearDown()
    }

    func testRecordDeduplicatesAndOrdersMostRecentFirst() {
        let manager = RecentFilesManager(storageURL: storageURL, autoLoad: false)
        let fileA = tempDirectory.appendingPathComponent("a.txt")
        let fileB = tempDirectory.appendingPathComponent("b.txt")

        manager.record(url: fileA, date: Date(timeIntervalSince1970: 100))
        manager.record(url: fileB, date: Date(timeIntervalSince1970: 200))
        XCTAssertEqual(manager.entries.map(\.title), ["b.txt", "a.txt"])

        // Recording fileA again should move it to the top without duplicating.
        manager.record(url: fileA, date: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(manager.entries.count, 2)
        XCTAssertEqual(manager.entries.map(\.title), ["a.txt", "b.txt"])
    }

    func testRenameUpdatesRecordedEntry() {
        let manager = RecentFilesManager(storageURL: storageURL, autoLoad: false)
        let oldURL = tempDirectory.appendingPathComponent("old.txt")
        let newURL = tempDirectory.appendingPathComponent("new.txt")

        manager.record(url: oldURL)
        manager.rename(from: oldURL, to: newURL)

        XCTAssertEqual(manager.entries.count, 1)
        XCTAssertEqual(manager.entries.first?.title, "new.txt")
        XCTAssertEqual(manager.entries.first?.url, newURL.standardizedFileURL)
    }

    func testPersistenceRoundTrip() {
        let manager1 = RecentFilesManager(storageURL: storageURL, autoLoad: false)
        let fileA = tempDirectory.appendingPathComponent("persisted.txt")
        manager1.record(url: fileA)
        manager1.saveSync()

        let manager2 = RecentFilesManager(storageURL: storageURL, autoLoad: true)
        XCTAssertEqual(manager2.entries.count, 1)
        XCTAssertEqual(manager2.entries.first?.title, "persisted.txt")
    }

    func testRemoveAndClear() {
        let manager = RecentFilesManager(storageURL: storageURL, autoLoad: false)
        let fileA = tempDirectory.appendingPathComponent("a.txt")
        let fileB = tempDirectory.appendingPathComponent("b.txt")

        manager.record(url: fileA)
        manager.record(url: fileB)
        manager.remove(id: fileA.standardizedFileURL.path)
        XCTAssertEqual(manager.entries.map(\.title), ["b.txt"])

        manager.clear()
        XCTAssertTrue(manager.entries.isEmpty)
    }
}
