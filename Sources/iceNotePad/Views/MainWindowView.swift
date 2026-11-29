import SwiftUI

@MainActor
public struct MainWindowView: View {
    @ObservedObject public var tabManager: TabManager
    @ObservedObject public var settings: AppSettings
    @ObservedObject public var recentFilesManager: RecentFilesManager

    @State private var isFindPresented: Bool = false
    @State private var searchTargetRange: NSRange? = nil
    @State private var findFocusTrigger: UUID = UUID()
    @State private var findNavigation: FindNavigationRequest? = nil
    @State private var replaceRequest: ReplaceRequest? = nil
    @State private var findSearchText: String = ""
    @State private var selectedEditorText: String = ""
    @State private var goToLineRequest: GoToLineRequest? = nil
    @State private var isGoToLinePresented: Bool = false
    @State private var goToLineInput: String = ""

    public init(
        tabManager: TabManager,
        settings: AppSettings? = nil,
        recentFilesManager: RecentFilesManager? = nil
    ) {
        self.tabManager = tabManager
        self.settings = settings ?? .shared
        self.recentFilesManager = recentFilesManager ?? RecentFilesManager(autoLoad: false)
    }

    private var activeTabBinding: Binding<NoteTab>? {
        guard let activeId = tabManager.activeTabId,
              tabManager.tabs.contains(where: { $0.id == activeId }) else {
            return nil
        }
        return Binding(
            get: {
                tabManager.tabs.first(where: { $0.id == activeId }) ?? NoteTab(id: activeId, title: "", content: "")
            },
            set: { updatedTab in
                guard let index = tabManager.tabs.firstIndex(where: { $0.id == activeId }) else {
                    return
                }
                // Keep the dirty-flag rule in TabManager so the binding does not
                // re-implement it differently from updateContent(for:newContent:).
                if tabManager.tabs[index].content != updatedTab.content {
                    tabManager.updateContent(for: activeId, newContent: updatedTab.content)
                }
                var updated = updatedTab
                updated.isModified = tabManager.tabs[index].isModified
                tabManager.tabs[index] = updated
            }
        )
    }

