//
//  ReferencePreviewView.swift
//  TexLab
//

import AppKit
import CoreGraphics
import Foundation

// External TexLab specialist
/// What the popover over a reference shows: for each key, what it is, the formula, text or
/// picture, and where it is. Each is clicked to go there.
final class ReferencePreviewView: NSView {
    static let maximumWidth: CGFloat = 440
    private static let minimumWidth: CGFloat = 170
    /// The most keys of one command shown in full.
    private static let maximumCards = 4
    static let cornerRadius: CGFloat = 10

    private let content = FlippedContentView()
    private let border = NSBox()

    override var isFlipped: Bool { true }

    /// The preview of `previews`, as tall as it needs, up to `maximumHeight`.
    init(_ previews: [ReferencePreview], artwork: ReferenceArtwork, maximumSize: CGSize, name: (URL) -> String, open: @escaping (ReferencePreview) -> Void) {
        super.init(frame: .zero)
        let background = NSVisualEffectView()
        background.material = .popover
        background.state = .active
        background.maskImage = Self.mask
        background.autoresizingMask = [.width, .height]
        addSubview(background)
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        border.boxType = .custom
        border.borderColor = .separatorColor
        border.borderWidth = 1
        border.cornerRadius = Self.cornerRadius
        border.fillColor = .clear
        border.autoresizingMask = [.width, .height]
        border.setAccessibilityElement(false)
        addSubview(border)

        let shown = previews.prefix(Self.maximumCards)
        let width = min(Self.maximumWidth, maximumSize.width)
        var cards: [ReferenceCardView] = []
        var more: NSTextField?
        if previews.count > shown.count {
            let label = NSTextField(labelWithString: String(localized: "and \(previews.count - shown.count) more"))
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.sizeToFit()
            more = label
        }
        let moreHeight = more.map { $0.frame.height + 12 } ?? 0
        var height: CGFloat = 0
        // Several share the room; if it still isn't enough, each says less.
        for bodyHeight in [shown.count == 1 ? 230 : shown.count == 2 ? 130 : 90, 90, 60, 36] as [CGFloat] {
            cards = shown.map { ReferenceCardView($0, artwork: artwork, width: width, bodyHeight: bodyHeight, showsKey: previews.count > 1, name: name, open: open) }
            height = cards.map(\.frame.height).reduce(0, +) + CGFloat(max(cards.count - 1, 0)) + moreHeight
            if height <= maximumSize.height { break }
        }
        // No wider than what is in it.
        let fitted = min(max(cards.map(\.naturalWidth).max() ?? 0, Self.minimumWidth), width).rounded(.up)
        var y: CGFloat = 0
        for (index, card) in cards.enumerated() {
            if index > 0 {
                let line = NSBox(frame: NSRect(x: 0, y: y, width: fitted, height: 1))
                line.boxType = .separator
                content.addSubview(line)
                y += 1
            }
            card.setFrameSize(NSSize(width: fitted, height: card.frame.height))
            card.setFrameOrigin(NSPoint(x: 0, y: y))
            content.addSubview(card)
            y += card.frame.height
        }
        if let more {
            more.setFrameOrigin(NSPoint(x: ReferenceCardView.padding - 2, y: y + 2))
            content.addSubview(more)
        }
        let size = NSSize(width: fitted, height: min(height, maximumSize.height).rounded(.up))
        setFrameSize(size)
        for view in [background, content, border] { view.frame = bounds }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "What the reference points to"))
    }

    required init?(coder: NSCoder) {
        return nil
    }

    /// Rounded corners for the material behind, which the window's shadow follows.
    private static let mask: NSImage = {
        let radius = cornerRadius
        let image = NSImage(size: NSSize(width: 2 * radius + 1, height: 2 * radius + 1), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }()
}

private final class FlippedContentView: NSView {
    override var isFlipped: Bool { true }
}

