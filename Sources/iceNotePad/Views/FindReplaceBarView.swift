import SwiftUI

public enum FindNavigationDirection: Equatable, Sendable {
    case next
    case previous
}

public struct FindNavigationRequest: Equatable, Sendable {
    public let direction: FindNavigationDirection
    public let token: UUID

    public init(direction: FindNavigationDirection, token: UUID = UUID()) {
        self.direction = direction
        self.token = token
    }
}

public enum ReplaceMode: Equatable, Sendable {
    case single(range: NSRange, replacement: String)
    case all(searchText: String, replacement: String, matchCase: Bool)
}

public struct ReplaceRequest: Equatable, Sendable {
    public let mode: ReplaceMode
    public let token: UUID

    public init(mode: ReplaceMode, token: UUID = UUID()) {
        self.mode = mode
        self.token = token
    }
}

public struct FindReplaceBarView: View {
    @Binding public var isPresented: Bool
    @Binding public var text: String
    @Binding public var targetRange: NSRange?
    @Binding public var focusTrigger: UUID
    @Binding public var navigationRequest: FindNavigationRequest?
    @Binding public var replaceRequest: ReplaceRequest?
    public var useEditorReplace: Bool
    @Binding public var searchText: String

    @FocusState private var isSearchFieldFocused: Bool

    @State private var replaceText: String = ""
    @State private var isReplaceExpanded: Bool = false
    @State private var matchCase: Bool = false
    @State private var matchCount: Int = 0
    @State private var currentMatchIndex: Int = 0
    @State private var isExpandHovering: Bool = false

    public init(
        isPresented: Binding<Bool>,
        text: Binding<String>,
        targetRange: Binding<NSRange?> = .constant(nil),
        focusTrigger: Binding<UUID> = .constant(UUID()),
        navigationRequest: Binding<FindNavigationRequest?> = .constant(nil),
        replaceRequest: Binding<ReplaceRequest?> = .constant(nil),
        useEditorReplace: Bool = false,
        searchText: Binding<String>? = nil
    ) {
        self._isPresented = isPresented
        self._text = text
        self._targetRange = targetRange
        self._focusTrigger = focusTrigger
        self._navigationRequest = navigationRequest
        self._replaceRequest = replaceRequest
        self.useEditorReplace = useEditorReplace
        if let searchText = searchText {
            self._searchText = searchText
        } else {
            self._searchText = .constant("")
        }
    }

    private func findMatches() -> [Range<String.Index>] {
        guard !searchText.isEmpty else { return [] }
        var ranges: [Range<String.Index>] = []
        var searchStartIndex = text.startIndex

        let options: String.CompareOptions = matchCase ? [] : [.caseInsensitive]

        while searchStartIndex < text.endIndex,
              let range = text.range(of: searchText, options: options, range: searchStartIndex..<text.endIndex) {
            ranges.append(range)
            searchStartIndex = range.upperBound
        }
        return ranges
    }

    private func highlightCurrentMatch(matches: [Range<String.Index>]) {
        guard !matches.isEmpty, currentMatchIndex < matches.count else {
            targetRange = nil
            return
        }
        let range = matches[currentMatchIndex]
        targetRange = NSRange(range, in: text)
    }

    private func updateMatchCount() {
        let matches = findMatches()
        matchCount = matches.count
        if matchCount == 0 {
            currentMatchIndex = 0
            targetRange = nil
        } else {
            if currentMatchIndex >= matchCount {
                currentMatchIndex = 0
            }
            highlightCurrentMatch(matches: matches)
        }
    }

    private func selectNextMatch() {
        let matches = findMatches()
        guard !matches.isEmpty else { return }
        if targetRange == nil {
            highlightCurrentMatch(matches: matches)
        } else {
            currentMatchIndex = (currentMatchIndex + 1) % matches.count
            highlightCurrentMatch(matches: matches)
        }
    }

    private func selectPreviousMatch() {
        let matches = findMatches()
        guard !matches.isEmpty else { return }
        currentMatchIndex = (currentMatchIndex - 1 + matches.count) % matches.count
        highlightCurrentMatch(matches: matches)
    }

