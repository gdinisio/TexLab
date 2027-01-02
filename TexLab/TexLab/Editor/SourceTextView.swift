//
//  SourceTextView.swift
//  TexLab
//

import AppKit
import CoreGraphics
import Foundation

/// The LaTeX source editor.
///
/// A TextKit 1 `NSTextView`, so the editor gets the Mac text system for free — Find,
/// spelling, services, dictation, Look Up, undo — and adds what a LaTeX writer expects:
/// syntax colouring, line numbers, a current line highlight, smart indentation, paired
/// brackets, environment closing and context-aware completion.
final class SourceTextView: NSTextView {
    /// Editor preferences. Setting a new value restyles the text.
    var configuration = EditorConfiguration() {
        didSet {
            guard configuration != oldValue else { return }
            applyConfiguration(previous: oldValue)
        }
    }

    let lineIndex = LineIndex()
    private(set) var highlighter = SyntaxHighlighter(theme: SyntaxTheme(configuration: EditorConfiguration()))
    private let storageObserver = StorageObserver()
    weak var lineNumberRuler: LineNumberRulerView?

    /// Provides the text inserted when files are dropped on the editor.
    var droppedFilesFormatter: (([URL]) -> String)?
    /// What the project offers to complete, asked for when the completion list opens.
    var completionSources: (() -> CompletionSources)?
    /// Jumps to the definition of what is at a location, for Command-click. Returns false
    /// if there's nothing there with a definition.
    var jumpToDefinition: ((Int) -> Bool)?
    // External TexLab specialist
    /// Shows a picture, drawing or table large, with its file if it has one.
    var openPicture: ((NSImage, String, URL?) -> Void)?
    /// What the last click was on, for a double click: the first click of it shows the source.
    var clickedPicture: (point: NSPoint, image: NSImage, title: String, url: URL?)?

    // External TexLab specialist
    /// The table or picture being changed where it's drawn.
    let inPlace = InPlaceEditing()

    // External TexLab specialist
    /// Shows what a reference points to when the pointer rests on it.
    private(set) lazy var referenceHover = ReferenceHover(textView: self)

    private var currentLineRect: NSRect?
    private var pointerTrackingArea: NSTrackingArea?
    /// Whether the selection is being moved by a key or the mouse, which pass over what is
    /// collapsed; anything else that selects collapsed text expands it.
    private var isMovingSelection = false
    /// Text to recolour once the current edit has finished, in the text's current offsets.
    private var pendingHighlight: NSRange?
    private var isHighlightFlushScheduled = false

    // MARK: Presentation (rendered math and folding)

    /// Math found in the source, kept in step with edits.
    var mathRegions: [MathRegion] = []
    /// Rendered formulas, drawings and tables by `MathRegion.key`.
    var renderedMath: [String: MathImage] = [:]
    /// What each `\input` shows, by the path it names.
    var inclusionPreviews: [String: InclusionPreview] = [:]
    /// Environments that can be collapsed, kept in step with edits.
    var foldableRegions: [FoldableRegion] = []
    /// Collapsed environments.
    var folds: [FoldableRegion] = []
    /// Told when the preamble is collapsed, shown, or no longer there.
    var preambleStateDidChange: ((PreambleState?) -> Void)?
    var lastPreambleState: PreambleState?
    /// The width what spans the text was last fitted to.
    var lastPresentationWidth: CGFloat = 0
    /// Resolves an `\includegraphics` path for figure thumbnails.
    var resolveImageURL: ((String) -> URL?)?
    var thumbnails: [String: NSImage] = [:]
    /// When each thumbnail's file was last changed, to notice a figure redrawn elsewhere.
    var thumbnailDates: [String: Date] = [:]
    var missingThumbnails: Set<String> = []
    /// Locations of the formulas currently shown as source because the selection is in them.
    var revealedMath: Set<Int> = []
    /// Markup the visual preview shows as it will look, kept in step with edits.
    var visualElements: [VisualElement] = []
    /// Locations of the visual elements currently showing their markup.
    var revealedVisuals: Set<Int> = []
    /// Keys of formulas, drawings and tables TeX couldn't typeset.
    var failedRenderKeys: Set<String> = []

    // MARK: Editing preview

    /// The typeset version of what's being edited, floating beside its source.
    var editingPreview: EditingPreviewView?
    /// The source the preview belongs to and the last version of it that typeset, kept in
    /// step with edits until the next one arrives.
    var editingPreviewLast: (anchor: NSRange, content: EditingPreviewContent)?
    var editingPreviewObservers: [NSObjectProtocol] = []
    // External TexLab specialist
    /// Where the text was last changed, which tells a formula being written from one the
    /// insertion point only passes through.
    var lastEditLocation: Int?

    // MARK: Package prompt

    /// Offers to load the package a command just typed needs.
    var packagePrompt: NSView?
    /// The command it's about, while it's shown.
    var packagePromptRange: NSRange?

    // MARK: Completion

