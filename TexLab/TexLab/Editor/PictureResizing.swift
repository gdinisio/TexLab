//
//  PictureResizing.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import CoreGraphics
import Foundation

/// An `\includegraphics` whose width can be changed: in the unit it's in, or as a fraction of
/// `\linewidth` if it has none or a `scale`. A `height` goes, since the two together would
/// stretch the picture; `angle`, `trim` and every other option stay.
nonisolated struct PictureCommand {
    let source: String
    /// `\linewidth`, `cm`: what the width is counted in.
    let unit: String
    /// The width as written, if it is.
    let width: VisualLength?
    /// What `scale=` says.
    let scale: Double?
    /// Between the `[` and `]`.
    private let options: NSRange?
    /// Where a `[` would go.
    private let nameEnd: Int

    private static let pattern = try! NSRegularExpression(pattern: #"^\\includegraphics\*?\s*(?:\[([^\]]*)\])?\s*\{[^{}]+\}$"#)
    private static let value = try! NSRegularExpression(
        pattern: #"^(\s*width\s*=\s*)(\d*\.?\d*)\s*(\\linewidth|\\textwidth|\\columnwidth|\\hsize|cm|mm|in|pt|bp|pc|em)\s*$"#
    )

    /// The size of each step and of one unit in points, for lengths.
    private static let units: [String: (step: Double, points: Double)] = [
        "cm": (0.1, 28.45), "mm": (1, 2.845), "in": (0.05, 72.27), "pt": (1, 1), "bp": (1, 1.00375), "pc": (0.25, 12), "em": (0.25, 10),
    ]

    /// Nil when its width is set in a way this can't keep, such as by a macro.
    init?(_ source: String) {
        let string = source as NSString
        guard let match = Self.pattern.firstMatch(in: source, range: NSRange(location: 0, length: string.length)) else { return nil }
        self.source = source
        var end = ("\\includegraphics" as NSString).length
        if string.character(at: end) == Char.star { end += 1 }
        nameEnd = end
        var unit = "\\linewidth"
        var width: VisualLength?
        var scale: Double?
        if match.range(at: 1).location != NSNotFound {
            options = match.range(at: 1)
            let text = string.substring(with: match.range(at: 1))
            guard !text.contains("%"), !text.contains("{") else { return nil }
            for option in text.components(separatedBy: ",") {
                let key = Self.key(of: option)
                guard !key.hasPrefix("\\") else { return nil }
                if key == "width" {
                    let option = option as NSString
                    guard let match = Self.value.firstMatch(in: option as String, range: NSRange(location: 0, length: option.length)),
                          let length = VisualLength(option.substring(from: NSMaxRange(match.range(at: 1)))) else { return nil }
                    unit = option.substring(with: match.range(at: 3))
                    width = length
                } else if key == "scale" {
                    guard let value = Double(option.components(separatedBy: "=").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") else { return nil }
                    scale = value
                }
            }
        } else {
            options = nil
        }
        self.unit = unit
        self.width = width
        self.scale = scale
    }

    private static func key(of option: String) -> String {
        (option.components(separatedBy: "=").first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The width nearest to `width` of the `available` points, at `scale` points on screen for
    /// each in print: to a hundredth of the line, settling on quarters and thirds.
    func length(for width: CGFloat, available: CGFloat, scale: CGFloat) -> String {
        var value: Double
        if let (step, points) = Self.units[unit] {
            let size = points * Double(scale)
            let largest = (Double(available) / size / step).rounded(.down) * step
            let smallest = max((14 / points / step).rounded(.up) * step, step)
            value = min(max((Double(width) / size / step).rounded() * step, smallest), max(largest, smallest))
        } else {
            value = min(max((Double(width / max(available, 1)) * 100).rounded() / 100, 0.05), 1)
            if let stop = [0.25, 0.33, 0.5, 0.67, 0.75, 1].first(where: { abs($0 - value) < 0.015 }) { value = stop }
            if value == 1 { return unit }
        }
        var number = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
        while number.hasSuffix("0") { number.removeLast() }
        if number.hasSuffix(".") { number.removeLast() }
        return number + unit
    }

    /// The command with its width set to `length`.
    func settingWidth(_ length: String) -> String {
        let string = source as NSString
        guard let options else {
            return string.replacingCharacters(in: NSRange(location: nameEnd, length: 0), with: "[width=\(length)]")
        }
        var list = string.substring(with: options).components(separatedBy: ",")
        if let index = list.firstIndex(where: { Self.key(of: $0) == "width" }) {
            let option = list[index] as NSString
            if let match = Self.value.firstMatch(in: option as String, range: NSRange(location: 0, length: option.length)) {
                let old = NSRange(location: match.range(at: 2).location, length: NSMaxRange(match.range(at: 3)) - match.range(at: 2).location)
                list[index] = option.replacingCharacters(in: old, with: length)
            }
            list.removeAll { Self.key(of: $0) == "scale" }
        } else if let index = list.firstIndex(where: { Self.key(of: $0) == "scale" }) {
            let blank = list[index].prefix { $0.isWhitespace }
            list[index] = blank + "width=\(length)"
        } else if list.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            list = ["width=\(length)"]
        } else {
            // First, so that an angle turns the picture at this width.
            list.insert("width=\(length)", at: 0)
            if !list[1].hasPrefix(" ") { list[1] = " " + list[1] }
        }
        list.removeAll { ["height", "totalheight"].contains(Self.key(of: $0)) }
        return string.replacingCharacters(in: options, with: list.joined(separator: ","))
    }
}

/// The dot at the corner of the picture under the pointer, dragged to resize it.
final class PictureHandleView: NSView {
    struct Target {
        var command: PictureCommand
        /// Where the command is in the text.
        var range: NSRange
        /// The figure it's drawn as a part of.
        var float: NSRange?
        /// Where the picture is in the text view.
        var rect: NSRect
        /// Its width on the page in the editor, and the width of the line there.
        var width: CGFloat
        var available: CGFloat
        /// Whether it grows on both sides.
        var isCentred: Bool
    }

    static let size: CGFloat = 20
    fileprivate(set) var target: Target?
    private weak var textView: SourceTextView?
    private let badge = PictureWidthBadge()
    private var pressed: NSEvent?
    private var length: String?

    var isDragging: Bool { length != nil }

    init(textView: SourceTextView) {
        self.textView = textView
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        isHidden = true
        toolTip = String(localized: "Drag to resize the picture")
        setAccessibilityElement(true)
        setAccessibilityRole(.handle)
        setAccessibilityLabel(String(localized: "Resize picture"))
        badge.isHidden = true
        textView.addSubview(badge)
    }

    required init?(coder: NSCoder) {
        return nil
    }

    func hide() {
        guard !isHidden || target != nil else { return }
        isHidden = true
        badge.isHidden = true
        target = nil
        pressed = nil
        length = nil
    }

    func show(_ target: Target) {
        self.target = target
        place(at: target.rect)
        isHidden = false
    }

    fileprivate func place(at rect: NSRect) {
        setFrameOrigin(NSPoint(x: (rect.maxX - Self.size * 0.7).rounded(), y: (rect.maxY - Self.size * 0.7).rounded()))
        guard let length else { return }
        badge.show(length.replacingOccurrences(of: "\\", with: " \\"))
        badge.setFrameOrigin(NSPoint(x: (rect.midX - badge.frame.width / 2).rounded(), y: (rect.maxY - badge.frame.height - 8).rounded()))
        badge.isHidden = false
    }

    override func draw(_ dirtyRect: NSRect) {
        let dot = NSBezierPath(ovalIn: bounds.insetBy(dx: 4.5, dy: 4.5))
        NSColor.controlAccentColor.setFill()
        dot.fill()
        NSColor.white.setStroke()
        dot.lineWidth = 1.5
        dot.stroke()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .frameResize(position: .bottomRight, directions: .all))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func mouseDown(with event: NSEvent) {
        pressed = event
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed, let target, let textView else { return }
        let moved = event.locationInWindow.x - pressed.locationInWindow.x
        guard isDragging || abs(moved) > 2 else { return }
        let width = max(target.width + moved * (target.isCentred ? 2 : 1), 1)
        let new = target.command.length(for: width, available: target.available, scale: textView.highlighter.theme.font.pointSize / 10)
        guard new != length, let shown = VisualLength(new) else { return }
        length = new
        textView.inPlace.resizing = (target.range, shown)
        textView.updatePresentation()
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed, let target, let textView else { return hide() }
        let length = length
        hide()
        guard let length else {
            // Only clicked: as anywhere else on the picture.
            textView.mouseDown(with: pressed)
            return
        }
        textView.finishResizing(target, to: length)
    }
}

/// The width a picture is getting, shown on it while it's dragged.
private final class PictureWidthBadge: NSView {
    private var text = NSAttributedString()

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ string: String) {
        text = NSAttributedString(string: string, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white,
        ])
        let size = text.size()
        setFrameSize(NSSize(width: ceil(size.width) + 16, height: ceil(size.height) + 6))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
        text.draw(at: NSPoint(x: 8, y: 3))
    }
}

// MARK: - The editor

extension SourceTextView {
    /// Shows the handle on the picture under the pointer, if it can be resized.
    func updatePictureHandle(with event: NSEvent) {
        guard inPlace.pictureHandle?.isDragging != true else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let handle = inPlace.pictureHandle, !handle.isHidden, handle.frame.contains(point) { return }
        let hit = window?.contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) }
        guard hit === self, event.type != .mouseExited, let replacement = drawing(at: point), let target = resizablePicture(replacement) else {
            inPlace.pictureHandle?.hide()
            return
        }
        if inPlace.pictureHandle == nil {
            let handle = PictureHandleView(textView: self)
            addSubview(handle)
            inPlace.pictureHandle = handle
        }
        inPlace.pictureHandle?.show(target)
    }

    /// What is drawn at `point`, going by the layout.
    private func drawing(at point: NSPoint) -> Replacement? {
        guard let manager = presentationLayoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        if let drawn = manager.replacement(at: point) { return drawn }
        let origin = textContainerOrigin
        let glyph = manager.glyphIndex(for: NSPoint(x: point.x - origin.x, y: point.y - origin.y), in: container)
        guard let found = manager.replacement(containing: manager.characterIndexForGlyph(at: glyph)), !found.isHidden,
              manager.drawingRect(of: found, at: origin).contains(point) else { return nil }
        return found
    }

    /// Keeps the handle at its picture's corner, or takes it away when the picture isn't drawn.
    func positionPictureHandle() {
        guard let handle = inPlace.pictureHandle, let target = handle.target, let manager = presentationLayoutManager else { return }
        guard let replacement = manager.replacement(containing: target.range.location), let now = resizablePicture(replacement), now.range == target.range else {
            handle.hide()
            return
        }
        if handle.isDragging {
            handle.place(at: now.rect)
        } else {
            handle.show(now)
        }
    }

    /// The picture `replacement` shows: an `\includegraphics`, or the only one in a figure that
    /// is typeset whole.
    private func resizablePicture(_ replacement: Replacement) -> PictureHandleView.Target? {
        guard let manager = presentationLayoutManager, let storage = textStorage else { return nil }
        let string = storage.mutableString
        let drawn = manager.drawingRect(of: replacement, at: textContainerOrigin)
        switch replacement.kind {
        case .label(let label, let image?):
            guard case .picture = label.kind, NSMaxRange(label.range) <= string.length,
                  !isInResizedBox(label.range, in: string),
                  let command = PictureCommand(string.substring(with: label.range)) else { return nil }
            _ = image
            return PictureHandleView.Target(
                command: command, range: label.range, rect: drawn.insetBy(dx: 0, dy: 4),
                width: drawn.width, available: lineWidth(at: label.range.location), isCentred: replacement.fillsLine || isCentred(label.range.location)
            )
        case .math(let math, let region) where region.isFloat:
            return pictureInFloat(region, math: math, drawn: drawn)
        default:
            return nil
        }
    }

    private static let complications = ["\\begin{minipage}", "\\begin{subfigure}", "\\subfloat", "\\subfigure", "\\subcaptionbox", "\\begin{tabular", "\\begin{tikzpicture}", "\\begin{wrapfigure}", "\\input"]

    /// Where the picture of a typeset figure is: its width follows from the source, and it is at
    /// the top, or at the bottom below a caption. Nil if the figure holds anything else.
    private func pictureInFloat(_ region: MathRegion, math: MathImage, drawn: NSRect) -> PictureHandleView.Target? {
        guard let string = textStorage?.mutableString, NSMaxRange(region.range) <= string.length else { return nil }
        let pictures = visualElements.compactMap { element -> (range: NSRange, path: String)? in
            guard region.range.contains(element.range), let label = element.label, case .picture(let path, _) = label.kind else { return nil }
            return (label.range, path)
        }
        let body = string.substring(with: region.contentRange)
        guard pictures.count == 1, !Self.complications.contains(where: body.contains), !isInResizedBox(pictures[0].range, in: string),
              let command = PictureCommand(string.substring(with: pictures[0].range)),
              let image = thumbnail(for: pictures[0].path), image.size.width > 0, math.size.width > 0 else { return nil }
        let artwork = drawn.insetBy(dx: RenderedPaper.padding, dy: RenderedPaper.padding)
        let scale = artwork.width / math.size.width
        let line = (math.size.width - 2 * MathImage.border) * scale
        let screen = highlighter.theme.font.pointSize / 10
        let available = lineWidth(at: region.range.location)
        func width(line: CGFloat, scale: CGFloat) -> CGFloat {
            let wanted = command.width.map { CGFloat($0.fraction) * line + CGFloat($0.points) * scale } ?? image.size.width * CGFloat(command.scale ?? 1) * scale
            return min(wanted, line)
        }
        let isCentred = body.contains("\\centering") || body.contains("\\begin{center}")
        let size = CGSize(width: width(line: line, scale: scale), height: min(width(line: line, scale: scale) * image.size.height / image.size.width, artwork.height))
        let caption = string.range(of: "\\caption", range: region.contentRange).location
        let isBelow = caption != NSNotFound && caption < pictures[0].range.location
        let rect = NSRect(
            x: isCentred ? artwork.midX - size.width / 2 : artwork.minX,
            y: isBelow ? artwork.maxY - size.height : artwork.minY,
            width: size.width, height: size.height
        )
        return PictureHandleView.Target(command: command, range: pictures[0].range, float: region.range, rect: rect, width: width(line: available, scale: screen), available: available, isCentred: isCentred)
    }

    /// The width the paragraph at `location` leaves for a picture, as it's drawn in.
    private func lineWidth(at location: Int) -> CGFloat {
        guard let storage = textStorage, location < storage.length,
              let style = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle else { return presentationWidth }
        return max(presentationWidth - max(style.firstLineHeadIndent, style.headIndent) - max(-style.tailIndent, 0) - 1, 80)
    }

    private func isCentred(_ location: Int) -> Bool {
        (textStorage?.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)?.alignment == .center
    }

    /// Whether the picture is the argument of `\resizebox` or the like, which sets its size.
    private func isInResizedBox(_ range: NSRange, in string: NSString) -> Bool {
        let start = max(range.location - 80, 0)
        let before = string.substring(with: NSRange(location: start, length: range.location - start))
        return before.range(of: #"\\(resizebox\*?\s*\{[^{}]*\}\s*\{[^{}]*\}|scalebox\s*\{[^{}]*\}|rotatebox\s*(\[[^\]]*\])?\s*\{[^{}]*\})\s*\{[^{}]*$"#, options: .regularExpression) != nil
    }

    /// The label of a picture being resized, at the width it's being given.
    func labelWhileResizing(_ label: VisualLabel) -> VisualLabel {
        guard let resizing = inPlace.resizing, resizing.picture == label.range, case .picture(let path, _) = label.kind else { return label }
        var copy = label
        copy.kind = .picture(path: path, width: resizing.width)
        return copy
    }

    /// Writes the width a picture was dragged to, as one undoable edit.
    fileprivate func finishResizing(_ target: PictureHandleView.Target, to length: String) {
        let old = target.command.source
        let new = target.command.settingWidth(length)
        inPlace.resizing = nil
        guard new != old, writeInPlace(at: target.range.location, from: old, to: new) else {
            updatePresentation()
            return
        }
        undoManager?.setActionName(String(localized: "Resize Picture"))
        // Shown at its new width straight away, before the text is next analysed.
        if let width = VisualLength(length), let index = visualElements.firstIndex(where: { $0.label?.range.location == target.range.location }),
           case .picture(let path, _)? = visualElements[index].label?.kind {
            visualElements[index].label?.kind = .picture(path: path, width: width)
        }
        updatePresentation()
    }
}
