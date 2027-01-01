//
//  LineNumberRulerView.swift
//  TexLab
//

import AppKit
import CoreGraphics
import Foundation

/// The severity of an issue marked in the editor's gutter.
nonisolated enum IssueMarker: Int, Comparable, Sendable {
    case warning = 1
    case error = 2

    static func < (lhs: IssueMarker, rhs: IssueMarker) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// The editor's gutter: line numbers, the current line in full contrast, a dot on lines
/// with typesetting issues, and an arrow on each part that can be collapsed. Clicking a
/// number selects that line; clicking an arrow collapses or expands what starts there.
final class LineNumberRulerView: NSRulerView {
    private weak var sourceView: SourceTextView?
    private var numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private var digitCount = 0
    /// The pointer's position in the gutter while it's over it, for picking out its arrow.
    private var hoverPoint: NSPoint?
    private var hoverTrackingArea: NSTrackingArea?
    /// Width of the fold control column at the right edge.
    private let foldColumnWidth: CGFloat = 18
    /// The arrows as last drawn, with the height of the line each is on.
    private var foldRows: [(minY: CGFloat, maxY: CGFloat, control: FoldControl)] = []
    private var symbols: [String: NSImage] = [:]

    /// Whether lines are numbered. Without numbers the gutter only holds the arrows and the
    /// issue markers.
    var showsNumbers = true {
        didSet {
            guard showsNumbers != oldValue else { return }
            digitCount = 0
            updateThickness()
            needsDisplay = true
        }
    }

    /// Issues by 1-based line number.
    var issueMarkers: [Int: IssueMarker] = [:] {
        didSet { needsDisplay = true }
    }

    init(textView: SourceTextView, scrollView: NSScrollView) {
        sourceView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        reservedThicknessForMarkers = 0
        reservedThicknessForAccessoryView = 0
        updateThickness()
        // External TexLab specialist
        // Hidden, rather than not an element: asked for its children, a scroll view puts its
        // ruler in an array, and a ruler that isn't an element is nil there. That exception,
        // thrown for every app that reads the window (VoiceOver, window managers, dictation),
        // passes through SwiftUI and leaves it to crash later.
        setAccessibilityHidden(true)
        clipsToBounds = true
        updateTrackingAreas()

        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(visibleTextDidChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: clipView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(visibleTextDidChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: textView
        )
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var isFlipped: Bool { true }

    @objc private func visibleTextDidChange(_ notification: Notification) {
        needsDisplay = true
    }

    /// Call after the text changes, so the gutter can grow for more digits.
    func textDidChange() {
        updateThickness()
        needsDisplay = true
    }

    /// Call after the editor font changes.
    func editorFontDidChange() {
        let size = max((sourceView?.highlighter.theme.font.pointSize ?? 13) - 2, 9)
        numberFont = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular)
        symbols = [:]
        digitCount = 0
        updateThickness()
        needsDisplay = true
    }

    private func updateThickness() {
        let lineCount = sourceView?.lineIndex.lineCount ?? 1
        let digits = max(String(lineCount).count, 3)
        guard digits != digitCount else { return }
        digitCount = digits
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: numberFont]).width
        ruleThickness = showsNumbers ? ceil(digitWidth * CGFloat(digits) + 20 + foldColumnWidth) : 14 + foldColumnWidth
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // Since macOS 14 views don't clip their drawing by default and the dirty rect can
        // extend past the gutter, so filling it would paint over the editor's text.
        let area = dirtyRect.intersection(bounds)
        guard !area.isEmpty else { return }
        NSColor.textBackgroundColor.setFill()
        area.fill()
        drawHashMarksAndLabels(in: area)
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView = sourceView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              let storage = textView.textStorage else { return }

        let text = storage.mutableString
        let lineIndex = textView.lineIndex
        let containerOrigin = textView.textContainerOrigin
        let visibleRect = textView.visibleRect.offsetBy(dx: -containerOrigin.x, dy: -containerOrigin.y)
        let visibleGlyphs = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let visibleCharacters = layoutManager.characterRange(forGlyphRange: visibleGlyphs, actualGlyphRange: nil)

        let selection = textView.selectedRange()
        let firstSelectedLine = lineIndex.lineNumber(at: selection.location)
        let lastSelectedLine = lineIndex.lineNumber(at: max(selection.location, NSMaxRange(selection) - (selection.length > 0 ? 1 : 0)))

        let presentation = textView.presentationLayoutManager
        let foldControls = foldControlsByLine(in: textView)

        foldRows = []
        // The arrow of a line that isn't shown, such as \begin{itemize}, goes on the next.
        var pending: FoldControl?

        var line = lineIndex.lineNumber(at: visibleCharacters.location)
        while line <= lineIndex.lineCount {
            let start = lineIndex.startOfLine(line)
            guard start < text.length, start <= NSMaxRange(visibleCharacters) else { break }
            line += 1
            // Lines inside a collapsed environment or a rendered formula aren't shown, nor
            // lines the visual preview hides, such as \begin{itemize}.
            if let presentation {
                if presentation.isHidden(start) { continue }
                if line <= lineIndex.lineCount, presentation.isLineHidden(NSRange(location: start, length: lineIndex.startOfLine(line) - start)) {
                    pending = Self.preferred(pending, foldControls[line - 1])
                    continue
                }
            }
            let glyph = layoutManager.glyphIndexForCharacter(at: start)
            let fragment = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            // A line that is only the space of a \medskip has no room for a number.
            guard fragment.height >= numberFont.pointSize else { continue }
            let baseline = fragment.minY + layoutManager.location(forGlyphAt: glyph).y + containerOrigin.y
            drawNumber(line - 1, atBaseline: baseline, in: textView, isCurrent: (firstSelectedLine...lastSelectedLine).contains(line - 1))
            if let outer = pending, NSMaxRange(outer.region.range) <= start {
                pending = nil
            }
            let control = Self.preferred(pending, foldControls[line - 1])
            pending = nil
            if let control {
                let centre = convert(NSPoint(x: 0, y: baseline), from: textView).y - numberFont.xHeight / 2
                let reach = max(min(fragment.height, 28) / 2, 8)
                foldRows.append((centre - reach, centre + reach, control))
                let isHovered = hoverPoint.map { $0.y >= centre - reach && $0.y < centre + reach && isInFoldColumn($0) } ?? false
                drawFoldControl(isFolded: control.isFolded, isHovered: isHovered, atBaseline: baseline, in: textView)
            }
        }

        // The empty line after a final line break has its own fragment.
        if layoutManager.extraLineFragmentTextContainer != nil, text.length == lineIndex.startOfLine(lineIndex.lineCount) {
            let fragment = layoutManager.extraLineFragmentRect
            let font = textView.highlighter.theme.font
            let baseline = fragment.maxY + font.descender + containerOrigin.y
            drawNumber(lineIndex.lineCount, atBaseline: baseline, in: textView, isCurrent: lastSelectedLine == lineIndex.lineCount)
        }
    }

    private func drawNumber(_ line: Int, atBaseline baseline: CGFloat, in textView: NSTextView, isCurrent: Bool) {
        let y = convert(NSPoint(x: 0, y: baseline), from: textView).y
        let attributes: [NSAttributedString.Key: Any] = [
            .font: numberFont,
            .foregroundColor: isCurrent ? NSColor.labelColor : NSColor.secondaryLabelColor,
        ]
        if showsNumbers {
            let label = String(line) as NSString
            let size = label.size(withAttributes: attributes)
            label.draw(at: NSPoint(x: ruleThickness - foldColumnWidth - size.width - 2, y: y - numberFont.ascender), withAttributes: attributes)
        }

        if let marker = issueMarkers[line] {
            let diameter: CGFloat = 7
            let dot = NSRect(x: 5, y: y - numberFont.xHeight / 2 - diameter / 2, width: diameter, height: diameter)
            (marker == .error ? NSColor.systemRed : NSColor.systemYellow).setFill()
            NSBezierPath(ovalIn: dot).fill()
        }
    }

    // MARK: - Folding

    private struct FoldControl {
        var region: FoldableRegion
        var isFolded: Bool
    }

    /// The arrow for two parts that share a line: a collapsed one, or else the outer.
    private static func preferred(_ first: FoldControl?, _ second: FoldControl?) -> FoldControl? {
        guard let first else { return second }
        guard let second else { return first }
        if first.isFolded != second.isFolded { return first.isFolded ? first : second }
        return second.region.range.length > first.region.range.length ? second : first
    }

    /// What can be collapsed from each line.
    private func foldControlsByLine(in textView: SourceTextView) -> [Int: FoldControl] {
        var controls: [Int: FoldControl] = [:]
        for region in textView.foldableRegions {
            let line = textView.lineIndex.lineNumber(at: region.range.location)
            let isFolded = textView.isFolded(region)
            controls[line] = Self.preferred(controls[line], FoldControl(region: region, isFolded: isFolded))
        }
        return controls
    }

    private func drawFoldControl(isFolded: Bool, isHovered: Bool, atBaseline baseline: CGFloat, in textView: NSTextView) {
        let y = convert(NSPoint(x: 0, y: baseline), from: textView).y
        let color: NSColor = isFolded ? .controlAccentColor : (isHovered ? .labelColor : .secondaryLabelColor)
        let key = isFolded ? "folded" : isHovered ? "hovered" : "open"
        if symbols[key] == nil {
            let configuration = NSImage.SymbolConfiguration(pointSize: max(numberFont.pointSize - 1, 9), weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            symbols[key] = NSImage(systemSymbolName: isFolded ? "chevron.right" : "chevron.down", accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
        }
        guard let symbol = symbols[key] else { return }
        let size = symbol.size
        let center = NSPoint(x: ruleThickness - foldColumnWidth / 2, y: y - numberFont.xHeight / 2)
        if isHovered {
            NSColor.labelColor.withAlphaComponent(0.09).setFill()
            NSBezierPath(roundedRect: NSRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16), xRadius: 4, yRadius: 4).fill()
        }
        let rect = NSRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
        symbol.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        // Covering the whole gutter, so the arrow under the pointer is picked out.
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        hoverPoint = nil
        needsDisplay = true
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .arrow)
    }

    private func updateHover(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let newPoint: NSPoint? = bounds.contains(point) ? point : nil
        guard newPoint != hoverPoint else { return }
        hoverPoint = newPoint
        needsDisplay = true
    }

    private func isInFoldColumn(_ point: NSPoint) -> Bool {
        point.x >= ruleThickness - foldColumnWidth - 2
    }

    // MARK: - Interaction

    override func mouseDown(with event: NSEvent) {
        guard let textView = sourceView, let storage = textView.textStorage else { return }
        let point = textView.convert(event.locationInWindow, from: nil)
        let location = textView.characterIndexForInsertion(at: NSPoint(x: textView.textContainerOrigin.x, y: point.y))
        let clamped = min(location, storage.length)

        // A click in the fold column collapses or expands the environment on that line.
        let localPoint = convert(event.locationInWindow, from: nil)
        if isInFoldColumn(localPoint), let row = foldRows.first(where: { localPoint.y >= $0.minY && localPoint.y < $0.maxY }) {
            textView.toggleFold(row.control.region)
            needsDisplay = true
            return
        }

        let line = storage.mutableString.lineRange(for: NSRange(location: clamped, length: 0))
        textView.setSelectedRange(line)
        textView.window?.makeFirstResponder(textView)
    }
}