/// What one key points to.
private final class ReferenceCardView: NSView {
    static let padding: CGFloat = 12

    private let preview: ReferencePreview
    private let open: (ReferencePreview) -> Void
    private let footer = NSTextField(labelWithString: "")
    /// The width its content takes, margins included.
    private(set) var naturalWidth: CGFloat = 0
    private var isHovered = false {
        didSet { updateFooter() }
    }
    private var isPressed = false {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    init(_ preview: ReferencePreview, artwork: ReferenceArtwork, width: CGFloat, bodyHeight: CGFloat, showsKey: Bool, name: (URL) -> String, open: @escaping (ReferencePreview) -> Void) {
        self.preview = preview
        self.open = open
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        let padding = Self.padding
        let available = width - 2 * padding
        var y: CGFloat = 10
        var widest: CGFloat = 0

        // What it is.
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: preview.kind.systemImage, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        icon.contentTintColor = .secondaryLabelColor
        icon.frame = NSRect(x: padding, y: y, width: 16, height: 16)
        icon.setAccessibilityElement(false)
        addSubview(icon)
        let heading = NSMutableAttributedString(string: preview.heading, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.labelColor,
        ])
        if let title = preview.title {
            heading.append(NSAttributedString(string: "  " + title, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor,
            ]))
        }
        if showsKey || preview.kind == .missing {
            heading.append(NSAttributedString(string: "  " + preview.key, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        widest = max(widest, 22 + addLabel(NSTextField(labelWithAttributedString: heading), x: padding + 20, y: y, width: available - 22))
        y += 16

        // The picture or drawing, then the text.
        var body = preview.body
        if let (view, size) = Self.artworkView(for: preview, artwork: artwork, width: available, height: bodyHeight) {
            y += 8
            view.frame = NSRect(x: padding, y: y, width: size.width, height: size.height)
            addSubview(view)
            y += size.height
            widest = max(widest, size.width)
            // A float is typeset with its caption.
            if let drawing = preview.drawing, drawing.isFloat, artwork.math[drawing.key] != nil { body = [] }
        } else if let picture = preview.picture {
            body = [.text((picture as NSString).lastPathComponent, .code), .paragraph] + body
        }
        if !body.isEmpty {
            let text = ReferenceTextView(body, artwork: artwork, isProse: preview.kind != .citation && preview.kind != .missing, width: available, height: bodyHeight)
            if text.frame.height > 0 {
                y += 7
                text.setFrameOrigin(NSPoint(x: padding, y: y))
                // Formulas are centred in what the popover turns out to be.
                text.autoresizingMask = [.width]
                addSubview(text)
                y += text.frame.height
                widest = max(widest, text.naturalWidth)
            }
        }
        if let note = preview.note {
            y += 7
            let label = NSTextField(wrappingLabelWithString: note)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.isSelectable = false
            label.preferredMaxLayoutWidth = available
            let size = label.sizeThatFits(NSSize(width: available, height: 60))
            label.frame = NSRect(x: padding - 2, y: y, width: available + 2, height: ceil(size.height))
            addSubview(label)
            y += ceil(size.height)
            widest = max(widest, min(size.width, available))
        }
        if let place = preview.place {
            y += 7
            footer.stringValue = place.file.map { String(localized: "\(name($0)), line \(place.line)") } ?? String(localized: "Line \(place.line)")
            footer.font = .systemFont(ofSize: 11)
            footer.lineBreakMode = .byTruncatingHead
            updateFooter()
            widest = max(widest, addLabel(footer, x: padding - 2, y: y, width: available))
            y += 14
        }
        y += 10
        naturalWidth = ceil(widest) + 2 * padding
        setFrameSize(NSSize(width: width, height: y.rounded(.up)))

        setAccessibilityElement(true)
        setAccessibilityRole(preview.place == nil ? .staticText : .button)
        let words = preview.body.map { piece in
            switch piece {
            case .text(let text, _): text
            case .math(let region): region.snippet
            case .paragraph: "\n"
            }
        }.joined()
        setAccessibilityLabel([heading.string, words, preview.note, footer.stringValue].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
        setAccessibilityHelp(preview.place == nil ? nil : String(localized: "Goes to where it is defined"))
    }

    required init?(coder: NSCoder) {
        return nil
    }

    /// Adds a label on one line and returns how wide its text is.
    private func addLabel(_ label: NSTextField, x: CGFloat, y: CGFloat, width: CGFloat) -> CGFloat {
        label.usesSingleLineMode = true
        if label.lineBreakMode != .byTruncatingHead { label.lineBreakMode = .byTruncatingTail }
        label.sizeToFit()
        let size = label.frame.size
        label.frame = NSRect(x: x, y: y, width: width, height: size.height)
        label.autoresizingMask = [.width]
        addSubview(label)
        return min(size.width, width)
    }

    /// The picture, drawing or table, no larger than the room there is.
    private static func artworkView(for preview: ReferencePreview, artwork: ReferenceArtwork, width: CGFloat, height: CGFloat) -> (NSView, CGSize)? {
        let image: NSImage
        let natural: CGSize
        let isPaper: Bool
        if let drawing = preview.drawing, let math = artwork.math[drawing.key] {
            // Typeset at 10 pt, shown at the size of the text.
            image = math.image
            natural = CGSize(width: math.size.width * 1.25, height: math.size.height * 1.25)
            isPaper = true
        } else if let path = preview.picture, let picture = artwork.pictures[path] {
            image = picture
            natural = picture.size
            isPaper = false
        } else {
            return nil
        }
        guard natural.width > 0, natural.height > 0 else { return nil }
        let margin = isPaper ? 2 * RenderedPaper.padding : 0
        let scale = min((width - margin) / natural.width, (height - margin) / natural.height, 1)
        let size = CGSize(width: ceil(natural.width * scale + margin), height: ceil(natural.height * scale + margin))
        return (ReferenceArtworkView(image: image, isPaper: isPaper), size)
    }

    // MARK: Clicking

    private func updateFooter() {
        footer.textColor = isHovered && preview.place != nil ? .linkColor : .secondaryLabelColor
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isPressed else { return }
        NSColor.labelColor.withAlphaComponent(0.06).setFill()
        bounds.fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The card is one button, whatever is in it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        frame.contains(point) ? self : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        // The popover's window is never the key one.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
    }

    override func cursorUpdate(with event: NSEvent) {
        (preview.place == nil ? NSCursor.arrow : .pointingHand).set()
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { isPressed = preview.place != nil }

    override func mouseDragged(with event: NSEvent) {
        isPressed = preview.place != nil && bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        open(preview)
    }

    override func accessibilityPerformPress() -> Bool {
        guard preview.place != nil else { return false }
        open(preview)
        return true
    }
}

private final class ReferenceArtworkView: NSView {
    private let image: NSImage
    private let isPaper: Bool

    init(image: NSImage, isPaper: Bool) {
        self.image = image
        self.isPaper = isPaper
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if isPaper {
            RenderedPaper.draw(image, in: bounds)
        } else {
            Artwork.draw(image, in: bounds)
        }
    }
}

// MARK: - Text with formulas

/// A few lines of text with typeset formulas in them, cut with an ellipsis where they don't
/// fit.
private final class ReferenceTextView: NSView {
    private let storage = NSTextStorage()
    private let manager = NSLayoutManager()
    private let container: NSTextContainer
    /// How wide its longest line is.
    private(set) var naturalWidth: CGFloat = 0

    override var isFlipped: Bool { true }

    init(_ pieces: [ReferencePiece], artwork: ReferenceArtwork, isProse: Bool, width: CGFloat, height: CGFloat) {
        container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        storage.setAttributedString(Self.text(pieces, artwork: artwork, isProse: isProse, width: width, height: height))
        cut(to: height)
        manager.ensureLayout(for: container)
        let used = manager.usedRect(for: container)
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, used, _, _, _ in
            // A centred line is as wide as what is on it.
            self.naturalWidth = max(self.naturalWidth, used.width)
        }
        naturalWidth = ceil(naturalWidth) + 1
        setFrameSize(NSSize(width: width, height: ceil(used.height)))
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    /// Narrowing to the popover's width, which is at least the longest line's, only centres
    /// the formulas again.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if newSize.width > 0, abs(container.size.width - newSize.width) > 0.5 {
            container.size = NSSize(width: newSize.width, height: .greatestFiniteMagnitude)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let glyphs = manager.glyphRange(for: container)
        manager.drawBackground(forGlyphRange: glyphs, at: .zero)
        manager.drawGlyphs(forGlyphRange: glyphs, at: .zero)
    }

    private static let beforeEllipsis = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:"))

    /// Ends the text with an ellipsis on the last line that fits.
    private func cut(to height: CGFloat) {
        manager.ensureLayout(for: container)
        guard manager.usedRect(for: container).height > height + 1 else { return }
        var end = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { rect, _, _, glyphs, stop in
            if rect.maxY > height, end > 0 {
                stop.pointee = true
            } else {
                end = NSMaxRange(self.manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
            }
        }
        let whole = storage.mutableString
        // Words go until there is room for the ellipsis on that line.
        for _ in 0..<12 {
            while end > 0, let scalar = Unicode.Scalar(whole.character(at: end - 1)), Self.beforeEllipsis.contains(scalar) { end -= 1 }
            guard end > 0 else { return }
            let attributes = storage.attributes(at: end - 1, effectiveRange: nil).filter { $0.key != .attachment }
            let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: NSRange(location: 0, length: end)))
            // After a displayed formula it would read as part of it.
            let isDisplayed = whole.character(at: end - 1) == unichar(NSTextAttachment.character)
                && (attributes[.paragraphStyle] as? NSParagraphStyle)?.alignment == .center
            text.append(NSAttributedString(string: isDisplayed ? "\n…" : "…", attributes: attributes))
            let measured = Self.height(of: text, width: container.size.width)
            if measured <= height + 1 {
                storage.setAttributedString(text)
                return
            }
            let space = whole.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards, range: NSRange(location: 0, length: end))
            guard space.location != NSNotFound, space.location > 0 else { return }
            end = space.location
        }
    }

    private static func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        return manager.usedRect(for: container).height
    }

