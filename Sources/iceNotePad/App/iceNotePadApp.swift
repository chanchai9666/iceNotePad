import SwiftUI
import AppKit

@main
struct iceNotePadApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var tabManager = TabManager()
    @StateObject private var settings = AppSettings.shared
    @StateObject private var recentFilesManager = RecentFilesManager()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("iceNotePad", id: "main") {
            MainWindowView(tabManager: tabManager, settings: settings, recentFilesManager: recentFilesManager)
                .onAppear {
                    appDelegate.tabManager = tabManager
                    appDelegate.onReopenMainWindow = {
                        openWindow(id: "main")
                        NSApplication.shared.activate(ignoringOtherApps: true)
                    }
                    FileOperations.onFileSaved = { url in
                        recentFilesManager.record(url: url)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    tabManager.saveSessionSync()
                    recentFilesManager.saveSync()
                }
        }
        .handlesExternalEvents(matching: [])
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            IceNotePadCommands(tabManager: tabManager, settings: settings)
        }
    }
}
