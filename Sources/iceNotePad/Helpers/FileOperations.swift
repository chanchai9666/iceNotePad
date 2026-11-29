import AppKit
import UniformTypeIdentifiers

@MainActor
public class FileOperations {
    public static var onFileSaved: ((URL) -> Void)?
    public static let maxPromptFileSizeBytes = 20 * 1024 * 1024

    public enum CloseConfirmationResult {
        case save
        case discard
        case cancel
    }

    static func showErrorAlert(title: String, message: String, style: NSAlert.Style = .warning) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = style
        alert.runModal()
    }

    public static func fileModificationDate(for url: URL) -> Date? {
        try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
    }

    public static func confirmClose(tab: NoteTab) -> CloseConfirmationResult {
        let alert = NSAlert()
        alert.messageText = "Do you want to save changes to \"\(tab.title)\"?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .save
        case .alertSecondButtonReturn:
            return .discard
        default:
            return .cancel
        }
    }

    @discardableResult
    public static func requestCloseTab(id: UUID, tabManager: TabManager, closeWindowIfLast: Bool = false) -> Bool {
        guard let tab = tabManager.tabs.first(where: { $0.id == id }) else { return true }

        if tabManager.needsSaveConfirmation(for: id) {
            switch confirmClose(tab: tab) {
            case .save:
                var didSave = false
                saveFile(tab: tab, forceSaveAs: false) { savedURL in
                    tabManager.markSaved(id: tab.id, fileURL: savedURL)
                    didSave = true
                }
                if !didSave {
                    return false
                }
            case .discard:
                break
            case .cancel:
                return false
            }
        }

        if closeWindowIfLast && tabManager.tabs.count <= 1 {
            tabManager.closeTab(id: id)
            NSApplication.shared.keyWindow?.performClose(nil)
        } else {
            tabManager.closeTab(id: id)
        }
        return true
    }

    public static func readFileContent(from url: URL) throws -> (content: String, encoding: TextEncoding) {
        let resourceValues = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .fileSizeKey])
        if resourceValues?.isDirectory == true || resourceValues?.isRegularFile == false {
            throw NSError(
                domain: "iceNotePad.FileOperations",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Only regular text files can be opened."]
            )
        }
        if let fileSize = resourceValues?.fileSize, fileSize > maxPromptFileSizeBytes {
            let formatter = ByteCountFormatter()
            formatter.countStyle = .file
            let sizeString = formatter.string(fromByteCount: Int64(fileSize))
            let alert = NSAlert()
            alert.messageText = "Open Large File?"
            alert.informativeText = "\"\(url.lastPathComponent)\" is \(sizeString). Opening very large files may slow down the editor."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Open Anyway")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn {
                throw CancellationError()
            }
        }

        let data = try Data(contentsOf: url)
        return try decodeFileContent(from: data)
    }

    public static func decodeFileContent(from data: Data, preferredEncoding: TextEncoding? = nil) throws -> (content: String, encoding: TextEncoding) {
        if let preferred = preferredEncoding {
            let payload: Data
            if preferred == .utf8 && data.starts(with: [0xEF, 0xBB, 0xBF]) {
                payload = data.dropFirst(3)
            } else if preferred == .utf16LE && data.starts(with: [0xFF, 0xFE]) {
                payload = data.dropFirst(2)
            } else if preferred == .utf16BE && data.starts(with: [0xFE, 0xFF]) {
                payload = data.dropFirst(2)
            } else {
                payload = data
            }
            if let content = String(data: payload, encoding: preferred.stringEncoding) {
                return (content, preferred)
            }
        }

        // UTF-8 BOM
        if data.starts(with: [0xEF, 0xBB, 0xBF]),
           let utf8Content = String(data: data.dropFirst(3), encoding: .utf8) {
            return (utf8Content, .utf8)
        }
        // UTF-16 LE BOM
        if data.starts(with: [0xFF, 0xFE]),
           let utf16LE = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
            return (utf16LE, .utf16LE)
        }
        // UTF-16 BE BOM
        if data.starts(with: [0xFE, 0xFF]),
           let utf16BE = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
            return (utf16BE, .utf16BE)
        }
        // Plain UTF-8
        if let utf8Content = String(data: data, encoding: .utf8) {
            return (utf8Content, .utf8)
        }
        // Thai (Windows 874) when bytes fall in Thai range and decode cleanly
        if data.contains(where: { ($0 >= 0xA1 && $0 <= 0xDA) || ($0 >= 0xDF && $0 <= 0xFB) }),
           let thaiContent = String(data: data, encoding: TextEncoding.windows874.stringEncoding) {
            return (thaiContent, .windows874)
        }
        // Fallback ISO Latin 1
        if let latin1Content = String(data: data, encoding: .isoLatin1) {
            return (latin1Content, .isoLatin1)
        }
        throw NSError(
            domain: "iceNotePad.FileOperations",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Unsupported text encoding or corrupted file."]
        )
    }

    public static func openFile(completion: @escaping (URL, String, TextEncoding) -> Void) {
        let openPanel = NSOpenPanel()
        openPanel.title = "Open Document"
        openPanel.showsResizeIndicator = true
        openPanel.showsHiddenFiles = false
        openPanel.canChooseDirectories = false
        openPanel.canCreateDirectories = false
        openPanel.allowsMultipleSelection = false
        openPanel.allowedContentTypes = [.plainText, .text, .utf8PlainText, .sourceCode]

        if openPanel.runModal() == .OK, let url = openPanel.url {
            do {
                let result = try readFileContent(from: url)
                completion(url, result.content, result.encoding)
            } catch is CancellationError {
                return
            } catch {
                showErrorAlert(title: "Failed to open file", message: error.localizedDescription, style: .warning)
            }
        }
    }

    @discardableResult
    public static func saveFile(tab: NoteTab, forceSaveAs: Bool, completion: @escaping (URL) -> Void) -> Bool {
        if let fileURL = tab.fileURL, !forceSaveAs {
            if let knownDate = tab.fileModificationDate,
               let diskDate = fileModificationDate(for: fileURL),
               diskDate > knownDate.addingTimeInterval(1.0) {
                let alert = NSAlert()
                alert.messageText = "\"\(tab.title)\" has been modified externally"
                alert.informativeText = "Another application changed this file on disk since you opened it. Do you want to overwrite it?"
                alert.alertStyle = .warning
                alert.addButton(withTitle: "Overwrite")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() != .alertFirstButtonReturn {
                    return false
                }
            }
            do {
                try tab.content.write(to: fileURL, atomically: true, encoding: tab.encoding.stringEncoding)
                completion(fileURL)
                onFileSaved?(fileURL)
                return true
            } catch {
                showErrorAlert(title: "Failed to save file", message: error.localizedDescription, style: .critical)
                return false
            }
        }

        let savePanel = NSSavePanel()
        savePanel.title = "Save As"
        savePanel.showsResizeIndicator = true
        savePanel.showsHiddenFiles = false
        savePanel.canCreateDirectories = true
        savePanel.allowedContentTypes = [.plainText]
        savePanel.allowsOtherFileTypes = true

        var defaultName = tab.title
        if !defaultName.contains(".") {
            defaultName += ".txt"
        }
        savePanel.nameFieldStringValue = defaultName

        if savePanel.runModal() == .OK, let url = savePanel.url {
            do {
                try tab.content.write(to: url, atomically: true, encoding: tab.encoding.stringEncoding)
                completion(url)
                onFileSaved?(url)
                return true
            } catch {
                showErrorAlert(title: "Failed to save file", message: error.localizedDescription, style: .critical)
                return false
            }
        }
        return false
    }
}