    let completionPopup = CompletionPopup()
    var cachedCompletionSources: CompletionSources?
    var isCompletionUpdateScheduled = false
    var isAcceptingCompletion = false
    var completionScrollObserver: NSObjectProtocol?
    var completionWindowObserver: NSObjectProtocol?

    // MARK: Placeholders

    /// Places still to fill in an inserted snippet, in text order; the last is its end.
    var placeholderStops: [Int] = []
    /// The text the snippet occupies, while it has placeholders.
    var placeholderSpan: NSRange?
    // External TexLab specialist
    /// The blanks of the snippet, and the snippets that can be typed.
    let snippetFilling = SnippetFilling()

    // MARK: - Creation

    /// Creates an editor inside a scroll view, with line numbers.
    static func makeScrollableEditor() -> (scrollView: NSScrollView, textView: SourceTextView) {
        let storage = NSTextStorage()
        let layoutManager = PresentationLayoutManager()
        // External TexLab specialist
        // Laid out in order: otherwise the text system guesses where text it hasn't reached
        // is, and lines, drawings and the gutter move apart when it finds out.
        layoutManager.allowsNonContiguousLayout = false
        storage.addLayoutManager(layoutManager)

        let unbounded = CGFloat(Float.greatestFiniteMagnitude)
        let container = NSTextContainer(size: NSSize(width: 0, height: unbounded))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)

        let textView = SourceTextView(frame: .zero, textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: unbounded, height: unbounded)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        // EditorScrollView sizes the text view itself; autoresizing would follow the
        // transient zero widths of the first layout passes.
        textView.autoresizingMask = []

        let scrollView = EditorScrollView()
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.documentView = textView

        let ruler = LineNumberRulerView(textView: textView, scrollView: scrollView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
        textView.lineNumberRuler = ruler

        textView.storageObserver.textView = textView
        storage.delegate = textView.storageObserver
        layoutManager.blocks = { [weak textView] in textView?.highlighter.blocks ?? [] }
        textView.applyConfiguration(previous: nil)
        return (scrollView, textView)
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configureTextSystemBehaviour()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureTextSystemBehaviour()
    }

