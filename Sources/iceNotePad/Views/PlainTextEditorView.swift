import SwiftUI
import AppKit

public struct GoToLineRequest: Equatable, Sendable {
    public let line: Int
    public let token: UUID

    public init(line: Int, token: UUID = UUID()) {
        self.line = line
        self.token = token
    }
}

// Custom NSTextView ensuring pure plain text input and stripping rich text
public class PlainTextView: NSTextView {
    public var onCursorChange: ((Int, Int) -> Void)?
    public var onOpenFileURLs: (([URL]) -> Void)?

    public override func paste(_ sender: Any?) {
        // Enforce plain text paste: strip all styling/attributes
        if let string = NSPasteboard.general.string(forType: .string) {
            self.insertText(string, replacementRange: self.selectedRange())
        }
    }

    public override func pasteAsPlainText(_ sender: Any?) {
        paste(sender)
    }

    public override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if type == .string, let string = pboard.string(forType: .string) {
            self.insertText(string, replacementRange: self.selectedRange())
            return true
        }
        return false
    }

    public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        return [.string]
    }

    public override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        return [.string, .fileURL]
    }

    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pboard = sender.draggingPasteboard
        if let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            onOpenFileURLs?(urls)
            return true
        }
        if let string = pboard.string(forType: .string) {
            self.insertText(string, replacementRange: self.selectedRange())
            return true
        }
        return super.performDragOperation(sender)
    }

    public func calculateCursorPosition() {
        let text = self.string as NSString
        let location = min(self.selectedRange().location, text.length)
        var line = 1
        var lastNewlineEnd = 0
        for i in 0..<location {
            if text.character(at: i) == 0x000A {
                line += 1
                lastNewlineEnd = i + 1
            }
        }
        let column = (location - lastNewlineEnd) + 1
        onCursorChange?(line, column)
    }

    /// Performs an undo-safe text replacement via NSTextStorage so Cmd+Z continues to work.
    public func applyUndoableReplace(_ mode: ReplaceMode) {
        switch mode {
        case .single(let range, let replacement):
            let nsString = self.string as NSString
            guard range.location != NSNotFound,
                  range.location + range.length <= nsString.length else {
                return
            }
            if self.shouldChangeText(in: range, replacementString: replacement) {
                self.textStorage?.replaceCharacters(in: range, with: replacement)
                self.didChangeText()
                let newCursor = range.location + (replacement as NSString).length
                self.setSelectedRange(NSRange(location: newCursor, length: 0))
            }
        case .all(let searchText, let replacement, let matchCase):
            guard !searchText.isEmpty else { return }
            let nsString = self.string as NSString
            let options: NSString.CompareOptions = matchCase ? [] : [.caseInsensitive]
            var ranges: [NSRange] = []
            var searchStart = 0
            while searchStart < nsString.length {
                let searchRange = NSRange(location: searchStart, length: nsString.length - searchStart)
                let found = nsString.range(of: searchText, options: options, range: searchRange)
                if found.location == NSNotFound { break }
                ranges.append(found)
                searchStart = found.location + max(found.length, 1)
            }
            guard !ranges.isEmpty else { return }

            self.undoManager?.beginUndoGrouping()
            for range in ranges.reversed() {
                if self.shouldChangeText(in: range, replacementString: replacement) {
                    self.textStorage?.replaceCharacters(in: range, with: replacement)
                }
            }
            self.didChangeText()
            self.undoManager?.endUndoGrouping()
        }
    }

    /// Paints a persistent find highlight without touching the text storage,
    /// so plain-text content and undo history stay untouched.
    public func setSearchHighlight(_ range: NSRange?) {
        guard let layoutManager = self.layoutManager else { return }

        let fullRange = NSRange(location: 0, length: (self.string as NSString).length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)

        guard let range = range,
              range.location != NSNotFound,
              range.length > 0,
              range.location + range.length <= fullRange.length else {
            return
        }

        layoutManager.addTemporaryAttribute(
            .backgroundColor,
            value: NSColor.findHighlightColor,
            forCharacterRange: range
        )
    }

    /// UTF-16 offset for a one-based line/column pair, clamped to the text length.
    public func characterOffset(for position: TextPosition) -> Int {
        let text = self.string as NSString
        let targetLine = max(1, position.line)
        var offset = 0
        var line = 1

        while line < targetLine {
            let remaining = NSRange(location: offset, length: text.length - offset)
            let newline = text.range(of: "\n", options: [], range: remaining)
            if newline.location == NSNotFound {
                return text.length
            }
            offset = newline.location + newline.length
            line += 1
        }

        return min(offset + max(0, position.column - 1), text.length)
    }
}

public struct PlainTextEditorView: NSViewRepresentable {
    @Binding public var text: String
    @Binding public var searchTargetRange: NSRange?
    @Binding public var replaceRequest: ReplaceRequest?
    @Binding public var goToLineRequest: GoToLineRequest?
    public var fontSize: Double
    public var isMonospace: Bool
    public var wordWrap: Bool
    public var initialCursorPosition: TextPosition?
    public var onCursorChange: ((Int, Int) -> Void)?
    public var onSelectionChange: ((String) -> Void)?
    public var onOpenFileURLs: (([URL]) -> Void)?

