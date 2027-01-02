//
//  PresentationLayoutManager.swift
//  TexLab
//

import AppKit
import CoreGraphics
import Foundation

/// A rendered formula ready to draw.
final class MathImage {
    let image: NSImage
    /// Size in PDF points for 10 pt text.
    let size: CGSize
    let depth: CGFloat
    // External TexLab specialist
    /// Where the numbers of its captions are, as parts of it from its top left corner.
    let numberRects: [CGRect]
    /// The margin the renderer leaves around the formula, in PDF points, which holds
    /// strokes that reach past its box. The text is set as if it weren't there.
    static let border: CGFloat = 1

    init?(_ rendered: RenderedMath) {
        guard let image = NSImage(data: rendered.pdfData) else { return nil }
        self.image = image
        size = rendered.size
        depth = rendered.depth
        numberRects = rendered.numberRects
    }
}

/// A source range the editor shows as something else: a rendered formula, or a collapsed
/// environment. The text itself is never changed — only how it is laid out.
final class Replacement {
    enum Kind {
        case math(MathImage, region: MathRegion)
        case fold(FoldableRegion, thumbnail: NSImage?)
        /// Markup hidden without a drawing, such as the `\emph{` and `}` around emphasis.
        case hidden
        /// Markup shown as a drawing: a bullet, a reference chip, a heading or a figure.
        case label(VisualLabel, image: NSImage?)
    }

    var isHidden: Bool {
        if case .hidden = kind { return true }
        return false
    }

    let range: NSRange
    let kind: Kind
    /// Width and height of what is drawn.
    let size: CGSize
    /// How far the drawing reaches below the baseline.
    let descent: CGFloat
    /// Centred on its own line, like display math in the PDF.
    let fillsLine: Bool
    /// How far the drawing reaches outside `size` on every side.
    let bleed: CGFloat
    /// Space kept above and below it on its line.
    let margin: CGFloat
    /// Room it makes between lines, as `\medskip` does.
    let verticalSpace: CGFloat
    /// Starts a new line after it, as `\\` does.
    let breaksLine: Bool
    // External TexLab specialist
    /// The number at the trailing edge, beside display math.
    var equationNumber: EquationNumber?
    /// Distinguishes replacements that look different, for updating only what changed.
    let identity: String

    init(range: NSRange, kind: Kind, size: CGSize, descent: CGFloat, fillsLine: Bool, bleed: CGFloat = 0, margin: CGFloat = 2, verticalSpace: CGFloat = 0, breaksLine: Bool = false, identity: String) {
        self.range = range
        self.kind = kind
        self.size = size
        self.descent = descent
        self.fillsLine = fillsLine
        self.bleed = bleed
        self.margin = margin
        self.verticalSpace = verticalSpace
        self.breaksLine = breaksLine
        self.identity = identity
    }

    func movingBy(_ delta: Int) -> Replacement {
        // External TexLab specialist
        // What it stands for moves with it, or a click would go to where that was.
        let movedKind: Kind
        switch kind {
        case .math(let image, let region): movedKind = .math(image, region: region.shifted(by: delta))
        case .fold(let region, let thumbnail): movedKind = .fold(region.shifted(by: delta), thumbnail: thumbnail)
        case .label(var label, let image):
            label.range.location += delta
            movedKind = .label(label, image: image)
        case .hidden: movedKind = .hidden
        }
        let moved = Replacement(range: NSRange(location: range.location + delta, length: range.length), kind: movedKind, size: size, descent: descent, fillsLine: fillsLine, bleed: bleed, margin: margin, verticalSpace: verticalSpace, breaksLine: breaksLine, identity: identity)
        moved.equationNumber = equationNumber
        return moved
    }

    /// Draws the replacement in `rect` (flipped view coordinates).
    func draw(in rect: NSRect, font: NSFont) {
        switch kind {
        case .math(let math, let region):
            if region.isBlock {
                // External TexLab specialist
                // Drawings and tables keep their colours.
                // A caption's number that may have changed is dimmed.
                RenderedPaper.draw(math.image, in: rect, dimming: region.numberIsStale ? math.numberRects : [])
            } else {
                Self.drawTinted(math.image, in: rect.insetBy(dx: -bleed, dy: -bleed))
            }
        case .fold(let region, let thumbnail):
            FoldChip.draw(region, thumbnail: thumbnail, in: rect, font: font)
        case .hidden:
            break
        case .label(let label, let image):
            VisualLabelRenderer.draw(label, image: image, in: rect, font: font)
        }
    }

