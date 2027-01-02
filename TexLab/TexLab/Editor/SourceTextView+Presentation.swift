//
//  SourceTextView+Presentation.swift
//  TexLab
//

import AppKit
import CoreGraphics
import Foundation

/// Live preview in the editor: formulas are shown rendered until the insertion point
/// enters them, and environments can be collapsed. The text is never changed; only its
/// layout is, through `PresentationLayoutManager`.
extension SourceTextView {
    var presentationLayoutManager: PresentationLayoutManager? {
        layoutManager as? PresentationLayoutManager
    }

    // MARK: - Updating

    /// Recomputes what is shown rendered or collapsed. Cheap when nothing changed.
    func updatePresentation() {
        guard let manager = presentationLayoutManager, let storage = textStorage else { return }
        if !storage.editedMask.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.updatePresentation()
            }
            return
        }

        let length = storage.length
        let font = highlighter.theme.font
        let lineHeight = manager.defaultLineHeight(for: font) * (highlighter.theme.paragraphStyle.lineHeightMultiple > 0 ? highlighter.theme.paragraphStyle.lineHeightMultiple : 1)
        var replacements: [Replacement] = []
        // What is drawn is drawn in the font it's measured in here.
        manager.labelFont = font

        let availableWidth = presentationWidth
        /// The width the paragraph at `location` leaves for what is drawn in it: less than
        /// the column's in a block, a list or a quotation.
        func room(at location: Int) -> CGFloat {
            guard location < length, let style = storage.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle else { return availableWidth }
            let indents = max(style.firstLineHeadIndent, style.headIndent) + max(-style.tailIndent, 0)
            return max(availableWidth - indents - 1, 80)
        }
        let visibleFolds = outermostFolds
        for fold in visibleFolds where NSMaxRange(fold.range) <= length {
            let thumbnail = fold.imagePath.flatMap { thumbnail(for: $0) }
            let size = FoldChip.size(for: fold, thumbnail: thumbnail, font: font, lineHeight: lineHeight, availableWidth: room(at: fold.range.location))
            // Centre the chip on the text of the line.
            let textMiddle = (font.ascender + font.descender) / 2
            let descent = max(size.height / 2 - textMiddle, -font.descender)
            replacements.append(Replacement(
                range: fold.range,
                kind: .fold(fold, thumbnail: thumbnail),
                size: size,
                descent: descent,
                fillsLine: false,
                identity: "fold:\(fold.summary):\(fold.lineCount):\(size.width):\(Self.imageIdentity(thumbnail)):\(font.pointSize)"
            ))
        }

        let revealedElements = visualElementsTouchingSelection()
        revealedVisuals = revealedElements
        let foldedRanges = visibleFolds.map(\.range)
        /// Something collapsed hides everything in it, so nothing there is drawn as well.
        func isCollapsed(_ range: NSRange) -> Bool {
            foldedRanges.contains { NSIntersectionRange($0, range).length > 0 }
        }
        if configuration.stylesFormatting {
            // External TexLab specialist
            let (drawings, unfinished) = commandDrawings(font: font, room: room)
            for element in visualElements where NSMaxRange(element.range) <= length && !unfinished.contains(element.range.location) && !revealedElements.contains(element.range.location) {
                for markup in element.hidden where markup.length > 0 && !isCollapsed(markup) {
                    replacements.append(Replacement(range: markup, kind: .hidden, size: .zero, descent: 0, fillsLine: false, identity: "hidden"))
                }
                guard var label = element.label, !isCollapsed(label.range) else { continue }
                var image: NSImage?
                if case .picture(let path, _) = label.kind {
                    let found = thumbnail(for: path)
                    if configuration.showsImages, found != nil {
                        image = found
                    } else {
                        // Its name, marked when there's no such file.
                        let name = (path as NSString).lastPathComponent
                        label.text = found == nil ? String(localized: "\(name) not found") : name
                        label.kind = .chip(systemImage: found == nil ? "exclamationmark.triangle" : "photo")
                    }
                } else if case .inclusion(let path) = label.kind {
                    (label, image) = resolvedInclusion(label, path: path)
                }
                // External TexLab specialist
                if let drawing = drawings[label.range.location] {
                    image = drawing
                } else if case .value = label.kind, label.number == nil, label.range.location < length,
                   let styled = storage.attribute(.font, at: label.range.location, effectiveRange: nil) as? NSFont {
                    // As large as the command is in the source, where \Huge or a heading has it.
                    let markup = highlighter.theme.markupFont
                    let base = styled.familyName == markup.familyName ? markup.pointSize : font.pointSize
                    let traits = styled.fontDescriptor.symbolicTraits
                    label.kind = .value(scale: (Double(styled.pointSize / base) * 50).rounded() / 50, bold: traits.contains(.bold), italic: traits.contains(.italic))
                }
                // External TexLab specialist
                label = labelWhileResizing(label)
                var space = VisualSpace()
                if case .space(let made) = label.kind { space = made }
                let width = room(at: label.range.location)
                let metrics = VisualLabelRenderer.metrics(for: label, image: image, font: font, lineHeight: lineHeight, availableWidth: width)
                replacements.append(Replacement(
                    range: label.range,
                    kind: .label(label, image: image),
                    size: metrics.size,
                    descent: metrics.descent,
                    fillsLine: label.fillsLine,
                    // A gap of several centimetres reads as one without filling the screen.
                    verticalSpace: min(CGFloat(space.vertical) * font.pointSize / 10, lineHeight * 6),
                    breaksLine: space.breaksLine,
                    identity: "label:\(label.text):\(label.number.debugDescription):\(label.kind):\(Self.imageIdentity(image)):\(font.pointSize):\(width.rounded())"
                ))
            }
        }

        let revealed = mathRegionsTouchingSelection()
        revealedMath = revealed
        if configuration.showsRenderedMath {
            // Drawings and tables are typeset at 10 pt; scale them to the editor's text.
            let scale = font.pointSize / 10
            // A formula's letters are made as tall as the text's: Computer Modern is small
            // for its size, so at the same point size formulas would look too small.
            let mathScale = scale * min(max(font.xHeight / font.pointSize / 0.431, 1), 1.12)
            let headings = visualElements.compactMap { element -> (range: NSRange, scale: CGFloat)? in
                guard case .heading(let level) = element.role, let content = element.contentRange else { return nil }
                return (content, SyntaxHighlighter.headingScale(level))
            }
            for region in mathRegions where NSMaxRange(region.range) <= length && !revealed.contains(region.range.location) {
                // External TexLab specialist
                guard let (math, region) = rendered(region), !isCollapsed(region.range) else { continue }
                if region.isBlock {
                    // A drawing or table, on a piece of paper that fits the editor.
                    let width = room(at: region.range.location)
                    let fitted = RenderedPaper.fittedSize(of: math.size, scale: scale, availableWidth: width, lineHeight: lineHeight)
                    let size = CGSize(width: fitted.width + 2 * RenderedPaper.padding, height: fitted.height + 2 * RenderedPaper.padding)
                    let depth = math.size.height > 0 ? math.depth * fitted.height / math.size.height : 0
                    replacements.append(Replacement(
                        range: region.range,
                        kind: .math(math, region: region),
                        size: size,
                        descent: depth + RenderedPaper.padding,
                        fillsLine: region.standsAlone,
                        identity: "block:\(region.key):\(region.numberIsStale):\(scale):\(width.rounded())"
                    ))
                    continue
                }
                // In a heading, at the heading's size.
                let headingScale = headings.first { NSLocationInRange(region.range.location, $0.range) }?.scale ?? 1
                let border = MathImage.border
                var size = mathScale * headingScale
                // One wider than its paragraph is made smaller, so none of it is cut off.
                let natural = max(math.size.width - 2 * border, 0) * size
                // External TexLab specialist
                let equationNumber = region.standsAlone ? region.equationNumber.map { EquationNumber($0, font: font) } : nil
                let width = max(room(at: region.range.location) - (equationNumber?.room ?? 0), 40)
                if natural > width {
                    size *= width / natural
                }
                replacements.append(Replacement(
                    range: region.range,
                    kind: .math(math, region: region),
                    // Exactly to scale: rounding the size would stretch the formula.
                    size: CGSize(width: max(math.size.width - 2 * border, 0) * size, height: max(math.size.height - 2 * border, 0) * size),
                    descent: (math.depth - border) * size,
                    fillsLine: region.standsAlone,
                    bleed: border * size,
                    // Inline formulas leave the line spacing of a paragraph even.
                    margin: region.standsAlone ? (lineHeight * 0.35).rounded() : 0,
                    identity: "math:\(region.key):\(size):\(region.equationNumber.debugDescription)"
                ))
                replacements.last?.equationNumber = equationNumber
            }
        }

        // External TexLab specialist
        placeInPlaceEditors(in: &replacements, room: room)
        manager.setReplacements(replacements)
        positionInPlaceEditors()
        lineNumberRuler?.needsDisplay = true
        updateEditingPreview()
        preambleStateMayHaveChanged()
    }

    /// What an `\input` shows: the figure, drawing or table of the file it includes when
    /// there is one to show, or else a chip naming the part, like a reference's.
    private func resolvedInclusion(_ label: VisualLabel, path: String) -> (VisualLabel, NSImage?) {
        let preview = inclusionPreviews[path]
        let caption = preview?.caption ?? preview?.title ?? path
        if let preview, configuration.showsRenderedMath, let block = preview.block, let rendered = rendered(block)?.math {
            // A float is typeset with its caption, so nothing goes beneath it.
            return (VisualLabel(range: label.range, text: block.isFloat ? "" : caption, kind: .preview(systemImage: preview.systemImage, onPaper: true)), rendered.image)
        }
        if let preview, configuration.showsImages, let imagePath = preview.imagePath, let picture = thumbnail(for: imagePath) {
            return (VisualLabel(range: label.range, text: caption, kind: .preview(systemImage: preview.systemImage, onPaper: false)), picture)
        }
        let title = preview?.title ?? (path as NSString).lastPathComponent
        return (VisualLabel(range: label.range, text: title, kind: .chip(systemImage: preview?.systemImage ?? "doc.text")), nil)
    }

    /// Reveals the source of a formula when the insertion point moves into it, and expands
    /// a collapsed environment when the selection moves inside it.
    func selectionDidChangeForPresentation() {
        let selection = selectedRange()
        if folds.contains(where: { holds(selection, $0) }) {
            // Something went to text that's collapsed: Find, an issue, a heading in the
            // outline. The arrow keys and the mouse go around instead.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let selection = self.selectedRange()
                self.folds.removeAll { self.holds(selection, $0) }
                self.updatePresentation()
            }
            return
        }
        let mathChanged = configuration.showsRenderedMath && !mathRegions.isEmpty && mathRegionsTouchingSelection() != revealedMath
        let formattingChanged = configuration.stylesFormatting && !visualElements.isEmpty && visualElementsTouchingSelection() != revealedVisuals
        if mathChanged || formattingChanged {
            updatePresentation()
        } else {
            updateEditingPreview()
        }
    }

    /// Whether either end of `selection` is inside `fold`.
    private func holds(_ selection: NSRange, _ fold: FoldableRegion) -> Bool {
        contains(fold.range, strictly: selection.location) || contains(fold.range, strictly: NSMaxRange(selection))
    }

    /// The collapsed parts that show, leaving out those inside another.
    private var outermostFolds: [FoldableRegion] {
        folds.filter { fold in
            !folds.contains { $0.range.length > fold.range.length && NSEqualRanges(NSUnionRange($0.range, fold.range), $0.range) }
        }
    }

    /// `selection` with ends that fall inside something collapsed moved to its edge, so a
    /// collapsed part is passed over in one step, and selected whole, like a character.
    func selectionAroundFolds(_ selection: NSRange, from previous: NSRange) -> NSRange {
        var start = selection.location
        var end = NSMaxRange(selection)
        for fold in outermostFolds {
            let range = fold.range
            if selection.length == 0 {
                guard contains(range, strictly: start) else { continue }
                start = start > previous.location ? NSMaxRange(range) : range.location
                end = start
                break
            }
            if contains(range, strictly: start) {
                // Growing takes in all of it; shrinking leaves all of it.
                start = selection.location > previous.location && previous.length > 0 ? NSMaxRange(range) : range.location
            }
            if contains(range, strictly: end) {
                end = NSMaxRange(selection) < NSMaxRange(previous) && previous.length > 0 ? range.location : NSMaxRange(range)
            }
        }
        return NSRange(location: min(start, end), length: max(end - start, 0))
    }

    // External TexLab specialist
    /// Whether either end of `selection` is in `range` or beside it. What a selection only
    /// passes over stays as it is, so Select All doesn't turn the document into its source
    /// and dragging doesn't move the text under the pointer.
    private func isTouched(_ range: NSRange, by selection: NSRange) -> Bool {
        [selection.location, NSMaxRange(selection)].contains { $0 >= range.location && $0 <= NSMaxRange(range) }
    }

    /// Visual elements the selection touches, which show their markup for editing.
    private func visualElementsTouchingSelection() -> Set<Int> {
        let selection = selectedRange()
        var touching: Set<Int> = []
        for element in visualElements where isTouched(element.range, by: selection) {
            touching.insert(element.range.location)
        }
        return touching
    }

    /// The width text is laid out in, for sizing figures and the title block. Without line
    /// wrapping the container is unbounded, and before the first layout the view has no
    /// width, so the result is kept to a sensible, finite range.
    var presentationWidth: CGFloat {
        let padding = textContainer?.lineFragmentPadding ?? 0
        let container = textContainer?.size.width ?? 0
        let visible = visibleRect.width - 2 * textContainerInset.width
        var width = container
        if visible > 0 && (visible < width || !width.isFinite || width > 10_000) {
            width = visible
        }
        guard width.isFinite, width > 0 else { return 600 }
        return min(max(width - 2 * padding, 100), 4_000)
    }

    private func contains(_ range: NSRange, strictly location: Int) -> Bool {
        location > range.location && location < NSMaxRange(range)
    }

    /// Formulas the selection touches, including one the insertion point sits just beside,
    /// so a formula being typed stays visible as source.
    private func mathRegionsTouchingSelection() -> Set<Int> {
        let selection = selectedRange()
        var touching: Set<Int> = []
        // External TexLab specialist
        for region in mathRegions where isTouched(region.range, by: selection) {
            touching.insert(region.range.location)
        }
        return touching
    }

    /// Keeps regions and folds in step with an edit, while the text storage processes it.
    func presentationTextWillChange(editedRange: NSRange, changeInLength delta: Int) {
        lastEditLocation = NSMaxRange(editedRange)
        presentationLayoutManager?.textWillChange(editedRange: editedRange, changeInLength: delta)
        editingPreviewTextWillChange(editedRange: editedRange, changeInLength: delta)
        packagePromptTextWillChange(editedRange: editedRange, changeInLength: delta)
        // External TexLab specialist
        inPlaceTextWillChange(editedRange: editedRange, changeInLength: delta)
        let oldEnd = NSMaxRange(editedRange) - delta

        func survives(_ range: NSRange) -> Int? {
            if NSMaxRange(range) <= editedRange.location {
                return 0
            }
            if range.location >= oldEnd {
                return delta
            }
            return nil
        }
        // Display math drawn alone on its line stops being alone when that line is edited.
        let editedLines = textStorage.map { storage in
            storage.mutableString.lineRange(for: NSRange(location: min(editedRange.location, storage.length), length: min(editedRange.length, storage.length - min(editedRange.location, storage.length))))
        }
        mathRegions = mathRegions.compactMap { region in
            guard let shift = survives(region.range) else { return nil }
            let shifted = region.shifted(by: shift)
            if shifted.standsAlone, let editedLines, NSIntersectionRange(editedLines, shifted.range).length > 0 || NSMaxRange(shifted.range) == editedLines.location {
                return nil
            }
            return shifted
        }
        // External TexLab specialist
        visualElements = visualElements.compactMap { element in
            survives(element.range).map { element.shifted(by: $0) } ?? elementKeptWhileWriting(element, editedRange: editedRange, changeInLength: delta)
        }
        foldableRegions = foldableRegions.compactMap { region in survives(region.range).map { region.shifted(by: $0) } }
        folds = folds.compactMap { region in survives(region.range).map { region.shifted(by: $0) } }
    }

    // MARK: - Content

    /// Updates the formulas found in the source.
    func setMathRegions(_ regions: [MathRegion]) {
        guard regions != mathRegions else { return }
        mathRegions = regions
        updatePresentation()
    }

    /// Updates the theorems and lists the project's other files define, which decide how
    /// this one's are laid out.
    func setVisualDefinitions(_ definitions: String) {
        guard definitions != highlighter.definitions, let storage = textStorage, storage.editedMask.isEmpty, !hasMarkedText() else { return }
        highlighter.definitions = definitions
        if configuration.stylesFormatting {
            highlighter.highlightAll(storage)
            updatePresentation()
        }
    }

    /// Updates the visual elements found in the source, after its formulas.
    func setVisualElements(_ elements: [VisualElement]) {
        // External TexLab specialist
        defer { editingPreviewSourceWasAnalysed() }
        guard elements != visualElements else { return }
        visualElements = elements
        updatePresentation()
    }

    /// Updates the rendered formulas available to draw.
    func setRenderedMath(_ images: [String: MathImage]) {
        renderedMath = images
        updatePresentation()
    }

    /// Updates which formulas, drawings and tables TeX couldn't typeset, which the editing
    /// preview marks.
    func setFailedRenderKeys(_ keys: Set<String>) {
        guard keys != failedRenderKeys else { return }
        failedRenderKeys = keys
        updateEditingPreview()
    }

    /// Updates what each `\input` shows.
    func setInclusionPreviews(_ previews: [String: InclusionPreview]) {
        guard previews != inclusionPreviews else { return }
        inclusionPreviews = previews
        updatePresentation()
    }

    func setFoldableRegions(_ regions: [FoldableRegion]) {
        foldableRegions = regions
        // What is collapsed follows the text: a section that grew hides its new text too,
        // and one that is gone, or is no longer what it was, opens.
        let selection = selectedRange()
        let current = folds.compactMap { fold in
            regions.first { $0.isSamePart(as: fold) }.flatMap { region in
                // Unless that would hide what is being typed.
                holds(selection, region) || (region.range.length != fold.range.length && selection.location == NSMaxRange(region.range)) ? nil : region
            }
        }
        if current != folds {
            folds = current
            updatePresentation()
        }
        preambleStateMayHaveChanged()
        lineNumberRuler?.needsDisplay = true
    }

    /// Looks again for figures that were missing and reloads those changed since they were
    /// drawn, such as a plot regenerated by a script.
    func forgetThumbnails() {
        var changed = !missingThumbnails.isEmpty
        missingThumbnails = []
        for (path, date) in thumbnailDates {
            let current = resolveImageURL?(path).flatMap { url in
                (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            }
            if current != date {
                thumbnails[path] = nil
                thumbnailDates[path] = nil
                changed = true
            }
        }
        if changed {
            updatePresentation()
        }
    }

    func thumbnail(for path: String) -> NSImage? {
        if let cached = thumbnails[path] {
            return cached
        }
        guard !missingThumbnails.contains(path), let url = resolveImageURL?(path), let image = NSImage(contentsOf: url) else {
            missingThumbnails.insert(path)
            return nil
        }
        thumbnails[path] = image
        thumbnailDates[path] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return image
    }

    /// Tells replacements drawing different images apart, so a reloaded figure is redrawn.
    private static func imageIdentity(_ image: NSImage?) -> String {
        // External TexLab specialist
        if let drawing = image as? VisualRunDrawing { return drawing.identity }
        return image.map { String(ObjectIdentifier($0).hashValue) } ?? "none"
    }

    /// Fits what spans the text's width, such as the preamble's bar, to a new width.
    func presentationWidthMayHaveChanged() {
        let width = presentationWidth
        guard abs(width - lastPresentationWidth) > 1 else { return }
        lastPresentationWidth = width
        DispatchQueue.main.async { [weak self] in
            self?.updatePresentation()
        }
    }

    // MARK: - Pointer

    /// Shows the text pointer over the text, and the arrow over something collapsed, which
    /// is clicked like a button.
    func updatePointer(with event: NSEvent) {
        // External TexLab specialist
        updatePictureHandle(with: event)
        // Not where something else is on top: the package prompt, or the preview's divider.
        guard let content = window?.contentView,
              content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) === self else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let replacement = presentationLayoutManager?.replacement(at: point), case .fold = replacement.kind {
            NSCursor.arrow.set()
        } else {
            NSCursor.iBeam.set()
        }
        // External TexLab specialist
        if inPlace.isIdle {
            referenceHover.pointerMoved()
        } else {
            referenceHover.close()
        }
    }

    // MARK: - Folding

    /// The innermost foldable environment containing `location`.
    func foldableRegion(containing location: Int) -> FoldableRegion? {
        foldableRegions
            .filter { NSLocationInRange(location, $0.range) || location == NSMaxRange($0.range) }
            .min { $0.range.length < $1.range.length }
    }

    func fold(_ region: FoldableRegion) {
        guard !isFolded(region) else { return }
        // What is collapsed inside it stays so, for when it's expanded again.
        folds.append(region)
        folds.sort { $0.range.location < $1.range.location }
        let selection = selectedRange()
        if contains(region.range, strictly: selection.location) || contains(region.range, strictly: NSMaxRange(selection)) {
            // Without folds in force, or moving the selection would expand it.
            let all = folds
            folds = []
            setSelectedRange(NSRange(location: region.range.location, length: 0))
            folds = all
        }
        updatePresentation()
    }

    func unfold(_ region: FoldableRegion) {
        folds.removeAll { NSEqualRanges($0.range, region.range) }
        updatePresentation()
    }

    func isFolded(_ region: FoldableRegion) -> Bool {
        folds.contains { NSEqualRanges($0.range, region.range) }
    }

    func toggleFold(_ region: FoldableRegion) {
        if isFolded(region) {
            unfold(region)
        } else {
            fold(region)
        }
    }

    /// Folds the environment containing the insertion point.
    func foldAtSelection() {
        guard let region = foldableRegion(containing: selectedRange().location) else {
            NSSound.beep()
            return
        }
        fold(region)
    }

    /// Unfolds the fold at or around the insertion point.
    func unfoldAtSelection() {
        let location = selectedRange().location
        guard let fold = outermostFolds.first(where: { NSLocationInRange(location, $0.range) || location == NSMaxRange($0.range) }) else {
            NSSound.beep()
            return
        }
        unfold(fold)
    }

    /// Collapses every figure and table.
    func foldFloats() {
        for region in foldableRegions where region.isFloat {
            fold(region)
        }
    }

    /// Collapses the preamble, leaving the document body in view.
    func foldPreamble(beepsIfMissing: Bool = true) {
        guard let preamble = foldableRegions.first(where: { $0.kind == .preamble }) else {
            if beepsIfMissing {
                NSSound.beep()
            }
            return
        }
        fold(preamble)
    }

    /// Collapses every section's body, leaving the headings as an outline.
    func foldSections() {
        let sections = foldableRegions.filter(\.isSection)
        guard !sections.isEmpty else {
            NSSound.beep()
            return
        }
        for region in sections {
            fold(region)
        }
    }

    /// Whether the preamble is shown or collapsed; nil when the file has none.
    private var currentPreambleState: PreambleState? {
        guard foldableRegions.contains(where: { $0.kind == .preamble }) else { return nil }
        return folds.contains { $0.kind == .preamble } ? .collapsed : .shown
    }

    /// Tells the window when its preamble button should say something else.
    func preambleStateMayHaveChanged() {
        let state = currentPreambleState
        guard state != lastPreambleState else { return }
        lastPreambleState = state
        // Not in the middle of a view update, which this can be called from.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.preambleStateDidChange?(self.lastPreambleState)
        }
    }

    /// Shows a collapsed preamble at the top of the editor, or collapses it.
    func togglePreamble() {
        if currentPreambleState == .collapsed {
            unfoldPreamble()
            scrollRangeToVisible(NSRange(location: 0, length: 0))
        } else {
            foldPreamble()
        }
    }

    /// Expands the preamble if it's collapsed.
    func unfoldPreamble() {
        guard let preamble = folds.first(where: { $0.kind == .preamble }) else { return }
        unfold(preamble)
    }

    func unfoldAll() {
        guard !folds.isEmpty else { return }
        folds.removeAll()
        updatePresentation()
    }
}
