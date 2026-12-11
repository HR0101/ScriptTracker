import AppKit
import SwiftUI

public struct StudioTextEditorConfiguration: Equatable, Sendable {
    public var fontSize: CGFloat
    public var lineSpacing: CGFloat

    public init(fontSize: CGFloat = 15.5, lineSpacing: CGFloat = 8) {
        self.fontSize = fontSize
        self.lineSpacing = lineSpacing
    }
}

@MainActor
public final class StudioTextEditorController: ObservableObject {
    weak var textView: NSTextView?

    public init() {}

    public func insertSnippetAtCaret(_ snippet: String, needsNewline: Bool, actionName: String) {
        guard let textView, let textStorage = textView.textStorage else { return }

        let currentSelection = textView.selectedRange()
        let safeLocation = currentSelection.location == NSNotFound
            ? textStorage.length
            : min(max(0, currentSelection.location), textStorage.length)
        let safeLength = currentSelection.location == NSNotFound
            ? 0
            : min(max(0, currentSelection.length), textStorage.length - safeLocation)
        let targetRange = NSRange(location: safeLocation, length: safeLength)

        var insertion = snippet
        if needsNewline, safeLocation > 0 {
            let previousChar = (textStorage.string as NSString).character(at: safeLocation - 1)
            let isNewline = previousChar == 0x000A || previousChar == 0x000D
            if !isNewline {
                insertion = "\n" + snippet
            }
        }

        let undoManager = textView.undoManager
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }

        guard textView.shouldChangeText(in: targetRange, replacementString: insertion) else { return }

        let attributes = textView.typingAttributes
        textStorage.beginEditing()
        textStorage.replaceCharacters(
            in: targetRange,
            with: NSAttributedString(string: insertion, attributes: attributes)
        )
        textStorage.endEditing()

        undoManager?.setActionName(actionName)
        textView.didChangeText()

        let caretLocation = targetRange.location + (insertion as NSString).length
        let newCaretRange = NSRange(location: caretLocation, length: 0)
        textView.setSelectedRange(newCaretRange)
        textView.scrollRangeToVisible(newCaretRange)
    }

    public func replaceRange(_ range: NSRange, with replacement: String, actionName: String) {
        guard let textView, let textStorage = textView.textStorage else { return }
        guard Self.isValidRange(range, inLength: textStorage.length) else { return }

        let undoManager = textView.undoManager
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }

        guard textView.shouldChangeText(in: range, replacementString: replacement) else { return }

        let attributes = textView.typingAttributes
        textStorage.beginEditing()
        textStorage.replaceCharacters(
            in: range,
            with: NSAttributedString(string: replacement, attributes: attributes)
        )
        textStorage.endEditing()

        undoManager?.setActionName(actionName)
        textView.didChangeText()

        let replacedRange = NSRange(location: range.location, length: (replacement as NSString).length)
        textView.setSelectedRange(replacedRange)
        textView.scrollRangeToVisible(replacedRange)
    }

    public func replaceAllMatches(ranges: [NSRange], replacement: String, actionName: String) {
        guard let textView, let textStorage = textView.textStorage else { return }

        let totalLength = textStorage.length
        let sortedRanges = ranges
            .filter { Self.isValidRange($0, inLength: totalLength) }
            .sorted { $0.location > $1.location }

        guard !sortedRanges.isEmpty else { return }

        let valueRanges = sortedRanges.map { NSValue(range: $0) }
        let replacementStrings = Array(repeating: replacement, count: sortedRanges.count)

        let undoManager = textView.undoManager
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }

        guard textView.shouldChangeText(inRanges: valueRanges, replacementStrings: replacementStrings) else {
            return
        }

        let attributes = textView.typingAttributes
        textStorage.beginEditing()
        for range in sortedRanges {
            textStorage.replaceCharacters(
                in: range,
                with: NSAttributedString(string: replacement, attributes: attributes)
            )
        }
        textStorage.endEditing()

        undoManager?.setActionName(actionName)
        textView.didChangeText()
    }

    public func scrollToAndSelect(_ range: NSRange) {
        guard let textView, let textStorage = textView.textStorage else { return }
        guard Self.isValidRange(range, inLength: textStorage.length) else { return }

        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    public func applySearchHighlights(matches: [NSRange], activeIndex: Int?) {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let textStorage = textView.textStorage else {
            return
        }

        let totalLength = textStorage.length
        if totalLength > 0 {
            layoutManager.removeTemporaryAttribute(
                .backgroundColor,
                forCharacterRange: NSRange(location: 0, length: totalLength)
            )
        }

        let normalHighlight = NSColor.systemPurple.withAlphaComponent(0.28)
        let activeHighlight = NSColor.systemCyan.withAlphaComponent(0.45)

        for (index, range) in matches.enumerated() {
            guard range.length > 0, Self.isValidRange(range, inLength: totalLength) else { continue }
            let color = (index == activeIndex) ? activeHighlight : normalHighlight
            layoutManager.addTemporaryAttribute(
                .backgroundColor,
                value: color,
                forCharacterRange: range
            )
        }
    }

    public func clearSearchHighlights() {
        guard let textView,
              let layoutManager = textView.layoutManager,
              let textStorage = textView.textStorage,
              textStorage.length > 0 else {
            return
        }

        layoutManager.removeTemporaryAttribute(
            .backgroundColor,
            forCharacterRange: NSRange(location: 0, length: textStorage.length)
        )
    }

    public func focusEditor() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    private static func isValidRange(_ range: NSRange, inLength length: Int) -> Bool {
        range.location != NSNotFound &&
        range.location >= 0 &&
        range.length >= 0 &&
        NSMaxRange(range) <= length
    }
}