    private static func font(_ style: ReferencePiece.Style, isProse: Bool) -> NSFont {
        if style.contains(.code) { return .monospacedSystemFont(ofSize: 11, weight: .regular) }
        // The document's own words in a serif face, as they will be printed.
        var descriptor = NSFont.systemFont(ofSize: 13, weight: style.contains(.bold) ? .semibold : .regular).fontDescriptor
        if isProse, let serif = descriptor.withDesign(.serif) { descriptor = serif }
        if style.contains(.italic) { descriptor = descriptor.withSymbolicTraits(descriptor.symbolicTraits.union(.italic)) }
        return NSFont(descriptor: descriptor, size: 13) ?? .systemFont(ofSize: 13)
    }

    private static func text(_ pieces: [ReferencePiece], artwork: ReferenceArtwork, isProse: Bool, width: CGFloat, height: CGFloat) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let plain = NSMutableParagraphStyle()
        plain.lineSpacing = 1.5
        plain.paragraphSpacing = 4
        let centred = plain.mutableCopy() as! NSMutableParagraphStyle
        centred.alignment = .center
        centred.paragraphSpacingBefore = 3

        func breakLine() {
            if result.length > 0, !result.string.hasSuffix("\n") { result.append(NSAttributedString(string: "\n", attributes: [.font: font([], isProse: isProse), .paragraphStyle: plain])) }
        }
        var startsParagraph = false
        for piece in pieces {
            switch piece {
            case .paragraph:
                startsParagraph = true
            case .text(let words, let style):
                var words = words
                if startsParagraph || result.string.hasSuffix("\n") {
                    if startsParagraph { breakLine() }
                    words = String(words.drop { $0 == " " })
                }
                guard !words.isEmpty else { continue }
                startsParagraph = false
                result.append(NSAttributedString(string: words, attributes: [
                    .font: font(style, isProse: isProse), .foregroundColor: NSColor.labelColor, .paragraphStyle: plain,
                ]))
            case .math(let region):
                if startsParagraph || region.isDisplay { breakLine() }
                startsParagraph = false
                let base = font([], isProse: isProse)
                let paragraph = region.isDisplay ? centred : plain
                if let math = artwork.math[region.key] {
                    let attachment = NSTextAttachment()
                    attachment.attachmentCell = ReferenceFormulaCell(math, isBlock: region.isBlock, isDisplay: region.isDisplay, font: base, width: width, height: height)
                    let formula = NSMutableAttributedString(attachment: attachment)
                    formula.addAttributes([.font: base, .paragraphStyle: paragraph], range: NSRange(location: 0, length: formula.length))
                    result.append(formula)
                } else {
                    // Its source, while it's being typeset or when it can't be.
                    let source = region.snippet.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    result.append(NSAttributedString(string: source.count > 240 ? String(source.prefix(239)) + "…" : source, attributes: [
                        .font: font(.code, isProse: isProse), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: region.isDisplay ? centred : plain,
                    ]))
                }
                if region.isDisplay { breakLine() }
            }
        }
        while result.string.hasSuffix("\n") { result.deleteCharacters(in: NSRange(location: result.length - 1, length: 1)) }
        // Nothing above the first line.
        if result.length > 0, let first = result.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle, first.paragraphSpacingBefore > 0,
           let style = first.mutableCopy() as? NSMutableParagraphStyle {
            style.paragraphSpacingBefore = 0
            let line = (result.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
            result.addAttribute(.paragraphStyle, value: style, range: line)
        }
        return result
    }
}

