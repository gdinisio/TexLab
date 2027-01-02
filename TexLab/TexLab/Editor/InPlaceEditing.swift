//
//  InPlaceEditing.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import CoreGraphics
import Foundation

/// What is being changed right where it's drawn in the Visual editor: a table in its grid, or
/// a picture by its handle.
final class InPlaceEditing {
    /// The grid in the place of a table.
    var table: TableEditorView?
    /// The handle at the corner of the picture under the pointer.
    var pictureHandle: PictureHandleView?
    /// The picture being resized, drawn at the width it would get.
    var resizing: (picture: NSRange, width: VisualLength)?
    /// The table or picture command being written to, whose surroundings stay as they are.
    var writing: NSRange?
    /// While the mouse is held, text stays where it is.
    var isTrackingMouse = false

    /// Whether nothing is being edited in place, so what a reference stands for may pop up.
    var isIdle: Bool { table?.isClosing ?? true && resizing == nil }
}

extension SourceTextView {
    // MARK: - Hooks

    /// Puts the grid in the place of its table among what is drawn, and takes out what would be
    /// drawn over it or over a picture being resized, such as the whole figure.
    func placeInPlaceEditors(in replacements: inout [Replacement], room: (Int) -> CGFloat) {
        if let resizing = inPlace.resizing {
            replacements.removeAll { replacement in
                guard case .math(_, let region) = replacement.kind else { return false }
                return region.isBlock && region.range.contains(resizing.picture)
            }
        }
        guard let grid = inPlace.table, let storage = textStorage else { return }
        let range = grid.range
        let isCollapsed = replacements.contains { replacement in
            guard case .fold = replacement.kind else { return false }
            return NSIntersectionRange(replacement.range, range).length > 0
        }
        guard configuration.showsRenderedMath, !isCollapsed, !grid.isBroken, NSMaxRange(range) <= storage.length,
              grid.update(from: storage.mutableString.substring(with: range)) else {
            closeTableEditorSoon()
            return
        }
        if grid.isClosing, isTableDrawn(range) || selectedRange().touches(range) {
            closeTableEditorSoon()
        }
        let size = grid.fit(to: room(range.location), font: highlighter.theme.font)
        replacements.removeAll { NSIntersectionRange($0.range, range).length > 0 }
        replacements.append(Replacement(
            range: range,
            kind: .label(VisualLabel(range: range, text: "", kind: .space(VisualSpace())), image: nil),
            size: size,
            descent: size.height - highlighter.theme.font.ascender - TableEditorView.cellPadding.height,
            fillsLine: grid.standsAlone,
            identity: "\(Replacement.tableEditorIdentity)\(size.width)x\(size.height)"
        ))
    }

    /// Puts the grid and the handle where the text now has their place.
    func positionInPlaceEditors() {
        guard let manager = presentationLayoutManager else { return }
        if let grid = inPlace.table, let replacement = manager.replacement(containing: grid.range.location), replacement.isTableEditor {
            let rect = manager.drawingRect(of: replacement, at: textContainerOrigin)
            if grid.frame != rect { grid.frame = rect }
        }
        positionPictureHandle()
    }

    /// Keeps what is edited in place in step with an edit, while the text storage processes it.
    func inPlaceTextWillChange(editedRange: NSRange, changeInLength delta: Int) {
        inPlace.table?.textWillChange(editedRange: editedRange, changeInLength: delta)
        if inPlace.writing == nil {
            inPlace.resizing = nil
            inPlace.pictureHandle?.hide()
        }
    }

    /// What surrounds a table or picture being written to, such as the `center` it's in, stays
    /// as it is, rather than showing its markup until the text is next analysed.
    func elementKeptWhileWriting(_ element: VisualElement, editedRange: NSRange, changeInLength delta: Int) -> VisualElement? {
        guard let writing = inPlace.writing, element.range.contains(writing),
              editedRange.location >= writing.location, NSMaxRange(editedRange) - delta <= NSMaxRange(writing) else { return nil }
        func adjusted(_ range: NSRange) -> NSRange { range.adjusted(editedRange: editedRange, changeInLength: delta) }
        var copy = element
        copy.range = adjusted(element.range)
        copy.contentRange = element.contentRange.map(adjusted)
        copy.hidden = element.hidden.map(adjusted)
        if let label = element.label {
            copy.label?.range = adjusted(label.range)
        }
        return copy
    }

    /// Clicking in the text, or going there, is the end of editing a table.
    func finishTableEditingIfLeft() {
        guard let grid = inPlace.table, !grid.isClosing, !inPlace.isTrackingMouse, window?.firstResponder === self else { return }
        grid.finish(.keepingSelection)
    }

    // MARK: - Writing