    /// Draws black-on-clear artwork in the text colour, so formulas follow Dark Mode. On a
    /// light background it's black already, and is drawn as it is.
    static func drawTinted(_ image: NSImage, in rect: NSRect, color: NSColor = .textColor) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        guard NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua else {
            Artwork.draw(image, in: rect)
            return
        }
        context.saveGState()
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        Artwork.draw(image, in: rect)
        color.setFill()
        rect.fill(using: .sourceAtop)
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

// External TexLab specialist
/// A typeset drawing or table, shown as part of the page, as it will be printed.
enum RenderedPaper {
    /// The margin around the drawing.
    static let padding: CGFloat = 4

    /// The size to draw artwork typeset at 10 pt, scaled like formulas to the editor's
    /// text, and made smaller if need be to fit the editor's width and a screenful.
    static func fittedSize(of size: CGSize, scale: CGFloat, availableWidth: CGFloat, lineHeight: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0 else { return .zero }
        let maxWidth = max(availableWidth * 0.95 - 2 * padding, 40)
        let maxHeight = max(lineHeight * 24, 200)
        let fitted = min(scale, maxWidth / size.width, maxHeight / size.height)
        return CGSize(width: ceil(size.width * fitted), height: ceil(size.height * fitted))
    }

    // External TexLab specialist
    /// Draws the artwork on the page itself, without a card of its own. In Dark Mode black
    /// turns white and colours keep their hue; artwork with a picture in it, which that
    /// would spoil, is on white there.
    static func draw(_ image: NSImage, in rect: NSRect) {
        let artwork = rect.insetBy(dx: padding, dy: padding)
        guard NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua,
              let context = NSGraphicsContext.current?.cgContext else {
            Artwork.draw(image, in: artwork)
            return
        }
        guard !Artwork.holdsPictures(image) else {
            NSColor.white.setFill()
            rect.fill()
            Artwork.draw(image, in: artwork)
            return
        }
        context.saveGState()
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        Artwork.draw(image, in: artwork)
        // The lightness of the negative, over the colours of the original.
        context.setBlendMode(.luminosity)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        context.setBlendMode(.normal)
        Artwork.draw(image, in: artwork)
        context.setBlendMode(.difference)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(rect)
        context.setBlendMode(.destinationIn)
        context.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        context.setBlendMode(.normal)
        Artwork.draw(image, in: artwork)
        context.endTransparencyLayer()
        context.endTransparencyLayer()
        context.endTransparencyLayer()
        context.restoreGState()
    }
}

/// The look of a collapsed environment: a rounded chip with an icon, a summary, the line
/// count and, for figures, a thumbnail of the image.
enum FoldChip {
    static let padding: CGFloat = 6
    static let thumbnailMaxWidth: CGFloat = 120