public struct StudioTextEditor: NSViewRepresentable {
    @Binding public var text: String
    public let configuration: StudioTextEditorConfiguration
    @ObservedObject public var controller: StudioTextEditorController
    public var isEditable: Bool
    public let onSelectionChange: (NSRange) -> Void

    public init(
        text: Binding<String>,
        configuration: StudioTextEditorConfiguration,
        controller: StudioTextEditorController,
        isEditable: Bool = true,
        onSelectionChange: @escaping (NSRange) -> Void = { _ in }
    ) {
        self._text = text
        self.configuration = configuration
        self.controller = controller
        self.isEditable = isEditable
        self.onSelectionChange = onSelectionChange
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    public func makeNSView(context: Context) -> NSScrollView {
        // TextKit 1 explicit stack for deterministic layoutManager temporary attributes
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(
            containerSize: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        layoutManager.addTextContainer(textContainer)

        let textView = NSTextView(frame: .zero, textContainer: textContainer)
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 24, height: 16)

        textView.isEditable = isEditable
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = false
        textView.usesFindPanel = false
        textView.usesFontPanel = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false

        textView.drawsBackground = false
        textView.backgroundColor = .clear

        let inkPrimary = NSColor(StudioPalette.inkPrimary)
        let accentColor = NSColor(StudioPalette.obsidianPurpleBright)
        textView.textColor = inkPrimary
        textView.insertionPointColor = accentColor
        textView.selectedTextAttributes = [
            .backgroundColor: accentColor.withAlphaComponent(0.32),
            .foregroundColor: inkPrimary
        ]

        let attributes = Self.textAttributes(for: configuration)
        textView.font = attributes[.font] as? NSFont
        textView.defaultParagraphStyle = attributes[.paragraphStyle] as? NSParagraphStyle
        textView.typingAttributes = attributes

        let undoManager = textView.undoManager
        undoManager?.disableUndoRegistration()
        textStorage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        undoManager?.enableUndoRegistration()

        textView.delegate = context.coordinator
        context.coordinator.lastAppliedConfiguration = configuration
        controller.textView = textView

        let scrollView = NSScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.documentView = textView

        return scrollView
    }

    public func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }

        context.coordinator.parent = self
        controller.textView = textView

        if textView.isEditable != isEditable {
            textView.isEditable = isEditable
        }

        guard !context.coordinator.isPropagatingToSwiftUI else { return }
        guard !textView.hasMarkedText() else { return }

        context.coordinator.isUpdatingFromSwiftUI = true
        defer { context.coordinator.isUpdatingFromSwiftUI = false }

        let configChanged = context.coordinator.lastAppliedConfiguration != configuration
        let attributes = Self.textAttributes(for: configuration)

        if configChanged {
            Self.applyTypography(attributes: attributes, to: textView)
            context.coordinator.lastAppliedConfiguration = configuration
        }

        if textView.string != text, let textStorage = textView.textStorage {
            let previousSelection = textView.selectedRange()
            let undoManager = textView.undoManager
            undoManager?.disableUndoRegistration()
            textStorage.beginEditing()
            textStorage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
            textStorage.endEditing()
            undoManager?.enableUndoRegistration()

            let newLength = textStorage.length
            let clampedLocation = min(max(0, previousSelection.location), newLength)
            let clampedLength = min(max(0, previousSelection.length), newLength - clampedLocation)
            textView.setSelectedRange(NSRange(location: clampedLocation, length: clampedLength))
        }
    }

    private static func textAttributes(
        for configuration: StudioTextEditorConfiguration
    ) -> [NSAttributedString.Key: Any] {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = configuration.lineSpacing

        return [
            .font: NSFont.systemFont(ofSize: configuration.fontSize, weight: .regular),
            .foregroundColor: NSColor(StudioPalette.inkPrimary),
            .paragraphStyle: paragraphStyle
        ]
    }

    private static func applyTypography(
        attributes: [NSAttributedString.Key: Any],
        to textView: NSTextView
    ) {
        let font = attributes[.font] as? NSFont
        let paragraphStyle = attributes[.paragraphStyle] as? NSParagraphStyle
        let inkPrimary = NSColor(StudioPalette.inkPrimary)
        let accentColor = NSColor(StudioPalette.obsidianPurpleBright)

        let undoManager = textView.undoManager
        undoManager?.disableUndoRegistration()
        defer { undoManager?.enableUndoRegistration() }

        textView.font = font
        textView.textColor = inkPrimary
        textView.insertionPointColor = accentColor
        textView.defaultParagraphStyle = paragraphStyle
        textView.typingAttributes = attributes

        if let textStorage = textView.textStorage, textStorage.length > 0 {
            let fullRange = NSRange(location: 0, length: textStorage.length)
            textStorage.beginEditing()
            textStorage.addAttributes(attributes, range: fullRange)
            textStorage.endEditing()
        }
    }

    @MainActor
    public final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: StudioTextEditor
        var isPropagatingToSwiftUI = false
        var isUpdatingFromSwiftUI = false
        var lastAppliedConfiguration: StudioTextEditorConfiguration?

        init(parent: StudioTextEditor) {
            self.parent = parent
        }

        public func textDidChange(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI else { return }
            guard let textView = notification.object as? NSTextView else { return }
            guard !textView.hasMarkedText() else { return }

            let updatedText = textView.string
            guard parent.text != updatedText else { return }

            isPropagatingToSwiftUI = true
            parent.text = updatedText
            isPropagatingToSwiftUI = false
        }

        public func textViewDidChangeSelection(_ notification: Notification) {
            guard !isUpdatingFromSwiftUI else { return }
            guard let textView = notification.object as? NSTextView else { return }
            parent.onSelectionChange(textView.selectedRange())
        }
    }
}