    /// Changes the text of a table or picture command from `old` to `new`, touching only what
    /// differs, and leaves the insertion point with the text it's in. Undo is up to the caller.
    @discardableResult
    func writeInPlace(at location: Int, from old: String, to new: String) -> Bool {
        guard let storage = textStorage else { return false }
        let before = old as NSString
        let after = new as NSString
        let whole = NSRange(location: location, length: before.length)
        guard NSMaxRange(whole) <= storage.length, storage.mutableString.substring(with: whole) == old else { return false }
        var prefix = 0
        let limit = min(before.length, after.length)
        while prefix < limit, before.character(at: prefix) == after.character(at: prefix) { prefix += 1 }
        // Not between the halves of an emoji.
        if prefix > 0, UTF16.isLeadSurrogate(before.character(at: prefix - 1)) { prefix -= 1 }
        var suffix = 0
        while suffix < limit - prefix, before.character(at: before.length - 1 - suffix) == after.character(at: after.length - 1 - suffix) { suffix += 1 }
        if suffix > 0, UTF16.isTrailSurrogate(before.character(at: before.length - suffix)) { suffix -= 1 }
        let changed = NSRange(location: location + prefix, length: before.length - prefix - suffix)
        let text = after.substring(with: NSRange(location: prefix, length: after.length - prefix - suffix))
        guard changed.length > 0 || !text.isEmpty else { return true }

        let length = (text as NSString).length
        let selection = selectedRange().adjusted(editedRange: NSRange(location: changed.location, length: length), changeInLength: length - changed.length)
        breakUndoCoalescing()
        guard shouldChangeText(in: changed, replacementString: text) else { return false }
        inPlace.writing = whole
        storage.replaceCharacters(in: changed, with: text)
        inPlace.writing = nil
        didChangeText()
        if selectedRange() != selection {
            setSelectedRange(selection)
        }
        return true
    }

    /// Runs `change`, keeping the insertion point's line where it is on screen if the text
    /// above it grows or shrinks.
    func keepingSelectionInPlace(_ change: () -> Void) {
        guard let manager = layoutManager, let storage = textStorage, let scrollView = enclosingScrollView else { return change() }
        func caretY() -> CGFloat? {
            let caret = selectedRange().location
            guard caret < storage.length, storage.editedMask.isEmpty else { return nil }
            return manager.lineFragmentRect(forGlyphAt: manager.glyphIndexForCharacter(at: caret), effectiveRange: nil).minY + textContainerOrigin.y
        }
        let before = caretY().flatMap { $0 >= visibleRect.minY && $0 <= visibleRect.maxY ? $0 : nil }
        change()
        guard let before, let after = caretY(), abs(after - before) > 0.5 else { return }
        let clip = scrollView.contentView
        let target = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: after - before))
        clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: target.origin.y))
        scrollView.reflectScrolledClipView(clip)
    }
}

extension Replacement {
    fileprivate static let tableEditorIdentity = "table-editor:"

    /// The room for a table's grid, which stays while the table's source changes under it.
    var isTableEditor: Bool { identity.hasPrefix(Self.tableEditorIdentity) }

    func adjusted(editedRange: NSRange, changeInLength delta: Int) -> Replacement {
        Replacement(range: range.adjusted(editedRange: editedRange, changeInLength: delta), kind: kind, size: size, descent: descent, fillsLine: fillsLine, bleed: bleed, margin: margin, verticalSpace: verticalSpace, breaksLine: breaksLine, identity: identity)
    }
}

extension PresentationLayoutManager {
    /// Where `replacement` is drawn: the same place `drawGlyphs` finds, without waiting for it
    /// to be drawn.
    func drawingRect(of replacement: Replacement, at origin: NSPoint) -> NSRect {
        guard let container = textContainers.first else { return .zero }
        let glyph = glyphIndexForCharacter(at: replacement.range.location)
        let fragment = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let position = location(forGlyphAt: glyph)
        var x = fragment.minX + position.x
        if replacement.fillsLine {
            let padding = container.lineFragmentPadding
            var usable = container.size.width
            if let textView = container.textView {
                usable = min(usable, textView.visibleRect.width - 2 * textView.textContainerInset.width)
            }
            let style = textStorage?.attribute(.paragraphStyle, at: replacement.range.location, effectiveRange: nil) as? NSParagraphStyle
            let leading = style?.firstLineHeadIndent ?? 0
            usable -= 2 * padding + leading + max(-(style?.tailIndent ?? 0), 0)
            x = max(fragment.minX + padding + leading + (usable - replacement.size.width) / 2, x)
        }
        let scale = max(container.textView?.window?.backingScaleFactor ?? 2, 1)
        return NSRect(
            x: ((origin.x + x) * scale).rounded() / scale,
            y: ((origin.y + fragment.minY + position.y) * scale).rounded() / scale - (replacement.size.height - replacement.descent),
            width: replacement.size.width,
            height: replacement.size.height
        )
    }
}

nonisolated extension NSRange {
    func contains(_ other: NSRange) -> Bool {
        other.location >= location && NSMaxRange(other) <= NSMaxRange(self)
    }

    /// Whether either end of this range is in `other` or beside it.
    func touches(_ other: NSRange) -> Bool {
        [location, NSMaxRange(self)].contains { $0 >= other.location && $0 <= NSMaxRange(other) }
    }
}