    static func attributedSummary(for region: FoldableRegion, font: NSFont) -> NSAttributedString {
        let text = NSMutableAttributedString(string: region.summary, attributes: [
            .font: NSFont.systemFont(ofSize: font.pointSize - 1, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        text.append(NSAttributedString(string: "  " + String(localized: "\(region.lineCount) lines"), attributes: [
            .font: NSFont.systemFont(ofSize: font.pointSize - 2),
            .foregroundColor: NSColor.tertiaryLabelColor,
        ]))
        return text
    }

    /// The chip's size for a line of `lineHeight`, never wider than the text; a longer
    /// summary is cut short.
    static func size(for region: FoldableRegion, thumbnail: NSImage?, font: NSFont, lineHeight: CGFloat, availableWidth: CGFloat) -> CGSize {
        if region.kind == .preamble {
            // A bar across the text, easy to find at the top of the document.
            return CGSize(width: max(availableWidth - 2, 0), height: lineHeight + 8)
        }
        let textWidth = ceil(attributedSummary(for: region, font: font).size().width)
        let iconWidth = font.pointSize + 4
        var width = padding + iconWidth + textWidth + padding
        var height = lineHeight
        if let thumbnail {
            let size = thumbnailSize(for: thumbnail, maxHeight: lineHeight * 3.5)
            width += size.width + padding
            height = max(height, size.height + 2 * padding)
        }
        return CGSize(width: min(width, availableWidth), height: height)
    }

    static func thumbnailSize(for image: NSImage, maxHeight: CGFloat) -> CGSize {
        guard image.size.width > 0, image.size.height > 0 else { return .zero }
        let scale = min(maxHeight / image.size.height, thumbnailMaxWidth / image.size.width)
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    /// The collapsed preamble: what it is at the leading edge and Show at the trailing one.
    private static func drawPreamble(_ region: FoldableRegion, in rect: NSRect, font: NSFont) {
        let bar = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 2), xRadius: 7, yRadius: 7)
        NSColor.controlAccentColor.withAlphaComponent(0.10).setFill()
        bar.fill()
        NSColor.controlAccentColor.withAlphaComponent(0.35).setStroke()
        bar.lineWidth = 1
        bar.stroke()

        let size = max(font.pointSize - 1, 10)
        func symbol(_ name: String, size: CGFloat) -> NSImage? {
            NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
                    .applying(NSImage.SymbolConfiguration(paletteColors: [.controlAccentColor])))
        }
        func draw(_ image: NSImage, atX x: CGFloat) {
            let frame = NSRect(x: x, y: rect.midY - image.size.height / 2, width: image.size.width, height: image.size.height)
            image.draw(in: Artwork.aligned(frame), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }

        let inset: CGFloat = 10
        var trailing = rect.maxX - inset
        if let chevron = symbol("chevron.down", size: size - 3) {
            trailing -= chevron.size.width
            draw(chevron, atX: trailing)
            trailing -= 5
        }
        let show = NSAttributedString(string: String(localized: "Show"), attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.controlAccentColor,
        ])
        trailing -= show.size().width
        show.draw(at: NSPoint(x: trailing, y: rect.midY - show.size().height / 2))

        var x = rect.minX + inset
        if let gear = symbol("gearshape.fill", size: size - 1) {
            draw(gear, atX: x)
            x += gear.size.width + 6
        }
        let title = NSMutableAttributedString(string: region.summary, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: NSColor.labelColor,
        ])
        title.append(NSAttributedString(string: "  " + String(localized: "\(region.lineCount) lines"), attributes: [
            .font: NSFont.systemFont(ofSize: size - 1),
            .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        let height = title.size().height
        title.draw(with: NSRect(x: x, y: rect.midY - height / 2, width: max(trailing - 8 - x, 0), height: height),
                   options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    static func draw(_ region: FoldableRegion, thumbnail: NSImage?, in rect: NSRect, font: NSFont) {
        if region.kind == .preamble {
            drawPreamble(region, in: rect, font: font)
            return
        }
        let chip = NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(0.07).setFill()
        chip.fill()
        NSColor.separatorColor.setStroke()
        chip.lineWidth = 0.5
        chip.stroke()

        var x = rect.minX + padding
        if let thumbnail {
            let size = thumbnailSize(for: thumbnail, maxHeight: rect.height - 2 * padding)
            let imageRect = NSRect(x: x, y: rect.midY - size.height / 2, width: size.width, height: size.height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: imageRect, xRadius: 3, yRadius: 3).addClip()
            Artwork.draw(thumbnail, in: imageRect)
            NSGraphicsContext.restoreGraphicsState()
            x += size.width + padding
        }

        let iconSize = font.pointSize
        if let symbol = NSImage(systemSymbolName: region.systemImage, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: iconSize - 2, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor]))) {
            let symbolSize = symbol.size
            let symbolRect = NSRect(x: x + (iconSize - symbolSize.width) / 2, y: rect.midY - symbolSize.height / 2, width: symbolSize.width, height: symbolSize.height)
            symbol.draw(in: Artwork.aligned(symbolRect), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        x += iconSize + 4

        let text = attributedSummary(for: region, font: font)
        let textSize = text.size()
        let available = rect.maxX - padding - x
        text.draw(with: NSRect(x: x, y: rect.midY - textSize.height / 2, width: max(available, 0), height: textSize.height),
                  options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}

/// Lays out the source with some ranges replaced by drawings, using the standard TextKit 1
/// technique: the replaced characters get null glyphs, except the first, which becomes a
/// control glyph as wide as the drawing; line breaks inside get zero advancement, and the
/// line grows to fit the drawing's height.
final class PresentationLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    /// The font of the text, which labels are measured and drawn in.
    var labelFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    /// Sorted by location, never overlapping.
    private(set) var replacements: [Replacement] = []
    // External TexLab specialist
    /// What was replaced when the text was last laid out, kept in step with edits, which drop
    /// the replacements they touch.
    private var laidOutRanges: [NSRange] = []
    /// Ranges whose glyphs must be regenerated once the current edit has finished.
    private var pendingInvalidation: [NSRange] = []

    override init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    // MARK: - Replacements

    /// Replaces the set of replacements, relaying out only what changed.
    func setReplacements(_ newReplacements: [Replacement]) {
        // At the same location the longer one wins, so a collapsed section keeps priority
        // over markup hidden at its start.
        var sorted = newReplacements.sorted {
            $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.range.length > $1.range.length
        }
        // Drop any that overlap an earlier one.
        var accepted: [Replacement] = []
        for replacement in sorted where accepted.last.map({ NSMaxRange($0.range) <= replacement.range.location }) ?? true {
            accepted.append(replacement)
        }
        sorted = accepted

        let signature: (Replacement) -> String = { "\($0.range.location):\($0.range.length):\($0.identity)" }
        let oldKeys = Set(replacements.map(signature))
        let newKeys = Set(sorted.map(signature))
        // External TexLab specialist
        guard oldKeys != newKeys else {
            flushPendingInvalidation()
            return
        }

        let changed = replacements.filter { !newKeys.contains(signature($0)) } + sorted.filter { !oldKeys.contains(signature($0)) }
        replacements = sorted
        let pending = pendingInvalidation
        pendingInvalidation.removeAll()
        relayout(changed.map(\.range) + pending)
    }

    /// Lays out again the paragraphs the changes in `ranges` are in. TextKit keeps the line
    /// breaks and positions of text beside what is invalidated, so invalidating only the
    /// characters that changed leaves drawings where they were in the last layout: past the
    /// edge, or over the text. A hidden line break joins its paragraph with the next one, so
    /// paragraphs joined before or after the change are laid out together.
    private func relayout(_ ranges: [NSRange]) {
        guard !ranges.isEmpty, let string = textStorage?.mutableString, string.length > 0 else { return }
        func isJoined(at lineBreak: Int) -> Bool {
            replacement(containing: lineBreak) != nil || Self.index(of: lineBreak, in: laidOutRanges) { $0 } != nil
        }
        var merged: [NSRange] = []
        for range in ranges.map({ clamped($0, to: string.length) }).sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, NSMaxRange(range) <= NSMaxRange(last), range.location >= last.location { continue }
            var paragraphs = string.paragraphRange(for: range)
            // The paragraph before ends where this one starts, and its last line with it.
            var isNeighbour = false
            while paragraphs.location > 0, !isNeighbour || isJoined(at: paragraphs.location - 1) {
                isNeighbour = isNeighbour || !isJoined(at: paragraphs.location - 1)
                paragraphs = NSUnionRange(paragraphs, string.paragraphRange(for: NSRange(location: paragraphs.location - 1, length: 0)))
            }
            isNeighbour = false
            while NSMaxRange(paragraphs) < string.length, !isNeighbour || isJoined(at: NSMaxRange(paragraphs) - 1) {
                isNeighbour = isNeighbour || !isJoined(at: NSMaxRange(paragraphs) - 1)
                paragraphs = NSUnionRange(paragraphs, string.paragraphRange(for: NSRange(location: NSMaxRange(paragraphs), length: 0)))
            }
            if let last = merged.last, NSMaxRange(last) >= paragraphs.location {
                merged[merged.count - 1] = NSUnionRange(last, paragraphs)
            } else {
                merged.append(paragraphs)
            }
        }
        for range in merged {
            invalidate(range)
        }
        laidOutRanges = replacements.map(\.range)
    }

    /// Text that was edited or restyled: a hidden line break can join it with a paragraph the
    /// text system doesn't know to lay out again.
    override func processEditing(for textStorage: NSTextStorage, edited editMask: NSTextStorageEditActions, range newCharRange: NSRange, changeInLength delta: Int, invalidatedRange invalidatedCharRange: NSRange) {
        super.processEditing(for: textStorage, edited: editMask, range: newCharRange, changeInLength: delta, invalidatedRange: invalidatedCharRange)
        if !replacements.isEmpty {
            pendingInvalidation.append(NSUnionRange(newCharRange, invalidatedCharRange))
        }
    }

    /// Keeps replacements in step with an edit, while the text storage processes it.
    /// Replacements the edit touches are dropped and relaid out once the edit is done.
    func textWillChange(editedRange: NSRange, changeInLength delta: Int) {
        let oldEnd = NSMaxRange(editedRange) - delta
        if let current = room {
            room = (current.paragraph.adjusted(editedRange: editedRange, changeInLength: delta), current.height)
        }
        laidOutRanges = laidOutRanges.map { $0.adjusted(editedRange: editedRange, changeInLength: delta) }
        pendingInvalidation = pendingInvalidation.map { $0.adjusted(editedRange: editedRange, changeInLength: delta) }
        guard !replacements.isEmpty else { return }
        var kept: [Replacement] = []
        for replacement in replacements {
            if NSMaxRange(replacement.range) <= editedRange.location {
                kept.append(replacement)
            } else if replacement.range.location >= oldEnd {
                kept.append(replacement.movingBy(delta))
            // External TexLab specialist
            } else if replacement.isTableEditor, editedRange.location > replacement.range.location, oldEnd < NSMaxRange(replacement.range) {
                kept.append(replacement.adjusted(editedRange: editedRange, changeInLength: delta))
            } else {
                let start = min(replacement.range.location, editedRange.location)
                let end = max(NSMaxRange(replacement.range) + delta, NSMaxRange(editedRange))
                pendingInvalidation.append(NSRange(location: start, length: max(end - start, 0)))
            }
        }
        replacements = kept
    }

    /// Relays out replacements dropped by an edit. Call after the edit has been processed.
    func flushPendingInvalidation() {
        guard !pendingInvalidation.isEmpty else { return }
        let ranges = pendingInvalidation
        pendingInvalidation.removeAll()
        // External TexLab specialist
        relayout(ranges)
    }

    private func invalidate(_ range: NSRange) {
        guard range.length > 0 else { return }
        invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
        invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        invalidateDisplay(forCharacterRange: range)
    }

    private func clamped(_ range: NSRange, to length: Int) -> NSRange {
        let location = min(range.location, length)
        return NSRange(location: location, length: min(range.length, length - location))
    }

    /// The replacement covering `location`, if any.
    func replacement(containing location: Int) -> Replacement? {
        // External TexLab specialist
        Self.index(of: location, in: replacements, range: \.range).map { replacements[$0] }
    }

    /// The one of `items`, sorted and not overlapping, whose range has `location`.
    private static func index<Item>(of location: Int, in items: [Item], range: (Item) -> NSRange) -> Int? {
        var low = 0
        var high = items.count - 1
        while low <= high {
            let middle = (low + high) / 2
            let range = range(items[middle])
            if location < range.location {
                high = middle - 1
            } else if location >= NSMaxRange(range) {
                low = middle + 1
            } else {
                return middle
            }
        }
        return nil
    }

    /// Replacements whose first character lies in `range`.
    private func replacements(anchoredIn range: NSRange) -> [Replacement] {
        replacements.filter { NSLocationInRange($0.range.location, range) }
    }

    /// The replacement drawn at `point` (text view coordinates).
    func replacement(at point: NSPoint) -> Replacement? {
        // External TexLab specialist
        // Found from the layout, not from what was drawn last: after an edit only what changed
        // is drawn again, and the rest still has to answer a click.
        guard !replacements.isEmpty, numberOfGlyphs > 0, let textContainer = textContainers.first, let textView = textContainer.textView else { return nil }
        let origin = textView.textContainerOrigin
        let glyph = glyphIndex(for: NSPoint(x: point.x - origin.x, y: point.y - origin.y), in: textContainer)
        var line = NSRange()
        _ = lineFragmentRect(forGlyphAt: glyph, effectiveRange: &line)
        return replacements(anchoredIn: characterRange(forGlyphRange: line, actualGlyphRange: nil)).first {
            !$0.isHidden && drawing(of: $0, in: textContainer, at: origin).rect.contains(point)
        }
    }

    /// Whether all of `line` (including its line break) is hidden markup, such as a
    /// `\begin{itemize}` line in the visual preview.
    func isLineHidden(_ line: NSRange) -> Bool {
        guard line.length > 0, let replacement = replacement(containing: line.location), replacement.isHidden else { return false }
        return NSMaxRange(replacement.range) >= NSMaxRange(line)
    }

    /// Whether the line starting at `location` is hidden inside a replacement.
    func isHidden(_ location: Int) -> Bool {
        guard let replacement = replacement(containing: location), !replacement.isHidden else { return false }
        return location != replacement.range.location
    }

    // External TexLab specialist
    // MARK: - Room for the editing preview

    /// Room kept below a paragraph, where the editing preview goes without covering text.
    private(set) var room: (paragraph: NSRange, height: CGFloat)?

    /// Keeps `height` free below the paragraph `range` ends in, or nowhere when nil.
    /// Returns whether anything moved.
    @discardableResult
    func setRoom(_ height: CGFloat, below range: NSRange?) -> Bool {
        guard let string = textStorage?.mutableString, string.length > 0 else {
            room = nil
            return false
        }
        var new: (paragraph: NSRange, height: CGFloat)?
        if let range, height > 0 {
            let end = min(NSMaxRange(range), string.length)
            var paragraph = string.paragraphRange(for: NSRange(location: end, length: 0))
            // A line whose break is hidden goes on into the next.
            while NSMaxRange(paragraph) < string.length, replacement(containing: NSMaxRange(paragraph) - 1) != nil {
                paragraph = NSUnionRange(paragraph, string.paragraphRange(for: NSRange(location: NSMaxRange(paragraph), length: 0)))
            }
            new = (paragraph, height)
        }
        if let new, let room, NSEqualRanges(new.paragraph, room.paragraph), new.height == room.height { return false }
        let old = room
        guard old != nil || new != nil else { return false }
        room = new
        relayout([old?.paragraph, new?.paragraph].compactMap { $0 })
        return true
    }

    /// The room kept below the paragraph that ends at `end`.
    func roomBelowParagraph(endingAt end: Int) -> CGFloat {
        guard let room, NSMaxRange(room.paragraph) == end else { return 0 }
        return room.height
    }

    // MARK: - Glyph generation

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard !replacements.isEmpty else { return 0 }
        var modified: [NSLayoutManager.GlyphProperty]?
        for index in 0..<glyphRange.length {
            let character = charIndexes[index]
            guard let replacement = replacement(containing: character) else { continue }
            if modified == nil {
                modified = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
            }
            // External TexLab specialist
            if character == replacement.range.location && (!replacement.isHidden || startsParagraph(character)) {
                modified?[index] = .controlCharacter
            } else if !props[index].contains(.controlCharacter) {
                // Line breaks stay control characters so they can be given zero advancement.
                modified?[index] = .null
            }
        }
        guard let modified else { return 0 }
        modified.withUnsafeBufferPointer { buffer in
            layoutManager.setGlyphs(glyphs, properties: buffer.baseAddress!, characterIndexes: charIndexes, font: aFont, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }

    // External TexLab specialist
    /// Whether a line break that shows comes just before `location`. TextKit sets null glyphs
    /// there at the end of the line before, and the line they start then takes the indent of
    /// a continuation line; a control glyph of no width keeps them with their own line.
    private func startsParagraph(_ location: Int) -> Bool {
        guard location > 0 else { return true }
        return textStorage?.mutableString.character(at: location - 1) == Char.newline && replacement(containing: location - 1) == nil
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let replacement = replacement(containing: charIndex) else { return action }
        guard charIndex == replacement.range.location, !replacement.isHidden else { return .zeroAdvancement }
        return replacement.breaksLine ? .lineBreak : .whitespace
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        boundingBoxForControlGlyphAt glyphIndex: Int,
        for textContainer: NSTextContainer,
        proposedLineFragment proposedRect: NSRect,
        glyphPosition: NSPoint,
        characterIndex charIndex: Int
    ) -> NSRect {
        guard let replacement = replacement(containing: charIndex), charIndex == replacement.range.location else {
            return NSRect(x: 0, y: 0, width: 0, height: 0)
        }
        // Display math is centred when drawn; its glyph only takes the formula's width, so
        // the line can never overflow and push what follows onto the next line.
        return NSRect(x: 0, y: 0, width: replacement.size.width, height: replacement.size.height)
    }

    /// Makes lines tall enough for the drawings they contain.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        // External TexLab specialist
        guard !replacements.isEmpty || room != nil else { return false }
        let characters = characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        // Like space after a paragraph, the editing preview's room is part of the last line.
        // (That line can also hold the start of the next paragraph, when it is hidden.)
        let room = self.room.flatMap { NSLocationInRange(NSMaxRange($0.paragraph) - 1, characters) ? $0.height : nil } ?? 0
        let anchored = replacements(anchoredIn: characters).filter { !$0.isHidden }
        guard !anchored.isEmpty else {
            lineFragmentRect.pointee.size.height += room
            return room > 0
        }

        // Space after the paragraph is part of its last line, and stays below the drawing.
        var spacing: CGFloat = 0
        if characters.length > 0, let storage = textStorage, NSMaxRange(characters) <= storage.length,
           storage.mutableString.character(at: NSMaxRange(characters) - 1) == Char.newline,
           let style = storage.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle {
            spacing = style.paragraphSpacing
        }
        // Skips such as \medskip make room above the line they start, or below the one they
        // end. On a line of their own they are all there is of it, however small.
        var above: CGFloat = 0
        var below: CGFloat = 0
        for replacement in anchored where replacement.verticalSpace > 0 {
            if isEmptySpace(from: characters.location, to: replacement.range.location) {
                above += replacement.verticalSpace
            } else {
                below += replacement.verticalSpace
            }
        }
        if above > 0, isEmptySpace(from: characters.location, to: NSMaxRange(characters)) {
            let height = max(above, 1) + spacing
            // External TexLab specialist
            lineFragmentRect.pointee.size.height = height + room
            lineFragmentUsedRect.pointee.size.height = height
            baselineOffset.pointee = min(baselineOffset.pointee, above)
            return true
        }
        var ascent = baselineOffset.pointee
        var descent = max(lineFragmentRect.pointee.height - ascent - spacing, 0)
        for replacement in anchored where replacement.size.height > 0 {
            ascent = max(ascent, replacement.size.height - replacement.descent + replacement.margin)
            descent = max(descent, replacement.descent + replacement.margin)
        }
        ascent += above
        descent += below
        let height = ascent + descent + spacing
        // External TexLab specialist
        guard height > lineFragmentRect.pointee.height + 0.5 else {
            lineFragmentRect.pointee.size.height += room
            return room > 0
        }
        lineFragmentRect.pointee.size.height = height + room
        lineFragmentUsedRect.pointee.size.height = max(lineFragmentUsedRect.pointee.height, height)
        baselineOffset.pointee = ascent
        return true
    }

    /// Whether nothing in the characters from `start` to `end` shows: they are spaces, hidden
    /// markup or skips.
    private func isEmptySpace(from start: Int, to end: Int) -> Bool {
        guard let string = textStorage?.mutableString else { return true }
        var index = start
        while index < min(end, string.length) {
            if let replacement = replacement(containing: index) {
                guard replacement.isHidden || replacement.verticalSpace > 0 else { return false }
                index = NSMaxRange(replacement.range)
            } else {
                guard Char.isWhitespace(string.character(at: index)) else { return false }
                index += 1
            }
        }
        return true
    }

    /// The room skips make at the start of `paragraph`, above its first line of text.
    func skipAbove(_ paragraph: NSRange) -> CGFloat {
        guard !isEmptySpace(from: paragraph.location, to: NSMaxRange(paragraph)) else { return 0 }
        return replacements(anchoredIn: paragraph).reduce(0) { total, replacement in
            replacement.verticalSpace > 0 && isEmptySpace(from: paragraph.location, to: replacement.range.location)
                ? total + replacement.verticalSpace : total
        }
    }

    // MARK: - Drawing

    /// The theorem-like blocks to set off with a bar.
    var blocks: () -> [VisualBlock] = { [] }

    /// Where `value` falls on a whole pixel of the window's screen.
    private func pixelAligned(_ value: CGFloat) -> CGFloat {
        let scale = max(textContainers.first?.textView?.window?.backingScaleFactor ?? 2, 1)
        return (value * scale).rounded() / scale
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let textContainer = textContainers.first, let storage = textStorage else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        for block in blocks() where NSIntersectionRange(block.range, characters).length > 0 && NSMaxRange(block.range) <= storage.length {
            // Collapsed, or inside something collapsed.
            if let replacement = replacement(containing: block.range.location), case .fold = replacement.kind { continue }
            let first = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: block.range.location), effectiveRange: nil)
            // The last line may be inside a formula or a collapsed part, drawn at its start.
            var lastCharacter = NSMaxRange(block.range) - 1
            if let replacement = replacement(containing: lastCharacter) {
                lastCharacter = max(replacement.range.location, block.range.location)
            }
            let last = lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: lastCharacter), effectiveRange: nil)
            let firstStyle = storage.attribute(.paragraphStyle, at: block.range.location, effectiveRange: nil) as? NSParagraphStyle
            let lastStyle = storage.attribute(.paragraphStyle, at: lastCharacter, effectiveRange: nil) as? NSParagraphStyle
            let top = pixelAligned(origin.y + first.minY + (block.range.location > 0 ? firstStyle?.paragraphSpacingBefore ?? 0 : 0) + 3)
            // External TexLab specialist
            let lastParagraph = storage.mutableString.paragraphRange(for: NSRange(location: lastCharacter, length: 0))
            let bottom = pixelAligned(origin.y + last.maxY - (lastStyle?.paragraphSpacing ?? 0) - roomBelowParagraph(endingAt: NSMaxRange(lastParagraph)) + 1)
            guard bottom > top else { continue }
            let width: CGFloat = block.style == .proof ? 2 : 3
            let x = pixelAligned(origin.x + textContainer.lineFragmentPadding + CGFloat(block.depth) * SyntaxTheme.blockIndent)
            BlockPalette.color(for: block.style).setFill()
            NSBezierPath(roundedRect: NSRect(x: x, y: top, width: width, height: bottom - top), xRadius: width / 2, yRadius: width / 2).fill()
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        guard !replacements.isEmpty, let textContainer = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let font = labelFont

        for replacement in replacements(anchoredIn: characters) where !replacement.isHidden {
            // External TexLab specialist
            let (rect, edge) = drawing(of: replacement, in: textContainer, at: origin)
            replacement.draw(in: rect, font: font)
            replacement.equationNumber?.draw(trailingAt: edge, middle: rect.midY)
        }
    }

    // External TexLab specialist
    /// Where `replacement` is drawn, and the edge its number ends at, with the text container at
    /// `origin`.
    private func drawing(of replacement: Replacement, in textContainer: NSTextContainer, at origin: NSPoint) -> (rect: NSRect, edge: CGFloat) {
        let glyph = glyphIndexForCharacter(at: replacement.range.location)
        let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        // External TexLab specialist
        // The glyph's own position: its bounding box can be given at the far edge of the
        // line when the line before breaks inside the source a formula hides.
        let position = location(forGlyphAt: glyph)
        let baseline = fragment.minY + position.y
        let leadingEdge = fragment.minX + position.x
        var x = leadingEdge
        var edge = leadingEdge + replacement.size.width
        if replacement.fillsLine {
            // Centre in the visible text width, like display math in the PDF.
            let padding = textContainer.lineFragmentPadding
            var usable = textContainer.size.width
            if let textView = textContainer.textView {
                usable = min(usable, textView.visibleRect.width - 2 * textView.textContainerInset.width)
            }
            usable -= 2 * padding
            // Within the paragraph's indents, in a block or a list.
            let style = textStorage?.attribute(.paragraphStyle, at: replacement.range.location, effectiveRange: nil) as? NSParagraphStyle
            let leading = style?.firstLineHeadIndent ?? 0
            usable -= leading + max(-(style?.tailIndent ?? 0), 0)
            // External TexLab specialist
            x = max(fragment.minX + padding + leading + (usable - replacement.size.width) / 2, leadingEdge)
            edge = fragment.minX + padding + leading + usable
            if let number = replacement.equationNumber {
                // The formula makes way when it reaches as far as its number.
                x = max(min(x, edge - number.room - replacement.size.width), leadingEdge)
            }
        }
        // On whole pixels, so formulas, chips and pictures have crisp edges and sit on
        // the baseline of the text around them.
        let rect = NSRect(
            x: pixelAligned(origin.x + x),
            y: pixelAligned(origin.y + baseline) - (replacement.size.height - replacement.descent),
            width: replacement.size.width,
            height: replacement.size.height
        )
        return (rect, origin.x + edge)
    }
}