    public init(
        text: Binding<String>,
        searchTargetRange: Binding<NSRange?> = .constant(nil),
        replaceRequest: Binding<ReplaceRequest?> = .constant(nil),
        goToLineRequest: Binding<GoToLineRequest?> = .constant(nil),
        fontSize: Double = 14.0,
        isMonospace: Bool = true,
        wordWrap: Bool = true,
        initialCursorPosition: TextPosition? = nil,
        onCursorChange: ((Int, Int) -> Void)? = nil,
        onSelectionChange: ((String) -> Void)? = nil,
        onOpenFileURLs: (([URL]) -> Void)? = nil
    ) {
        self._text = text
        self._searchTargetRange = searchTargetRange
        self._replaceRequest = replaceRequest
        self._goToLineRequest = goToLineRequest
        self.fontSize = fontSize
        self.isMonospace = isMonospace
        self.wordWrap = wordWrap
        self.initialCursorPosition = initialCursorPosition
        self.onCursorChange = onCursorChange
        self.onSelectionChange = onSelectionChange
        self.onOpenFileURLs = onOpenFileURLs
    }

    private func applySearchHighlight(_ range: NSRange?, to textView: PlainTextView) {
        let length = (textView.string as NSString).length
        if let range = range,
           range.location != NSNotFound,
           range.location + range.length <= length {
            textView.scrollRangeToVisible(range)
            textView.setSearchHighlight(range)
        } else {
            textView.setSearchHighlight(nil)
        }
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = !wordWrap
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false

        let contentSize = scrollView.contentSize
        let textView = PlainTextView(frame: NSRect(origin: .zero, size: contentSize))
        textView.minSize = NSSize(width: 0.0, height: contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = !wordWrap
        textView.autoresizingMask = wordWrap ? [.width] : []

        if wordWrap {
            textView.textContainer?.containerSize = NSSize(width: contentSize.width, height: CGFloat.greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = true
        } else {
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.textContainer?.widthTracksTextView = false
        }

        textView.delegate = context.coordinator
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsImageEditing = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 12, height: 10)

        textView.font = AppSettings.font(size: CGFloat(fontSize), isMonospace: isMonospace)
        textView.textColor = .textColor
        textView.string = text

        if let initialCursorPosition = initialCursorPosition {
            let offset = textView.characterOffset(for: initialCursorPosition)
            textView.setSelectedRange(NSRange(location: offset, length: 0))
        }

        textView.onCursorChange = { line, col in
            context.coordinator.parent.onCursorChange?(line, col)
        }
        textView.onOpenFileURLs = { urls in
            context.coordinator.parent.onOpenFileURLs?(urls)
        }

        context.coordinator.textView = textView
        scrollView.documentView = textView

        DispatchQueue.main.async {
            textView.calculateCursorPosition()
        }

        return scrollView
    }

    public func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let textView = nsView.documentView as? PlainTextView else { return }
        context.coordinator.parent = self

        // Update font if changed
        let font = AppSettings.font(size: CGFloat(fontSize), isMonospace: isMonospace)
        if textView.font?.pointSize != CGFloat(fontSize) || textView.font != font {
            textView.font = font
        }

        // Update word wrap if changed
        if nsView.hasHorizontalScroller == wordWrap {
            nsView.hasHorizontalScroller = !wordWrap
            textView.isHorizontallyResizable = !wordWrap
            textView.autoresizingMask = wordWrap ? [.width] : []
            if wordWrap {
                textView.textContainer?.containerSize = NSSize(width: nsView.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
                textView.textContainer?.widthTracksTextView = true
            } else {
                textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
                textView.textContainer?.widthTracksTextView = false
            }
        }

        // Handle undo-safe Find & Replace requests
        if let req = replaceRequest, req.token != context.coordinator.lastReplaceToken {
            context.coordinator.lastReplaceToken = req.token
            textView.applyUndoableReplace(req.mode)
        }

        // Handle Go to Line requests
        if let lineReq = goToLineRequest, lineReq.token != context.coordinator.lastGoToLineToken {
            context.coordinator.lastGoToLineToken = lineReq.token
            let offset = textView.characterOffset(for: TextPosition(line: lineReq.line, column: 1))
            let range = NSRange(location: offset, length: 0)
            textView.setSelectedRange(range)
            textView.scrollRangeToVisible(range)
            textView.window?.makeFirstResponder(textView)
            textView.calculateCursorPosition()
        }

        // Update text without disrupting cursor position
        var textDidChange = false
        if textView.string != text {
            let selectedRange = textView.selectedRange()
            textView.string = text
            textDidChange = true
            let strLength = (text as NSString).length
            if selectedRange.location + selectedRange.length <= strLength {
                textView.setSelectedRange(selectedRange)
            }
        }

        // Highlight the current search match with a temporary background attribute.
        // This keeps the colour constant regardless of which control has focus,
        // instead of mixing the transient find indicator with the selection colour.
        let target = searchTargetRange
        if target != context.coordinator.lastTargetRange {
            context.coordinator.lastTargetRange = target
            applySearchHighlight(target, to: textView)
        } else if textDidChange, let target = target {
            // Replacing the string clears temporary attributes, so repaint.
            applySearchHighlight(target, to: textView)
        }
    }

    public class Coordinator: NSObject, NSTextViewDelegate {
        var parent: PlainTextEditorView
        weak var textView: PlainTextView?
        var lastTargetRange: NSRange?
        var lastReplaceToken: UUID?
        var lastGoToLineToken: UUID?

        init(_ parent: PlainTextEditorView) {
            self.parent = parent
        }

        public func textDidChange(_ notification: Notification) {
            guard let textView = textView else { return }
            let currentString = textView.string
            if parent.text != currentString {
                parent.text = currentString
            }
            textView.calculateCursorPosition()
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView = textView else { return }
            textView.calculateCursorPosition()
            if let onSelectionChange = parent.onSelectionChange {
                let range = textView.selectedRange()
                let nsString = textView.string as NSString
                if range.length > 0, range.length <= 200, range.location + range.length <= nsString.length {
                    let selected = nsString.substring(with: range)
                    if !selected.contains("\n") && !selected.contains("\r") {
                        onSelectionChange(selected)
                    }
                } else if range.length == 0 {
                    onSelectionChange("")
                }
            }
        }
    }
}