    private func configureTextSystemBehaviour() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        usesFontPanel = false
        usesRuler = false
        allowsDocumentBackgroundColorChange = false
        displaysLinkToolTips = false
        smartInsertDeleteEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isGrammarCheckingEnabled = false
        // Inline predictive text inserts suggestions as marked text as you type, which a
        // source editor with its own completion doesn't want.
        inlinePredictionType = .no
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        textContainerInset = Self.standardInset
        setAccessibilityLabel(String(localized: "LaTeX source"))
        updateDragTypeRegistration()
    }

    // MARK: - Configuration

    private func applyConfiguration(previous: EditorConfiguration?) {
        let needsNewTheme = previous.map { configuration.needsNewTheme(comparedTo: $0) } ?? true
        if needsNewTheme {
            let theme = SyntaxTheme(configuration: configuration)
            highlighter.theme = theme
            highlighter.stylesFormatting = configuration.stylesFormatting
            font = theme.font
            defaultParagraphStyle = theme.paragraphStyle
            typingAttributes = theme.baseAttributes
            if let storage = textStorage, storage.length > 0 {
                highlighter.highlightAll(storage)
            }
            lineNumberRuler?.editorFontDidChange()
        }
        isContinuousSpellCheckingEnabled = configuration.checksSpelling
        if needsNewTheme || previous?.rendersMath != configuration.rendersMath || previous?.showsImages != configuration.showsImages
            || previous?.previewsWhileEditing != configuration.previewsWhileEditing {
            updatePresentation()
        }
        applyLineWrapping()
        // The gutter stays without line numbers, for the arrows that collapse and expand.
        lineNumberRuler?.showsNumbers = configuration.showsLineNumbers
        refreshCurrentLineHighlight()
    }

    private func applyLineWrapping() {
        guard let container = textContainer, let scrollView = enclosingScrollView else { return }
        let unbounded = CGFloat(Float.greatestFiniteMagnitude)
        if configuration.wrapsLines {
            scrollView.hasHorizontalScroller = false
            // Nothing to scroll to sideways, not even a rubber-band bounce.
            scrollView.horizontalScrollElasticity = .none
            isHorizontallyResizable = false
            autoresizingMask = []
            container.widthTracksTextView = true
        } else {
            scrollView.hasHorizontalScroller = true
            scrollView.horizontalScrollElasticity = .automatic
            isHorizontallyResizable = true
            autoresizingMask = []
            container.widthTracksTextView = false
            container.size = NSSize(width: unbounded, height: unbounded)
        }
        fitToScrollView()
    }

    /// The width the text can be seen in, measured where it is on screen: the clip view,
    /// less its content insets (macOS adds them where something floats over the editor,
    /// such as the sidebar), less whatever the line-number gutter and a classic scroll bar
    /// cover. The scroll view's content size counts the gutter's width as visible, which
    /// laid the text out a gutter's width too wide. Nil before the scroll view has a usable
    /// size.
    private var visibleTextWidth: CGFloat? {
        guard let edges = visibleTextEdges else { return nil }
        let width = edges.right - edges.left
        return width >= Self.minimumLayoutWidth ? width : nil
    }

    /// The left and right edges of the visible text area, in the scroll view's coordinates,
    /// and the right edge it has when no classic scroll bar takes room from it.
    private var visibleTextEdges: (left: CGFloat, right: CGFloat, rightWithoutScroller: CGFloat)? {
        guard let scrollView = enclosingScrollView else { return nil }
        let clip = scrollView.contentView
        var left = clip.frame.minX + clip.contentInsets.left
        let right = clip.frame.maxX - clip.contentInsets.right
        if scrollView.rulersVisible, let ruler = scrollView.verticalRulerView, !ruler.isHidden {
            left = max(left, ruler.frame.maxX)
        }
        var visibleRight = right
        if scrollView.scrollerStyle == .legacy, let scroller = scrollView.verticalScroller, !scroller.isHidden {
            visibleRight = min(visibleRight, scroller.frame.minX)
        }
        return (left, visibleRight, right)
    }

    /// With lines wrapped, the text is never wider than what can be seen, whatever asks
    /// for more, so it wraps at the editor's edge and can't scroll sideways.
    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        if configuration.wrapsLines, let width = visibleTextWidth, size.width > width + 0.5 {
            size.width = width
        }
        super.setFrameSize(size)
    }

    /// Sizes the editor to its scroll view. The text view is created before SwiftUI gives
    /// the scroll view a size, and autoresizing doesn't reliably catch up, which would leave
    /// the text laid out in a zero-width container — invisible. The scroll view calls this
    /// whenever it lays out.
    func fitToScrollView() {
        guard let scrollView = enclosingScrollView else { return }
        // Ignore the momentary tiny sizes SwiftUI passes through while laying out a split
        // view: laying the text out in them wraps after every character.
        guard let visibleWidth = visibleTextWidth, scrollView.contentSize.height > 0 else { return }
        let visible = NSSize(width: visibleWidth, height: scrollView.contentSize.height)
        // Fill the visible area, so clicking below the last line still places the caret.
        minSize = NSSize(width: configuration.wrapsLines ? 0 : visible.width, height: visible.height)
        if configuration.wrapsLines {
            if abs(frame.width - visible.width) > 0.5 {
                setFrameSize(NSSize(width: visible.width, height: max(frame.height, visible.height)))
            }
        } else if frame.width < visible.width {
            setFrameSize(NSSize(width: visible.width, height: max(frame.height, visible.height)))
        }
        if frame.height < visible.height {
            setFrameSize(NSSize(width: frame.width, height: visible.height))
        }
        // The column is centred in a width that doesn't change when a scroll bar appears or
        // disappears, so the two can't keep re-laying each other out.
        let stableWidth = visibleTextEdges.map { $0.rightWithoutScroller - $0.left } ?? visible.width
        updateReadableWidthInset(visibleWidth: min(stableWidth, visible.width + 20))
        // Keep the text container exactly as wide as the text area. Tracking the text view's
        // width only happens when its frame changes, so a container that got out of step
        // (for example sized while the window was still being laid out) would stay wrong.
        if configuration.wrapsLines, let container = textContainer {
            let width = max(frame.width - 2 * textContainerInset.width, Self.minimumLayoutWidth)
            if abs(container.size.width - width) > 0.5 {
                container.size = NSSize(width: width, height: CGFloat(Float.greatestFiniteMagnitude))
            }
            // A sideways scroll left from before lines were wrapped, or from a wider window,
            // goes back to the edge.
            let clip = scrollView.contentView
            let allowed = clip.constrainBoundsRect(clip.bounds)
            if abs(allowed.origin.x - clip.bounds.origin.x) > 0.5 {
                clip.scroll(to: NSPoint(x: allowed.origin.x, y: clip.bounds.origin.y))
                scrollView.reflectScrolledClipView(clip)
            }
        }
        lineNumberRuler?.needsDisplay = true
        presentationWidthMayHaveChanged()
        // Not synchronously: the scroll view can lay out while the text is being laid out,
        // and asking for line geometry then would re-enter the layout manager.
        DispatchQueue.main.async { [weak self] in
            self?.refreshCurrentLineHighlight()
        }
    }

    /// In the Visual editor, keeps the text in a centred column of readable width, like a
    /// page; elsewhere uses the standard margin.
    private func updateReadableWidthInset(visibleWidth: CGFloat) {
        var horizontal = Self.standardInset.width
        if configuration.isVisual && configuration.limitsLineWidth && configuration.wrapsLines {
            let column = CGFloat(max(configuration.lineWidth, 320))
            horizontal = max((visibleWidth - column) / 2, Self.standardInset.width)
        }
        if abs(textContainerInset.width - horizontal.rounded()) > 1 {
            textContainerInset = NSSize(width: horizontal.rounded(), height: Self.standardInset.height)
        }
    }

    static let standardInset = NSSize(width: 6, height: 10)

    /// The narrowest width the editor lays text out in.
    static let minimumLayoutWidth: CGFloat = 60

    // MARK: - Text

    /// Replaces the whole text without registering undo, for loading and reverting.
    func setText(_ text: String) {
        // Another file: what the preview and the prompt showed belong to the last one.
        hideEditingPreview()
        hidePackagePrompt()
        guard let storage = textStorage else { return }
        endPlaceholders()
        let selection = selectedRange()
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: text)
        storage.endEditing()
        flushHighlighting()
        presentationLayoutManager?.flushPendingInvalidation()
        let length = storage.length
        setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        updatePresentation()
        lineNumberRuler?.textDidChange()
    }

    /// Brings the editor in line with text changed elsewhere (Revert To, an undo made
    /// through the document) by replacing only the part that differs, so the insertion
    /// point and scroll position stay where they are. Not undoable, like `setText`.
    func applyExternalText(_ text: String) {
        guard let storage = textStorage, storage.string != text else { return }
        endPlaceholders()
        let old = storage.mutableString
        let new = text as NSString
        var prefix = 0
        let limit = min(old.length, new.length)
        while prefix < limit && old.character(at: prefix) == new.character(at: prefix) {
            prefix += 1
        }
        var suffix = 0
        while suffix < limit - prefix && old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) {
            suffix += 1
        }
        let replaced = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
        storage.beginEditing()
        storage.replaceCharacters(in: replaced, with: replacement)
        storage.endEditing()
        flushHighlighting()
        presentationLayoutManager?.flushPendingInvalidation()
        updatePresentation()
        lineNumberRuler?.textDidChange()
    }

    /// Replaces characters as a single, named, undoable edit.
    @discardableResult
    func replaceCharacters(in range: NSRange, with string: String, selecting selection: NSRange?, actionName: String?) -> Bool {
        breakUndoCoalescing()
        guard shouldChangeText(in: range, replacementString: string) else { return false }
        textStorage?.replaceCharacters(in: range, with: string)
        didChangeText()
        if let actionName {
            undoManager?.setActionName(actionName)
        }
        if let selection {
            setSelectedRange(selection)
        }
        return true
    }

    override func didChangeText() {
        super.didChangeText()
        flushHighlighting()
        presentationLayoutManager?.flushPendingInvalidation()
        updatePresentation()
        lineNumberRuler?.textDidChange()
        refreshCurrentLineHighlight()
    }

    fileprivate func textStorageWillProcessEditing(_ storage: NSTextStorage, editedMask: NSTextStorageEditActions, range: NSRange, delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        lineIndex.update(from: storage.mutableString, editedRange: range, changeInLength: delta)
        highlighter.textWillChange(editedRange: range, changeInLength: delta)
        presentationTextWillChange(editedRange: range, changeInLength: delta)
        placeholdersTextWillChange(editedRange: range, changeInLength: delta)
        // Colouring is applied afterwards as its own edit. Changing attributes beyond the
        // typed characters inside this edit would widen the range NSTextView treats as
        // replaced, and it would move the insertion point to the end of that range — the
        // end of the paragraph — after every keystroke.
        noteNeedsHighlighting(editedRange: range, changeInLength: delta)
    }

    // MARK: - Syntax colouring

    private func noteNeedsHighlighting(editedRange range: NSRange, changeInLength delta: Int) {
        if let pending = pendingHighlight {
            let oldEnd = NSMaxRange(range) - delta
            var shifted = pending
            if pending.location >= oldEnd {
                shifted.location += delta
            } else if NSMaxRange(pending) > range.location {
                shifted.length = max(NSMaxRange(pending) + delta, NSMaxRange(range)) - pending.location
            }
            pendingHighlight = NSUnionRange(shifted, range)
        } else {
            pendingHighlight = range
        }
        // Edits that don't end with didChangeText still get coloured.
        guard !isHighlightFlushScheduled else { return }
        isHighlightFlushScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isHighlightFlushScheduled = false
            self.flushHighlighting()
            // External TexLab specialist
            self.presentationLayoutManager?.flushPendingInvalidation()
        }
    }

    /// Recolours the text changed by recent edits, as an attribute-only edit that leaves the
    /// selection alone.
    func flushHighlighting() {
        guard let range = pendingHighlight, let storage = textStorage else { return }
        // Wait for the current edit, and for text being composed with an input method, whose
        // attributes belong to the input method until it's committed.
        guard storage.editedMask.isEmpty, !hasMarkedText() else { return }
        pendingHighlight = nil
        let length = storage.length
        let location = min(range.location, length)
        let clamped = NSRange(location: location, length: min(range.length, length - location))
        let selection = selectedRanges
        storage.beginEditing()
        highlighter.highlight(storage, editedRange: clamped)
        storage.endEditing()
        if selectedRanges != selection {
            selectedRanges = selection
        }
    }

    // MARK: - Current line

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if configuration.highlightsCurrentLine, let lineRect = currentLineRect {
            let area = lineRect.intersection(rect).intersection(bounds)
            if !area.isEmpty {
                SyntaxPalette.currentLine.setFill()
                area.fill()
            }
        }
        drawPlaceholders(in: rect)
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        var ranges = ranges
        if isMovingSelection, !folds.isEmpty, ranges.count == 1 {
            ranges = [NSValue(range: selectionAroundFolds(ranges[0].rangeValue, from: selectedRange()))]
        }
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if completionPopup.isVisible && !isAcceptingCompletion {
            scheduleCompletionUpdate()
        }
        placeholdersSelectionDidChange()
        selectionDidChangeForPresentation()
        refreshCurrentLineHighlight()
        lineNumberRuler?.needsDisplay = true
    }

    private func refreshCurrentLineHighlight() {
        if let storage = textStorage, !storage.editedMask.isEmpty {
            // Layout isn't available while the storage is mid-edit; update afterwards.
            DispatchQueue.main.async { [weak self] in
                self?.refreshCurrentLineHighlight()
            }
            return
        }
        let newRect = configuration.highlightsCurrentLine ? computeCurrentLineRect() : nil
        guard newRect != currentLineRect else { return }
        if let old = currentLineRect {
            setNeedsDisplay(old)
        }
        if let newRect {
            setNeedsDisplay(newRect)
        }
        currentLineRect = newRect
    }

    private func computeCurrentLineRect() -> NSRect? {
        guard let layoutManager, let storage = textStorage else { return nil }
        let selection = selectedRange()
        guard selection.length == 0 else { return nil }
        let text = storage.mutableString
        let location = min(selection.location, text.length)

        var lineRect = NSRect.null
        let isOnTrailingEmptyLine = location == text.length && (text.length == 0 || text.character(at: text.length - 1) == Char.newline)
        if isOnTrailingEmptyLine {
            lineRect = layoutManager.extraLineFragmentRect
        } else {
            let paragraph = text.lineRange(for: NSRange(location: location, length: 0))
            let glyphs = layoutManager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
            layoutManager.enumerateLineFragments(forGlyphRange: glyphs) { fragmentRect, _, _, _, _ in
                lineRect = lineRect.union(fragmentRect)
            }
            // The space around a heading or a block isn't part of its line.
            // Read at its start: at the end of the text there's no character at the insertion point.
            if !lineRect.isNull, paragraph.location < storage.length, let style = storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle {
                let before = (paragraph.location > 0 ? style.paragraphSpacingBefore : 0)
                    + (presentationLayoutManager?.skipAbove(paragraph) ?? 0)
                lineRect.origin.y += before
                // External TexLab specialist
                lineRect.size.height = max(lineRect.height - before - style.paragraphSpacing - (presentationLayoutManager?.roomBelowParagraph(endingAt: NSMaxRange(paragraph)) ?? 0), 1)
            }
        }
        guard !lineRect.isNull, lineRect.height > 0 else { return nil }
        return NSRect(x: 0, y: lineRect.minY + textContainerOrigin.y, width: bounds.width, height: lineRect.height)
    }

    // MARK: - Keyboard

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Accept Command-= as well as Command-+ for Bigger, as other Mac editors do.
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == .command, event.charactersIgnoringModifiers == "=", window?.firstResponder === self {
            EditorPreferences.adjustFontSize(by: 1)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: - Drag and drop

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        var types = super.acceptableDragTypes
        if !types.contains(.fileURL) {
            types.insert(.fileURL, at: 0)
        }
        return types
    }

    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        if type == .fileURL {
            return .copy
        }
        return super.dragOperation(for: dragInfo, type: type)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard sender.draggingSource == nil || (sender.draggingSource as? NSTextView) !== self,
              let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty,
              let formatter = droppedFilesFormatter else {
            return super.performDragOperation(sender)
        }
        let point = convert(sender.draggingLocation, from: nil)
        let location = characterIndexForInsertion(at: point)
        let insertion = formatter(urls)
        let range = NSRange(location: location, length: 0)
        let inserted = NSRange(location: location, length: (insertion as NSString).length)
        replaceCharacters(in: range, with: insertion, selecting: inserted, actionName: String(localized: "Insert Files"))
        window?.makeFirstResponder(self)
        return true
    }

    // MARK: - Typing

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        guard configuration.autoPairsBrackets,
              !hasMarkedText(),
              replacementRange.location == NSNotFound,
              let typed = insertString as? String,
              typed.utf16.count == 1,
              let text = textStorage?.mutableString else {
            super.insertText(insertString, replacementRange: replacementRange)
            suggestCompletionsIfUseful(afterTyping: insertString as? String)
            return
        }

        let character = typed.utf16[typed.utf16.startIndex]
        let selection = selectedRange()
        let previous: unichar? = selection.location > 0 ? text.character(at: selection.location - 1) : nil
        let next: unichar? = NSMaxRange(selection) < text.length ? text.character(at: NSMaxRange(selection)) : nil
        let isEscaped = previous == Char.backslash

        // Typing a closing character that is already there steps over it.
        if selection.length == 0, AutoPair.isCloser(character), next == character, !isEscaped {
            setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            return
        }

        guard let closer = AutoPair.closer(for: character), !isEscaped else {
            super.insertText(insertString, replacementRange: replacementRange)
            suggestCompletionsIfUseful(afterTyping: typed)
            return
        }
        let closing = String(decoding: [closer], as: UTF16.self)

        if selection.length > 0 {
            // Typing an opening character with a selection wraps the selection.
            let selected = text.substring(with: selection)
            super.insertText(typed + selected + closing, replacementRange: selection)
            setSelectedRange(NSRange(location: selection.location + 1, length: selection.length))
            return
        }

        let closesInlineMath = character == Char.dollar && Self.isInsideInlineMath(text, at: selection.location)
        if next.map(AutoPair.allowsPairing(before:)) ?? true, !closesInlineMath {
            super.insertText(typed + closing, replacementRange: selection)
            setSelectedRange(NSRange(location: selection.location + 1, length: 0))
        } else {
            super.insertText(insertString, replacementRange: replacementRange)
        }
        suggestCompletionsIfUseful(afterTyping: typed)
    }

    override func deleteBackward(_ sender: Any?) {
        defer {
            if completionPopup.isVisible {
                scheduleCompletionUpdate()
            }
        }
        guard !hasMarkedText(), let text = textStorage?.mutableString else {
            super.deleteBackward(sender)
            return
        }
        let selection = selectedRange()
        let location = selection.location
        guard selection.length == 0, location > 0 else {
            super.deleteBackward(sender)
            return
        }

        // Deleting just after a collapsed environment expands it instead of editing it unseen.
        if let fold = folds.first(where: { NSMaxRange($0.range) == location }) {
            unfold(fold)
            return
        }

        // Deleting the opening half of an empty pair deletes both halves.
        if configuration.autoPairsBrackets, location < text.length,
           let closer = AutoPair.closer(for: text.character(at: location - 1)),
           text.character(at: location) == closer,
           location < 2 || text.character(at: location - 2) != Char.backslash {
            setSelectedRange(NSRange(location: location - 1, length: 2))
            super.deleteBackward(sender)
            return
        }

        // In leading spaces, delete back to the previous indent stop.
        if configuration.indentsWithSpaces {
            let lineStart = text.lineRange(for: NSRange(location: location, length: 0)).location
            let column = location - lineStart
            if column > 1, text.substring(with: NSRange(location: lineStart, length: column)).allSatisfy({ $0 == " " }) {
                let width = max(configuration.indentWidth, 1)
                let count = column % width == 0 ? width : column % width
                setSelectedRange(NSRange(location: location - count, length: count))
                super.deleteBackward(sender)
                return
            }
        }
        super.deleteBackward(sender)
    }

    override func deleteForward(_ sender: Any?) {
        let selection = selectedRange()
        if selection.length == 0, let fold = folds.first(where: { $0.range.location == selection.location }) {
            unfold(fold)
            return
        }
        super.deleteForward(sender)
    }

    override func mouseDown(with event: NSEvent) {
        hideCompletion()
        // External TexLab specialist
        inPlace.isTrackingMouse = true
        let openTable = inPlace.table
        defer {
            inPlace.isTrackingMouse = false
            if openTable != nil, openTable === inPlace.table { finishTableEditingIfLeft() }
        }
        let point = convert(event.locationInWindow, from: nil)
        // External TexLab specialist
        let clicked = clickedPicture
        clickedPicture = nil
        if event.clickCount == 2, let clicked, let openPicture,
           hypot(clicked.point.x - event.locationInWindow.x, clicked.point.y - event.locationInWindow.y) < 5 {
            openPicture(clicked.image, clicked.title, clicked.url)
            return
        }
        // Command-click jumps to a definition, as in Xcode; elsewhere it selects as usual.
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.clickCount == 1, let jumpToDefinition {
            // A reference shown as a chip is one drawing for all of its text; use its name.
            let location = presentationLayoutManager?.replacement(at: point).map { $0.range.location + 1 }
                ?? characterIndexForInsertion(at: point)
            if jumpToDefinition(location) {
                return
            }
        }
        if let replacement = presentationLayoutManager?.replacement(at: point) {
            window?.makeFirstResponder(self)
            // External TexLab specialist
            switch replacement.kind {
            case .math(let math, let region) where region.isBlock:
                clickedPicture = (event.locationInWindow, math.image, String(localized: "Figure"), nil)
            case .label(let label, let image?):
                var url: URL?
                if case .picture(let path, _) = label.kind { url = resolveImageURL?(path) }
                clickedPicture = (event.locationInWindow, image, label.text.isEmpty ? String(localized: "Figure") : label.text, url)
            default:
                break
            }
            // External TexLab specialist
            if case .math(_, let region) = replacement.kind, beginTableEditing(region, at: point) { return }
            switch replacement.kind {
            case .math(_, let region):
                // Clicking a formula edits it: its source appears with the caret at the end.
                setSelectedRange(NSRange(location: NSMaxRange(region.contentRange), length: 0))
            case .fold(let region, _):
                unfold(region)
                setSelectedRange(NSRange(location: region.range.location, length: 0))
            case .hidden:
                // Hidden markup isn't drawn, so it can't be clicked; edit as usual.
                trackSelection(with: event)
            case .label(let label, _):
                let end = NSMaxRange(label.range)
                var isText = false
                switch label.kind {
                case .inline, .item: isText = true
                default: break
                }
                if isText, end < (textStorage?.length ?? 0),
                   textStorage?.mutableString.character(at: end) == Char.space {
                    // Clicking a bullet or number starts typing in the item.
                    setSelectedRange(NSRange(location: end + 1, length: 0))
                } else {
                    // Anything else shows its source for editing.
                    setSelectedRange(NSRange(location: end, length: 0))
                }
            }
            return
        }
        trackSelection(with: event)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pointerTrackingArea {
            removeTrackingArea(pointerTrackingArea)
        }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        pointerTrackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        updatePointer(with: event)
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updatePointer(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updatePointer(with: event)
    }

    private func trackSelection(with event: NSEvent) {
        isMovingSelection = true
        super.mouseDown(with: event)
        isMovingSelection = false
    }

    override func insertNewline(_ sender: Any?) {
        guard !hasMarkedText(), let text = textStorage?.mutableString else {
            super.insertNewline(sender)
            return
        }
        let selection = selectedRange()
        let line = text.lineRange(for: NSRange(location: selection.location, length: 0))
        let beforeCaret = text.substring(with: NSRange(location: line.location, length: selection.location - line.location))
        let indent = Self.leadingWhitespace(of: beforeCaret)
        let unit = configuration.indentUnit
        let trimmed = beforeCaret.trimmingCharacters(in: .whitespaces)
        let lineEnd = line.location + Self.contentLength(ofLine: line, in: text)
        let restOfLine = selection.length == 0 && selection.location <= lineEnd
            ? text.substring(with: NSRange(location: selection.location, length: lineEnd - selection.location))
            : ""
        let restIsBlank = restOfLine.trimmingCharacters(in: .whitespaces).isEmpty

        // Return just before the brace that closes \begin{name} steps over the brace first.
        if selection.length == 0, restOfLine.hasPrefix("}"),
           restOfLine.trimmingCharacters(in: .whitespaces) == "}",
           Self.environmentOpened(atEndOf: beforeCaret + "}") != nil {
            setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            insertNewline(sender)
            return
        }

        // Return after \begin{…} closes the environment and indents its body.
        if configuration.autoClosesEnvironments, selection.length == 0, restIsBlank,
           let environment = Self.environmentOpened(atEndOf: beforeCaret),
           isEnvironmentUnclosed(environment) {
            let item = LaTeXLanguage.listEnvironments.contains(environment) ? "\\item " : ""
            let body = "\n" + indent + unit + item
            let closing = "\n" + indent + "\\end{\(environment)}"
            super.insertText(body + closing, replacementRange: selection)
            setSelectedRange(NSRange(location: selection.location + (body as NSString).length, length: 0))
            return
        }

        // Return on an empty \item leaves the list, like pressing Return on an empty bullet.
        if selection.length == 0, trimmed == "\\item", restIsBlank {
            exitList(emptyItemLine: line, in: text, indent: indent)
            return
        }

        // Return inside a list item starts the next item. Option-Return inserts a plain line break.
        if selection.length == 0, trimmed.hasPrefix("\\item") {
            super.insertText("\n" + indent + "\\item ", replacementRange: selection)
            return
        }

        // Return between a pair of braces opens an indented block.
        if selection.length == 0, trimmed.hasSuffix("{"), restOfLine.hasPrefix("}") {
            let body = "\n" + indent + unit
            super.insertText(body + "\n" + indent, replacementRange: selection)
            setSelectedRange(NSRange(location: selection.location + (body as NSString).length, length: 0))
            return
        }

        super.insertText("\n" + indent, replacementRange: selection)
    }

    override func insertTab(_ sender: Any?) {
        guard !hasMarkedText(), let text = textStorage?.mutableString else {
            super.insertTab(sender)
            return
        }
        if moveToPlaceholder(forward: true) {
            return
        }
        let selection = selectedRange()
        if selection.length > 0, text.substring(with: selection).contains("\n") {
            shiftSelectedLines(right: true)
            return
        }
        guard configuration.indentsWithSpaces else {
            super.insertTab(sender)
            return
        }
        let lineStart = text.lineRange(for: NSRange(location: selection.location, length: 0)).location
        let width = max(configuration.indentWidth, 1)
        let column = selection.location - lineStart
        super.insertText(String(repeating: " ", count: width - column % width), replacementRange: selection)
    }

    override func insertBacktab(_ sender: Any?) {
        if !hasMarkedText(), moveToPlaceholder(forward: false) {
            return
        }
        shiftSelectedLines(right: false)
    }

    private func exitList(emptyItemLine line: NSRange, in text: NSString, indent: String) {
        let nextLineStart = NSMaxRange(line)
        if nextLineStart < text.length {
            let nextLine = text.lineRange(for: NSRange(location: nextLineStart, length: 0))
            let nextContentLength = Self.contentLength(ofLine: nextLine, in: text)
            let nextContent = text.substring(with: NSRange(location: nextLine.location, length: nextContentLength))
            if nextContent.trimmingCharacters(in: .whitespaces).hasPrefix("\\end{") {
                // Remove the empty item and continue on a new line after \end{…}.
                let replacement = nextContent + "\n" + Self.leadingWhitespace(of: nextContent)
                let range = NSRange(location: line.location, length: nextLine.location + nextContentLength - line.location)
                let caret = NSRange(location: line.location + (replacement as NSString).length, length: 0)
                replaceCharacters(in: range, with: replacement, selecting: caret, actionName: nil)
                return
            }
        }
        // Otherwise just remove the empty \item.
        let itemRange = NSRange(location: line.location, length: selectedRange().location - line.location)
        replaceCharacters(in: itemRange, with: indent, selecting: NSRange(location: line.location + (indent as NSString).length, length: 0), actionName: nil)
    }

    private func isEnvironmentUnclosed(_ name: String) -> Bool {
        guard let text = textStorage?.mutableString else { return false }
        return Self.occurrences(of: "\\begin{\(name)}", in: text) > Self.occurrences(of: "\\end{\(name)}", in: text)
    }

    // MARK: - Completion

    /// Esc (or F5) shows the completion list, or hides it.
    override func complete(_ sender: Any?) {
        if completionPopup.isVisible {
            hideCompletion()
        } else {
            updateCompletion(explicit: true, typed: nil)
        }
    }

    /// While the completion list is open, the arrow keys move through it, Return and Tab
    /// accept and Esc dismisses; everything else edits as usual.
    override func doCommand(by selector: Selector) {
        if completionPopup.isVisible, handleCompletionCommand(selector) {
            return
        }
        // moveDown:, moveWordRightAndModifySelection:, pageUp:, scrollToEndOfDocument:…
        let name = NSStringFromSelector(selector)
        let wasMoving = isMovingSelection
        isMovingSelection = name.hasPrefix("move") || name.hasPrefix("page") || name.hasPrefix("scroll")
        super.doCommand(by: selector)
        isMovingSelection = wasMoving
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became {
            DispatchQueue.main.async { [weak self] in
                self?.updateEditingPreview()
                // External TexLab specialist
                self?.finishTableEditingIfLeft()
            }
        }
        return became
    }

    override func resignFirstResponder() -> Bool {
        hideCompletion()
        let resigned = super.resignFirstResponder()
        if resigned {
            hideEditingPreview()
        }
        return resigned
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            hideCompletion()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        followScrollingForCompletion()
        followScrollingForEditingPreview()
    }

    /// Updates the completion list after typing: opens it where it helps, refines it
    /// while it's open.
    private func suggestCompletionsIfUseful(afterTyping typed: String?) {
        // What a completion inserts doesn't open the list again.
        guard !isAcceptingCompletion else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.firstResponder === self else { return }
            self.updateCompletion(explicit: false, typed: typed)
        }
    }
}

