import SwiftUI

public struct IceNotePadCommands: Commands {
    @ObservedObject public var tabManager: TabManager
    @ObservedObject public var settings: AppSettings
    @Environment(\.openWindow) private var openWindow

    public init(tabManager: TabManager, settings: AppSettings? = nil) {
        self.tabManager = tabManager
        self.settings = settings ?? .shared
    }

    private func ensureMainWindowOpen() {
        if NSApplication.shared.windows.allSatisfy({ !($0.isVisible && $0.canBecomeMain) }) {
            openWindow(id: "main")
            NSApplication.shared.activate(ignoringOtherApps: true)
        }
    }

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab") {
                ensureMainWindowOpen()
                tabManager.newTab()
            }
            .keyboardShortcut("t", modifiers: .command)

            Button("New Window / Tab") {
                ensureMainWindowOpen()
                tabManager.newTab()
            }
            .keyboardShortcut("n", modifiers: .command)

            Button("Open...") {
                FileOperations.openFile { url, content, encoding in
                    ensureMainWindowOpen()
                    tabManager.openDocument(url: url, content: content, encoding: encoding)
                }
            }
            .keyboardShortcut("o", modifiers: .command)

            Divider()

            Button("Save") {
                saveActiveTab(forceSaveAs: false)
            }
            .keyboardShortcut("s", modifiers: .command)

            Button("Save As...") {
                saveActiveTab(forceSaveAs: true)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Divider()

            Button("Close Tab") {
                if let activeId = tabManager.activeTabId {
                    FileOperations.requestCloseTab(id: activeId, tabManager: tabManager, closeWindowIfLast: true)
                } else {
                    NSApplication.shared.keyWindow?.performClose(nil)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
        }

        CommandMenu("View") {
            Button("Zoom In") {
                settings.zoomIn()
            }
            .keyboardShortcut("+", modifiers: .command)

            Button("Zoom Out") {
                settings.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)

            Button("Restore Default Zoom") {
                settings.zoomReset()
            }
            .keyboardShortcut("0", modifiers: .command)

            Divider()

            Toggle("Saved Files Sidebar", isOn: $settings.isSidebarVisible)
                .keyboardShortcut("b", modifiers: .command)
            Toggle("Word Wrap", isOn: $settings.wordWrap)
            Toggle("Monospaced Font", isOn: $settings.isMonospace)
        }

        CommandMenu("Tabs") {
            Button("Next Tab") {
                tabManager.selectNextTab()
            }
            .keyboardShortcut("]", modifiers: [.command, .shift])

            Button("Previous Tab") {
                tabManager.selectPreviousTab()
            }
            .keyboardShortcut("[", modifiers: [.command, .shift])

            Divider()

            ForEach(0..<min(tabManager.tabs.count, 9), id: \.self) { index in
                Button(tabManager.tabs[index].title) {
                    tabManager.selectTab(index: index)
                }
                .keyboardShortcut(KeyEquivalent(Character(UnicodeScalar(49 + index)!)), modifiers: .command)
            }
        }
    }

    private func saveActiveTab(forceSaveAs: Bool) {
        guard let active = tabManager.activeTab else { return }
        FileOperations.saveFile(tab: active, forceSaveAs: forceSaveAs) { savedURL in
            tabManager.markSaved(id: active.id, fileURL: savedURL)
        }
    }
}