    private func replaceCurrent() {
        let matches = findMatches()
        guard !matches.isEmpty, currentMatchIndex < matches.count else { return }
        let range = matches[currentMatchIndex]
        if useEditorReplace {
            let nsRange = NSRange(range, in: text)
            replaceRequest = ReplaceRequest(mode: .single(range: nsRange, replacement: replaceText))
        } else {
            text.replaceSubrange(range, with: replaceText)
            updateMatchCount()
        }
    }

    private func replaceAll() {
        guard !searchText.isEmpty else { return }
        if useEditorReplace {
            replaceRequest = ReplaceRequest(
                mode: .all(searchText: searchText, replacement: replaceText, matchCase: matchCase)
            )
        } else {
            if matchCase {
                text = text.replacingOccurrences(of: searchText, with: replaceText)
            } else {
                text = text.replacingOccurrences(of: searchText, with: replaceText, options: .caseInsensitive)
            }
            updateMatchCount()
        }
    }

    public var body: some View {
        VStack(spacing: 6) {
            // Find Row
            HStack(spacing: 8) {
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isReplaceExpanded.toggle()
                    }
                }) {
                    Image(systemName: isReplaceExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(isExpandHovering ? .primary : .secondary)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(isExpandHovering ? Color.primary.opacity(0.08) : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    isExpandHovering = hovering
                }
                .help("Toggle Replace")

                HStack {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(.secondary)
                        .font(.system(size: 11))

                    TextField("Find", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($isSearchFieldFocused)
                        .onSubmit {
                            selectNextMatch()
                            isSearchFieldFocused = true
                        }
                        .onChange(of: searchText) { _ in
                            updateMatchCount()
                        }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(NSColor.controlBackgroundColor))
                .cornerRadius(5)
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(Color(NSColor.separatorColor), lineWidth: 1)
                )
                .frame(width: 220)

                // Match count indicator
                if !searchText.isEmpty {
                    Text(matchCount > 0 ? "Match \(currentMatchIndex + 1) of \(matchCount)" : "No matches")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .frame(minWidth: 70, alignment: .leading)
                }

                // Previous Match Button
                Button(action: selectPreviousMatch) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .disabled(matchCount == 0)
                .help("Previous Match (Cmd+Shift+G)")

                // Next Match Button
                Button(action: selectNextMatch) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.borderless)
                .disabled(matchCount == 0)
                .help("Next Match (Cmd+G)")

                // Match Case Toggle
                Toggle(isOn: $matchCase) {
                    Text("Aa")
                        .font(.system(size: 11, weight: .bold))
                }
                .toggleStyle(.button)
                .help("Match Case")
                .onChange(of: matchCase) { _ in
                    updateMatchCount()
                }

                Spacer()

                // Close Button
                Button(action: {
                    isPresented = false
                    targetRange = nil
                }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Close (Esc)")
            }

            // Replace Row
            if isReplaceExpanded {
                HStack(spacing: 8) {
                    Spacer().frame(width: 24)

                    HStack {
                        Image(systemName: "pencil")
                            .foregroundColor(.secondary)
                            .font(.system(size: 11))

                        TextField("Replace", text: $replaceText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(NSColor.controlBackgroundColor))
                    .cornerRadius(5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(Color(NSColor.separatorColor), lineWidth: 1)
                    )
                    .frame(width: 220)

                    Button("Replace") {
                        replaceCurrent()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(matchCount == 0)

                    Button("Replace All") {
                        replaceAll()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(matchCount == 0)

                    Spacer()
                }
            }
        }
        .padding(8)
        .background(Color(NSColor.windowBackgroundColor))
        .overlay(
            Rectangle()
                .frame(height: 1)
                .foregroundColor(Color(NSColor.separatorColor)),
            alignment: .bottom
        )
        .onAppear {
            updateMatchCount()
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: focusTrigger) { _ in
            updateMatchCount()
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: text) { _ in
            // Keep "Match X of Y" and the highlighted range in sync when the
            // document changes underneath the find bar.
            updateMatchCount()
        }
        .onChange(of: navigationRequest) { request in
            guard let request = request else { return }
            switch request.direction {
            case .next:
                selectNextMatch()
            case .previous:
                selectPreviousMatch()
            }
        }
    }
}