/// A typeset formula in a line of text, as sharp as the text and in its colour.
private final class ReferenceFormulaCell: NSTextAttachmentCell {
    private let math: MathImage
    private let isBlock: Bool
    private let scale: CGFloat
    private var border: CGFloat { isBlock ? 0 : MathImage.border }

    init(_ math: MathImage, isBlock: Bool, isDisplay: Bool, font: NSFont, width: CGFloat, height: CGFloat) {
        self.math = math
        self.isBlock = isBlock
        // As in the editor: letters as tall as the text's.
        let natural = font.pointSize / 10 * min(max(font.xHeight / font.pointSize / 0.431, 1), 1.12)
        let border = isBlock ? 0 : 2 * MathImage.border
        let size = CGSize(width: max(math.size.width - border, 1), height: max(math.size.height - border, 1))
        scale = min(natural, (width - 2) / size.width, isDisplay ? height / size.height : .infinity)
        super.init(textCell: "")
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override nonisolated func cellSize() -> NSSize {
        MainActor.assumeIsolated {
            NSSize(width: max(math.size.width - 2 * border, 0) * scale, height: max(math.size.height - 2 * border, 0) * scale)
        }
    }

    override nonisolated func cellBaselineOffset() -> NSPoint {
        MainActor.assumeIsolated { NSPoint(x: 0, y: -(math.depth - border) * scale) }
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        if isBlock {
            RenderedPaper.draw(math.image, in: cellFrame.insetBy(dx: -RenderedPaper.padding, dy: -RenderedPaper.padding))
        } else {
            Replacement.drawTinted(math.image, in: cellFrame.insetBy(dx: -border * scale, dy: -border * scale), color: .labelColor)
        }
    }
}