/// Bracket pairs the editor completes as you type.
nonisolated enum AutoPair {
    static func closer(for opener: unichar) -> unichar? {
        switch opener {
        case Char.openBrace: Char.closeBrace
        case Char.openBracket: Char.closeBracket
        case Char.openParen: Char.closeParen
        case Char.dollar: Char.dollar
        default: nil
        }
    }

    static func isCloser(_ character: unichar) -> Bool {
        character == Char.closeBrace || character == Char.closeBracket
            || character == Char.closeParen || character == Char.dollar
    }

    /// Pairs are only inserted before whitespace or punctuation, so typing in the middle of
    /// a word behaves normally.
    static func allowsPairing(before next: unichar) -> Bool {
        Char.isWhitespace(next) || isCloser(next)
            || next == Char.comma || next == 0x2E || next == 0x3B || next == 0x3A
    }
}

/// The editor's scroll view. It keeps the text view as wide as the visible area (when
/// wrapping) every time it lays out, including the first layout after SwiftUI sizes it.
final class EditorScrollView: NSScrollView {
    override func tile() {
        super.tile()
        (documentView as? SourceTextView)?.fitToScrollView()
    }
}

/// Forwards text storage edits to the editor, which keeps its line index and colouring in
/// step before the edit is laid out.
private final class StorageObserver: NSObject, NSTextStorageDelegate {
    weak var textView: SourceTextView?

    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        textView?.textStorageWillProcessEditing(textStorage, editedMask: editedMask, range: editedRange, delta: delta)
    }
}