    public var body: some View {
        HStack(spacing: 0) {
            if settings.isSidebarVisible {
                SavedFilesSidebarView(
                    recentFilesManager: recentFilesManager,
                    tabManager: tabManager,
                    onOpenURL: { url in
                        openURLs([url])
                    }
                )
                .transition(.move(edge: .leading))

                Divider()
            }

            GeometryReader { geo in
                VStack(spacing: 0) {
                    // Tab Bar
                    TabBarView(
                        tabManager: tabManager,
                        availableWidth: geo.size.width,
                        isSidebarVisible: settings.isSidebarVisible,
                        onToggleSidebar: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                settings.isSidebarVisible.toggle()
                            }
                        },
                        onFileRenamed: { oldURL, newURL in
                            recentFilesManager.rename(from: oldURL, to: newURL)
                        }
                    )

                    // Find and Replace Bar (when Cmd+F is pressed)
                    if isFindPresented, let tabBinding = activeTabBinding {
                        FindReplaceBarView(
                            isPresented: $isFindPresented,
                            text: tabBinding.content,
                            targetRange: $searchTargetRange,
                            focusTrigger: $findFocusTrigger,
                            navigationRequest: $findNavigation,
                            replaceRequest: $replaceRequest,
                            useEditorReplace: true,
                            searchText: $findSearchText
                        )
                        .id(tabBinding.wrappedValue.id)
                    }

                    // Text Editor Area
                    if let tabBinding = activeTabBinding, let activeId = tabManager.activeTabId {
                        PlainTextEditorView(
                            text: tabBinding.content,
                            searchTargetRange: $searchTargetRange,
                            replaceRequest: $replaceRequest,
                            goToLineRequest: $goToLineRequest,
                            fontSize: settings.fontSize,
                            isMonospace: settings.isMonospace,
                            wordWrap: settings.wordWrap,
                            initialCursorPosition: tabBinding.wrappedValue.cursorPosition,
                            onCursorChange: { line, col in
                                tabManager.updateCursor(for: activeId, line: line, column: col)
                            },
                            onSelectionChange: { selected in
                                selectedEditorText = selected
                            },
                            onOpenFileURLs: { urls in
                                openURLs(urls)
                            }
                        )
                        .id(activeId)
                        .transition(.opacity)
                        .background(Color(NSColor.textBackgroundColor))
                    } else {
                        VStack {
                            Spacer()
                            Text("No document open")
                                .foregroundColor(.secondary)
                            Button("New Tab") {
                                tabManager.newTab()
                            }
                            .padding(.top, 4)
                            Spacer()
                        }
                    }

                    // Bottom Status Bar
                    if let tab = tabManager.activeTab {
                        StatusBarView(
                            line: tab.cursorLine,
                            column: tab.cursorColumn,
                            text: tab.content,
                            encoding: tab.encodingName,
                            settings: settings,
                            onConvertLineEnding: { targetNewline in
                                convertLineEndings(for: tab.id, to: targetNewline)
                            },
                            onSelectEncoding: { newEncoding in
                                changeEncoding(for: tab.id, to: newEncoding)
                            }
                        )
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .frame(minWidth: 500, minHeight: 350)
        .animation(.easeInOut(duration: 0.12), value: tabManager.activeTabId)
        .animation(.easeInOut(duration: 0.18), value: settings.isSidebarVisible)
        .onChange(of: tabManager.activeTabId) { _ in
            searchTargetRange = nil
            selectedEditorText = ""
        }
        .alert("Go to Line", isPresented: $isGoToLinePresented) {
            TextField("Line number", text: $goToLineInput)
            Button("Go") {
                if let lineNum = Int(goToLineInput.trimmingCharacters(in: .whitespacesAndNewlines)), lineNum >= 1 {
                    goToLineRequest = GoToLineRequest(line: lineNum)
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Enter a line number to jump to.")
        }
        // Keyboard Shortcuts
        .background(
            ZStack {
                Button("") {
                    if !selectedEditorText.isEmpty {
                        findSearchText = selectedEditorText
                    }
                    withAnimation {
                        isFindPresented = true
                        findFocusTrigger = UUID()
                    }
                }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)

                Button("") {
                    goToLineInput = "\(tabManager.activeTab?.cursorLine ?? 1)"
                    isGoToLinePresented = true
                }
                .keyboardShortcut("l", modifiers: .command)
                .opacity(0)

                Button("") {
                    navigateFind(.next)
                }
                .keyboardShortcut("g", modifiers: .command)
                .opacity(0)

                Button("") {
                    navigateFind(.previous)
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .opacity(0)

                Button("") {
                    if isFindPresented {
                        withAnimation { isFindPresented = false }
                        searchTargetRange = nil
                    }
                }
                .keyboardShortcut(.escape, modifiers: [])
                .opacity(0)
            }
        )
    }

    private func openURLs(_ urls: [URL]) {
        for url in urls {
            do {
                let result = try FileOperations.readFileContent(from: url)
                tabManager.openDocument(url: url, content: result.content, encoding: result.encoding)
            } catch is CancellationError {
                continue
            } catch {
                FileOperations.showErrorAlert(
                    title: "Failed to open file",
                    message: error.localizedDescription
                )
            }
        }
    }

    private func navigateFind(_ direction: FindNavigationDirection) {
        guard isFindPresented else {
            if !selectedEditorText.isEmpty {
                findSearchText = selectedEditorText
            }
            withAnimation { isFindPresented = true }
            findFocusTrigger = UUID()
            return
        }
        findNavigation = FindNavigationRequest(direction: direction, token: UUID())
    }

    private func convertLineEndings(for tabId: UUID, to targetNewline: String) {
        guard let tab = tabManager.tabs.first(where: { $0.id == tabId }) else { return }
        let normalized = tab.content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let converted = targetNewline == "\r\n"
            ? normalized.replacingOccurrences(of: "\n", with: "\r\n")
            : normalized
        if converted != tab.content {
            tabManager.updateContent(for: tabId, newContent: converted)
        }
    }

    private func changeEncoding(for tabId: UUID, to newEncoding: TextEncoding) {
        guard let idx = tabManager.tabs.firstIndex(where: { $0.id == tabId }) else { return }
        let tab = tabManager.tabs[idx]
        if let url = tab.fileURL, !tab.isModified,
           let data = try? Data(contentsOf: url),
           let decoded = try? FileOperations.decodeFileContent(from: data, preferredEncoding: newEncoding) {
            tabManager.tabs[idx].content = decoded.content
            tabManager.tabs[idx].encoding = decoded.encoding
            tabManager.tabs[idx].isModified = false
        } else {
            tabManager.tabs[idx].encoding = newEncoding
        }
    }
}
