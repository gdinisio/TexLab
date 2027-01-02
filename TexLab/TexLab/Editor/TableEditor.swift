//
//  TableEditor.swift
//  TexLab
//
//  External TexLab specialist
//

import AppKit
import CoreGraphics
import Foundation

/// A table's cells as text fields, in the place the typeset table had in the Visual editor.
///
/// Each cell holds its LaTeX. What is typed goes to the source as it's typed — only that cell
/// of it — so saving, typesetting and the PDF are never behind, and one undo takes back a
/// cell. Something not yet complete, such as `\textbf{`, waits until it is. The grid always
/// shows what is in the source: after every change, its own or an undo, it reads it again.
final class TableEditorView: NSView, NSTextFieldDelegate, NSMenuItemValidation {
    enum Ending {
        /// The insertion point goes after the table.
        case outside
        /// It is somewhere else already.
        case keepingSelection
        /// Shows the table's source, at the cell that was being edited.
        case source
    }

    /// The most cells edited in a grid; a table with more opens as source.
    static let largestTable = 1000
    static let cellPadding = CGSize(width: 6, height: 4)
    private static let stripWidth: CGFloat = 18
    private static let barHeight: CGFloat = 22

    private weak var textView: SourceTextView?
    /// Where the table is, kept in step with edits.
    private(set) var range: NSRange
    /// The float the table is in, or the table itself: what is drawn in its place afterwards.
    private var outer: NSRange
    private(set) var table: TableSource
    /// Whether nothing else is on its lines.
    let standsAlone: Bool
    /// The source is no longer a table this can show.
    private(set) var isBroken = false
    /// Editing has ended, and the grid stays only until the table is typeset.
    private(set) var isClosing = false

    private var fields: [[TableCellField]] = []
    private var current = (row: 0, column: 0)
    /// The change being typed, which one undo takes back.
    private var step: TableStep?
    private var isWriting = false
    private var isTyping = false
    private var isRebuilding = false
    private var observer: NSObjectProtocol?

    private var columnWidths: [CGFloat] = []
    private var rowHeights: [CGFloat] = []
    private var gridX: CGFloat = 0
    private var fitted: (source: String, width: CGFloat, font: NSFont, size: CGSize)?
    private var textWidths: [String: CGFloat] = [:]

    fileprivate let cellEditor = TableCellEditor(frame: .zero)
    private let addRow = NSButton()
    private let addColumn = NSButton()
    /// The controls below the grid, from the leading edge.
    private var bar: [NSControl] = []
    private let rowMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let columnMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private let alignment = NSSegmentedControl()

    init(textView: SourceTextView, range: NSRange, outer: NSRange, table: TableSource, standsAlone: Bool) {
        self.textView = textView
        self.range = range
        self.outer = outer
        self.table = table
        self.standsAlone = standsAlone
        super.init(frame: .zero)
        cellEditor.owner = textView
        makeControls()
        rebuild()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(String(localized: "Table"))
        observer = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: textView, queue: .main) { [weak textView] _ in
            // Once the text is laid out at its new width.
            DispatchQueue.main.async { textView?.positionInPlaceEditors() }
        }
    }

    required init?(coder: NSCoder) {
        return nil
    }

    func stopObserving() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
    }

    override var isFlipped: Bool { true }

    // MARK: - Controls

    private func makeControls() {
        func symbol(_ name: String, _ description: String) -> NSImage? {
            NSImage(systemSymbolName: name, accessibilityDescription: description)
        }
        func style(_ button: NSButton, help: String) {
            button.controlSize = .small
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.bezelStyle = .accessoryBar
            button.showsBorderOnlyWhileMouseInside = true
            button.contentTintColor = .secondaryLabelColor
            button.refusesFirstResponder = true
            button.toolTip = help
            button.setAccessibilityLabel(help)
        }
        for (button, action, help) in [
            (addRow, #selector(appendRow), String(localized: "Add a row at the end")),
            (addColumn, #selector(appendColumn), String(localized: "Add a column at the end")),
        ] {
            button.image = symbol("plus", help)
            button.imagePosition = .imageOnly
            button.target = self
            button.action = action
            style(button, help: help)
            addSubview(button)
        }

        func fill(_ popUp: NSPopUpButton, title: String, image: String, help: String, items: [(String, Selector)?]) {
            let menu = NSMenu()
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "")
            menu.items[0].image = symbol(image, title)
            for item in items {
                guard let item else {
                    menu.addItem(.separator())
                    continue
                }
                menu.addItem(withTitle: item.0, action: item.1, keyEquivalent: "").target = self
            }
            popUp.menu = menu
            popUp.imagePosition = .imageLeading
            style(popUp, help: help)
        }
        fill(rowMenu, title: String(localized: "Row"), image: "rectangle.split.1x2", help: String(localized: "Add or delete a row"), items: [
            (String(localized: "Add Row Above"), #selector(addRowAbove)),
            (String(localized: "Add Row Below"), #selector(addRowBelow)),
            nil,
            (String(localized: "Delete Row"), #selector(deleteRow)),
        ])
        fill(columnMenu, title: String(localized: "Column"), image: "rectangle.split.2x1", help: String(localized: "Add or delete a column"), items: [
            (String(localized: "Add Column Before"), #selector(addColumnBefore)),
            (String(localized: "Add Column After"), #selector(addColumnAfter)),
            nil,
            (String(localized: "Delete Column"), #selector(deleteColumn)),
        ])

        alignment.segmentCount = 3
        alignment.trackingMode = .selectOne
        alignment.controlSize = .small
        alignment.refusesFirstResponder = true
        for (index, (image, help)) in [
            ("text.alignleft", String(localized: "Align the column left")),
            ("text.aligncenter", String(localized: "Centre the column")),
            ("text.alignright", String(localized: "Align the column right")),
        ].enumerated() {
            alignment.setImage(symbol(image, help), forSegment: index)
            alignment.setToolTip(help, forSegment: index)
            alignment.setWidth(24, forSegment: index)
        }
        alignment.setAccessibilityLabel(String(localized: "Column alignment"))
        alignment.target = self
        alignment.action = #selector(alignColumn)

        func button(_ title: String?, image: String?, help: String, action: Selector) -> NSButton {
            let button = NSButton(title: title ?? "", target: self, action: action)
            if let image {
                button.image = symbol(image, help)
                button.imagePosition = title == nil ? .imageOnly : .imageLeading
            }
            style(button, help: help)
            return button
        }
        bar = [
            rowMenu, columnMenu, alignment,
            button(nil, image: "arrow.up.left.and.arrow.down.right", help: String(localized: "Open the table large"), action: #selector(openLarge)),
            button(String(localized: "Edit Source"), image: nil, help: String(localized: "Edit the table’s LaTeX"), action: #selector(editSource)),
            button(String(localized: "Done"), image: nil, help: String(localized: "Finish editing (Esc)"), action: #selector(done)),
        ]
        bar.forEach(addSubview)
    }

    private func updateControls() {
        bar.forEach { $0.isHidden = isClosing }
        addRow.isHidden = isClosing
        addColumn.isHidden = isClosing
        guard !isClosing else { return }
        addRow.isEnabled = table.insertingRow(at: table.rows.count) != nil
        addColumn.isEnabled = table.insertingColumn(at: table.columnCount) != nil
        alignment.selectedSegment = table.alignment(ofColumn: current.column)?.rawValue ?? -1
        alignment.isEnabled = TableAlignment.allCases.contains { table.settingAlignment($0, ofColumn: current.column) != nil }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action.flatMap { change(for: $0) } != nil
    }

    // MARK: - Following the source

    func textWillChange(editedRange: NSRange, changeInLength delta: Int) {
        let oldEnd = NSMaxRange(editedRange) - delta
        outer = outer.adjusted(editedRange: editedRange, changeInLength: delta)
        if oldEnd <= range.location {
            range.location += delta
        } else if editedRange.location >= NSMaxRange(range) {
            return
        } else if editedRange.location > range.location, oldEnd < NSMaxRange(range) {
            range.length += delta
        } else {
            isBroken = true
        }
    }

    /// Shows the table as it is in the source now. Returns false if it can't be read any more.
    func update(from source: String) -> Bool {
        guard source != table.source else { return true }
        guard let new = TableSource(source), new.rows.count * new.columnCount <= 2 * Self.largestTable else {
            isBroken = true
            return false
        }
        if !isWriting { step = nil }
        let old = table
        table = new
        if Self.shape(of: new) == Self.shape(of: old) {
            showTexts()
        } else {
            rebuild()
        }
        needsDisplay = true
        // What the controls can do doesn't change with the words in a cell.
        if !isTyping { updateControls() }
        return true
    }

    /// Where the cells are, with one for each place a short row leaves empty.
    private static func shape(of table: TableSource) -> [[NSRange]] {
        table.rows.map { row in
            let used = row.columnCount
            return row.cells.map { NSRange(location: $0.column, length: $0.span) }
                + (used..<max(table.columnCount, used)).map { NSRange(location: $0, length: 1) }
        }
    }

    private func showTexts() {
        for row in fields {
            for field in row {
                // What is being typed stays as it was typed.
                if isWriting, field === activeField { continue }
                field.show(table.text(row: field.row, column: field.column))
            }
        }
    }

    private func rebuild() {
        let hadFocus = activeField != nil
        isRebuilding = true
        for field in fields.joined() { field.removeFromSuperview() }
        fields = Self.shape(of: table).enumerated().map { row, cells in
            cells.map { cell in
                let field = TableCellField(row: row, column: cell.location, span: cell.length)
                field.show(table.text(row: row, column: cell.location))
                field.delegate = self
                addSubview(field)
                return field
            }
        }
        isRebuilding = false
        fitted = nil
        if hadFocus { focus(row: current.row, column: current.column) }
    }

    // MARK: - Layout

    /// Sizes the columns and rows to what is in them, within `width`; longer cells wrap.
    func fit(to width: CGFloat, font: NSFont) -> CGSize {
        // What is being typed counts as well, before it gets to the source.
        let typed = activeField?.stringValue ?? ""
        let signature = table.source + "\u{0}" + typed
        if let fitted, fitted.source == signature, fitted.width == width, fitted.font == font { return fitted.size }
        if fitted?.font != font { textWidths = [:] }
        // Measured by a cell like those that draw it, which keeps some room around the text.
        measure.font = font
        func size(_ text: String, within width: CGFloat) -> CGSize {
            measure.stringValue = text
            return measure.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 100_000))
        }
        func textWidth(_ text: String) -> CGFloat {
            if let known = textWidths[text] { return known }
            let width = ceil(size(text, within: 100_000).width) + 2
            textWidths[text] = width
            return width
        }
        let inset = 2 * Self.cellPadding.width
        let smallest: CGFloat = 34
        var widths = Array(repeating: smallest, count: max(table.columnCount, 1))
        for field in fields.joined() where field.span == 1 {
            widths[field.column] = max(widths[field.column], ceil(textWidth(field.stringValue)) + inset)
        }
        // Too wide: the widest columns share what the others leave.
        let available = max(width - Self.stripWidth, 120)
        if widths.reduce(0, +) > available {
            var left = available
            var limit: CGFloat = 0
            let sorted = widths.sorted()
            for (index, natural) in sorted.enumerated() {
                limit = left / CGFloat(sorted.count - index)
                if natural >= limit { break }
                left -= natural
            }
            widths = widths.map { min($0, max(floor(limit), 12)) }
        }
        let line = ceil((layoutManagerForLines.defaultLineHeight(for: font)))
        rowHeights = fields.map { row in
            row.map { field in
                let room = widths[field.column..<min(field.column + field.span, widths.count)].reduce(0, +) - inset
                let text = field.stringValue
                guard textWidth(text) > room || text.contains("\n") else { return line }
                return max(ceil(size(text, within: max(room, 10)).height), line)
            }.max() ?? line
        }.map { $0 + 2 * Self.cellPadding.height }
        columnWidths = widths

        let gridWidth = widths.reduce(0, +)
        let gridHeight = rowHeights.reduce(0, +)
        let barWidth = fitBar(to: width)
        let total = min(max(gridWidth + Self.stripWidth, barWidth), max(width, 60))
        gridX = max(((total - gridWidth - Self.stripWidth) / 2).rounded(), 0)

        let alignments = widths.indices.map { column -> NSTextAlignment in
            switch table.alignment(ofColumn: column) {
            case .center: .center
            case .right: .right
            default: .left
            }
        }
        var y: CGFloat = 0
        for (row, height) in zip(fields, rowHeights) {
            for field in row {
                if field.font != font { field.font = font }
                if field.alignment != alignments[field.column] { field.alignment = alignments[field.column] }
                let cell = rect(of: field, y: y, height: height)
                let frame = cell.insetBy(dx: Self.cellPadding.width, dy: Self.cellPadding.height)
                if field.frame != frame { field.frame = frame }
            }
            y += height
        }
        addColumn.frame = NSRect(x: gridX + gridWidth + 2, y: 0, width: Self.stripWidth - 2, height: gridHeight)
        addRow.frame = NSRect(x: gridX, y: gridHeight + 2, width: gridWidth, height: Self.stripWidth - 2)
        _ = layOutBar(at: gridHeight + Self.stripWidth + 4)
        let size = CGSize(width: total, height: gridHeight + Self.stripWidth + 4 + Self.barHeight)
        fitted = (signature, width, font, size)
        needsDisplay = true
        return size
    }

    private var barSizes: [NSSize] = []
    private var barFit: (available: CGFloat, width: CGFloat)?

    /// Sizes the controls, without the menus' names if there's no room for them, and gives
    /// their width. They only change with the room, not with what is typed.
    private func fitBar(to width: CGFloat) -> CGFloat {
        if let barFit, barFit.available == width { return barFit.width }
        var total: CGFloat = 0
        for position in [NSControl.ImagePosition.imageLeading, .imageOnly] {
            for menu in [rowMenu, columnMenu] { menu.imagePosition = position }
            barSizes = bar.map(\.fittingSize)
            total = layOutBar(at: 0)
            if total <= width { break }
        }
        barFit = (width, total)
        return total
    }

    /// Puts the controls side by side at `y`, and gives the width they take.
    private func layOutBar(at y: CGFloat) -> CGFloat {
        var x: CGFloat = 0
        for (control, size) in zip(bar, barSizes) {
            control.frame = NSRect(x: x, y: y + ((Self.barHeight - size.height) / 2).rounded(), width: ceil(size.width), height: size.height)
            x += ceil(size.width) + 4
        }
        return x - 4
    }

    private let measure: NSCell = {
        let cell = NSTextFieldCell(textCell: "")
        cell.wraps = true
        cell.lineBreakMode = .byWordWrapping
        // Centred text takes a little more room than text at an edge.
        cell.alignment = .center
        return cell
    }()
    private let layoutManagerForLines = NSLayoutManager()

    private func rect(of field: TableCellField, y: CGFloat, height: CGFloat) -> NSRect {
        let x = gridX + columnWidths[..<field.column].reduce(0, +)
        let width = columnWidths[field.column..<min(field.column + field.span, columnWidths.count)].reduce(0, +)
        return NSRect(x: x, y: y, width: width, height: height)
    }

    /// Hairlines between the cells, darker where the table has a line of its own, and the cell
    /// being edited outlined. Nothing around it: it's part of the page.
    override func draw(_ dirtyRect: NSRect) {
        guard rowHeights.count == fields.count, !columnWidths.isEmpty else { return }
        let width = columnWidths.reduce(0, +)
        var y: CGFloat = 0
        func line(above rules: [TableSource.Rule], isEdge: Bool) {
            let isDrawn = rules.contains { !["addlinespace", "noalign", "arrayrulecolor", "morecmidrules"].contains($0.name) }
            guard isDrawn || !isEdge else { return }
            (isDrawn ? NSColor.secondaryLabelColor : NSColor.separatorColor).setFill()
            NSRect(x: gridX, y: max(y - 0.5, 0), width: width, height: isDrawn ? 1 : 0.5).fill(using: .sourceOver)
        }
        for (index, height) in rowHeights.enumerated() {
            line(above: table.rows[index].rules, isEdge: index == 0)
            NSColor.separatorColor.setFill()
            for field in fields[index] where field.column > 0 {
                let cell = rect(of: field, y: y, height: height)
                NSRect(x: cell.minX, y: cell.minY, width: 0.5, height: cell.height).fill(using: .sourceOver)
            }
            y += height
        }
        line(above: table.closingRules, isEdge: true)

        if !isClosing, let field = fields.joined().first(where: { $0.row == current.row && $0.column <= current.column && current.column < $0.column + $0.span }) {
            let top = rowHeights[..<field.row].reduce(0, +)
            let outline = NSBezierPath(roundedRect: rect(of: field, y: top, height: rowHeights[field.row]).insetBy(dx: 1, dy: 1), xRadius: 3, yRadius: 3)
            outline.lineWidth = 2
            NSColor.controlAccentColor.withAlphaComponent(0.7).setStroke()
            outline.stroke()
        }
    }

    // MARK: - Mouse

    override func hitTest(_ point: NSPoint) -> NSView? {
        // The second click of a double-click on the drawn table, whose first opened this, shows
        // the table large, as it does for every drawing.
        if let event = window?.currentEvent, event.type == .leftMouseDown, let textView {
            if event.clickCount == 2, let clicked = textView.clickedPicture,
               hypot(clicked.point.x - event.locationInWindow.x, clicked.point.y - event.locationInWindow.y) < 5 {
                return self
            }
            if event.clickCount == 1 { textView.clickedPicture = nil }
        }
        return super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, textView?.clickedPicture != nil {
            openLarge()
            return
        }
        // Beside the text of a cell.
        let point = convert(event.locationInWindow, from: nil)
        var y: CGFloat = 0
        for (row, height) in rowHeights.enumerated() {
            if point.y >= y, point.y < y + height, let field = fields[row].first(where: { rect(of: $0, y: y, height: height).contains(point) }) {
                focus(row: row, column: field.column, caretAtEnd: true)
                return
            }
            y += height
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    // MARK: - Moving between cells

    fileprivate var activeField: TableCellField? {
        cellEditor.delegate as? TableCellField
    }

    /// Edits a cell, with its text selected or the insertion point at one end.
    func focus(row: Int, column: Int, caretAtEnd: Bool? = nil) {
        guard !fields.isEmpty else { return }
        let row = min(max(row, 0), fields.count - 1)
        let column = min(max(column, 0), table.columnCount - 1)
        guard let field = fields[row].first(where: { $0.column <= column && column < $0.column + $0.span }) ?? fields[row].last else { return }
        current = (row, field.column)
        window?.makeFirstResponder(field)
        if let caretAtEnd {
            cellEditor.setSelectedRange(NSRange(location: caretAtEnd ? (cellEditor.string as NSString).length : 0, length: 0))
        }
        scrollToVisible(field.frame.insetBy(dx: -8, dy: -12))
    }

    fileprivate func didFocus(_ field: TableCellField) {
        current = (field.row, field.column)
        if isClosing {
            // Clicked again before it went.
            isClosing = false
        }
        needsDisplay = true
        updateControls()
    }

    private func move(rows: Int, columns: Int, caretAtEnd: Bool? = nil) -> Bool {
        let row = current.row + rows
        guard fields.indices.contains(row) else { return false }
        if columns != 0 {
            guard let index = fields[row].firstIndex(where: { $0.column == current.column }), fields[row].indices.contains(index + columns) else { return false }
            focus(row: row, column: fields[row][index + columns].column, caretAtEnd: caretAtEnd)
        } else {
            focus(row: row, column: current.column, caretAtEnd: caretAtEnd)
        }
        return true
    }

    func control(_ control: NSControl, textView editor: NSTextView, doCommandBy selector: Selector) -> Bool {
        let selection = editor.selectedRange()
        switch selector {
        case #selector(NSResponder.insertTab(_:)):
            if !move(rows: 0, columns: 1), current.row + 1 < fields.count {
                focus(row: current.row + 1, column: 0)
            } else if current.row == fields.count - 1, current.column + (activeField?.span ?? 1) >= table.columnCount {
                // Tab in the last cell starts a row, as in other tables on the Mac.
                change(#selector(appendRow))
            }
        case #selector(NSResponder.insertBacktab(_:)):
            if !move(rows: 0, columns: -1), current.row > 0 {
                focus(row: current.row - 1, column: table.columnCount - 1)
            }
        case #selector(NSResponder.insertNewline(_:)):
            let goesUp = NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false
            _ = move(rows: goesUp ? -1 : 1, columns: 0)
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSStandardKeyBindingResponding.complete(_:)):
            finish(.outside)
        case #selector(NSResponder.moveUp(_:)) where cellEditor.isOnEdgeLine(first: true):
            _ = move(rows: -1, columns: 0)
        case #selector(NSResponder.moveDown(_:)) where cellEditor.isOnEdgeLine(first: false):
            _ = move(rows: 1, columns: 0)
        case #selector(NSResponder.moveLeft(_:)) where selection == NSRange(location: 0, length: 0):
            _ = move(rows: 0, columns: -1, caretAtEnd: true)
        case #selector(NSResponder.moveRight(_:)) where selection == NSRange(location: (editor.string as NSString).length, length: 0):
            _ = move(rows: 0, columns: 1, caretAtEnd: false)
        default:
            return false
        }
        return true
    }

    // MARK: - Typing

    func controlTextDidChange(_ notification: Notification) {
        guard !isRebuilding, let field = notification.object as? TableCellField else { return }
        let text = TableCellText.source(for: field.stringValue, allowsLineBreaks: field.shown.contains("\n"))
        let isWritten = text.map { write($0, to: field) } ?? false
        field.textColor = isWritten ? .textColor : .systemOrange
        field.toolTip = isWritten ? nil : String(localized: "Not in the source yet: something in this cell is still open, such as a brace or a $")
        // The column may need more room even so.
        if !isWritten { textView?.updatePresentation() }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !isRebuilding, let field = notification.object as? TableCellField else { return }
        finishCell(field)
    }

    /// Writes what is left of a cell, closing what is open in it, and shows what the source has.
    private func finishCell(_ field: TableCellField) {
        if field.stringValue != field.shown {
            let text = TableCellText.source(for: field.stringValue, allowsLineBreaks: field.shown.contains("\n"), completes: true)
            if text.map({ write($0, to: field) }) != true { NSSound.beep() }
        }
        step = nil
        field.textColor = .textColor
        field.toolTip = nil
        field.show(table.text(row: field.row, column: field.column))
    }

    private func write(_ text: String, to field: TableCellField) -> Bool {
        if text == table.text(row: field.row, column: field.column) { return true }
        guard let new = table.settingText(text, row: field.row, column: field.column) else { return false }
        return write(new, actionName: String(localized: "Edit Table Cell"), continues: true)
    }

    /// Puts the table's new source in the text. Typing in one cell is one step to undo, until
    /// the document is saved.
    private func write(_ new: String, actionName: String, continues: Bool) -> Bool {
        guard let textView, new != table.source else { return true }
        let old = table.source
        let location = range.location
        isWriting = true
        isTyping = continues
        defer {
            isWriting = false
            isTyping = false
        }
        guard textView.writeTable(at: location, from: old, to: new) else { return false }
        if continues, let step, step.after == old, textView.hasUnsavedChanges {
            step.after = new
        } else {
            let made = TableStep(location: location, before: old, after: new, name: actionName)
            step = continues ? made : nil
            textView.registerUndo(of: made, reverting: true)
        }
        return true
    }

    // MARK: - Rows, columns and alignment

    private typealias Change = (source: String, name: String, focus: (row: Int, column: Int))

    /// What a command would make of the table; nil when the table doesn't allow it.
    private func change(for action: Selector) -> Change? {
        let (row, column) = current
        let span = table.rows.indices.contains(row) ? table.cellIndex(row: row, column: column).map { table.rows[row].cells[$0].span } ?? 1 : 1
        func made(_ source: String?, _ name: String, _ row: Int, _ column: Int) -> Change? {
            source.map { ($0, name, (row, column)) }
        }
        switch action {
        case #selector(addRowAbove): return made(table.insertingRow(at: row), String(localized: "Add Row"), row, column)
        case #selector(addRowBelow): return made(table.insertingRow(at: row + 1), String(localized: "Add Row"), row + 1, column)
        case #selector(appendRow): return made(table.insertingRow(at: table.rows.count), String(localized: "Add Row"), table.rows.count, 0)
        case #selector(deleteRow): return made(table.deletingRow(row), String(localized: "Delete Row"), max(min(row, table.rows.count - 2), 0), column)
        case #selector(addColumnBefore): return made(table.insertingColumn(at: column), String(localized: "Add Column"), row, column)
        case #selector(addColumnAfter): return made(table.insertingColumn(at: column + span), String(localized: "Add Column"), row, column + span)
        case #selector(appendColumn): return made(table.insertingColumn(at: table.columnCount), String(localized: "Add Column"), row, table.columnCount)
        case #selector(deleteColumn): return made(table.deletingColumn(column), String(localized: "Delete Column"), row, max(min(column, table.columnCount - 2), 0))
        default: return nil
        }
    }

    private func change(_ action: Selector) {
        if let activeField { finishCell(activeField) }
        guard let change = change(for: action) else {
            NSSound.beep()
            return
        }
        let hadFocus = activeField != nil
        current = change.focus
        guard write(change.source, actionName: change.name, continues: false) else { return }
        if hadFocus { focus(row: change.focus.row, column: change.focus.column) }
    }

    @objc private func addRowAbove() { change(#selector(addRowAbove)) }
    @objc private func addRowBelow() { change(#selector(addRowBelow)) }
    @objc private func appendRow() { change(#selector(appendRow)) }
    @objc private func deleteRow() { change(#selector(deleteRow)) }
    @objc private func addColumnBefore() { change(#selector(addColumnBefore)) }
    @objc private func addColumnAfter() { change(#selector(addColumnAfter)) }
    @objc private func appendColumn() { change(#selector(appendColumn)) }
    @objc private func deleteColumn() { change(#selector(deleteColumn)) }

    @objc private func alignColumn() {
        if let activeField { finishCell(activeField) }
        guard let wanted = TableAlignment(rawValue: alignment.selectedSegment),
              let new = table.settingAlignment(wanted, ofColumn: current.column),
              write(new, actionName: String(localized: "Align Column"), continues: false) else {
            NSSound.beep()
            updateControls()
            return
        }
    }

    // MARK: - Finishing

    @objc private func openLarge() {
        let clicked = textView?.clickedPicture
        textView?.clickedPicture = nil
        finish(.outside)
        if let image = clicked?.image ?? textView?.typesetTable(range) {
            textView?.openPicture?(image, clicked?.title ?? String(localized: "Table"), nil)
        } else {
            NSSound.beep()
        }
    }

    @objc private func editSource() { finish(.source) }
    @objc private func done() { finish(.outside) }

    /// Ends editing. The grid stays, without its controls, until the changed table is typeset,
    /// so its source doesn't flash by.
    func finish(_ ending: Ending) {
        guard let textView, !isClosing else { return }
        if let activeField { finishCell(activeField) }
        isClosing = true
        updateControls()
        needsDisplay = true
        switch ending {
        case .keepingSelection:
            break
        case .outside:
            textView.setSelectedRange(NSRange(location: textView.locationOutside(NSUnionRange(outer, range)), length: 0))
            window?.makeFirstResponder(textView)
        case .source:
            let cell = table.cellIndex(row: current.row, column: current.column).map { table.rows[current.row].cells[$0].content }
            let location = cell.map { NSMaxRange($0) } ?? table.body.location
            textView.setSelectedRange(NSRange(location: range.location + location, length: 0))
            window?.makeFirstResponder(textView)
            textView.closeTableEditor()
            return
        }
        if textView.isTableDrawn(range) {
            textView.closeTableEditor()
        } else {
            closeWhenTypeset(tries: 15)
        }
    }

    /// Looks each second whether the table is typeset, or can't be: then the source says more.
    private func closeWhenTypeset(tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.isClosing, let textView = self.textView, textView.inPlace.table === self else { return }
            if tries == 0 || textView.isTableDrawn(self.range) {
                textView.closeTableEditor()
            } else {
                self.closeWhenTypeset(tries: tries - 1)
            }
        }
    }
}

/// One change to a table, for undo: typing in a cell adds to it.
final class TableStep {
    let location: Int
    let before: String
    var after: String
    let name: String

    init(location: Int, before: String, after: String, name: String) {
        self.location = location
        self.before = before
        self.after = after
        self.name = name
    }
}

// MARK: - Cells

/// One cell, edited with the grid's own field editor.
final class TableCellField: NSTextField {
    let row: Int
    let column: Int
    let span: Int
    /// The text as the source has it.
    private(set) var shown = ""

    override class var cellClass: AnyClass? {
        get { TableCellFieldCell.self }
        set {}
    }

    init(row: Int, column: Int, span: Int) {
        self.row = row
        self.column = column
        self.span = span
        super.init(frame: .zero)
        isEditable = true
        isSelectable = true
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        textColor = .textColor
        cell?.wraps = true
        cell?.isScrollable = false
        cell?.usesSingleLineMode = false
        lineBreakMode = .byWordWrapping
        setAccessibilityLabel(String(localized: "Row \(row + 1), column \(column + 1)"))
    }

    required init?(coder: NSCoder) {
        return nil
    }

    func show(_ text: String) {
        shown = text
        guard stringValue != text else { return }
        if let editor = currentEditor() {
            editor.string = text
        } else {
            stringValue = text
        }
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { (superview as? TableEditorView)?.didFocus(self) }
        return became
    }
}

private final class TableCellFieldCell: NSTextFieldCell {
    override func fieldEditor(for controlView: NSView) -> NSTextView? {
        (controlView.superview as? TableEditorView)?.cellEditor
    }
}

/// Edits the text of a cell like the source: brackets in pairs, nothing substituted, and undo
/// that is the document's.
final class TableCellEditor: NSTextView {
    weak var owner: SourceTextView?

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        isFieldEditor = true
        isRichText = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        smartInsertDeleteEnabled = false
        inlinePredictionType = .no
    }

    override convenience init(frame: NSRect) {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        storage.addLayoutManager(manager)
        let container = NSTextContainer(size: NSSize(width: 100, height: 10_000))
        manager.addTextContainer(container)
        self.init(frame: frame, textContainer: container)
        storageOwner = storage
    }

    /// TextKit 1's storage owns the rest, and nothing else owns the storage.
    private var storageOwner: NSTextStorage?

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    /// None of its own: an editor's steps, mixed with the document's, would change a cell that
    /// isn't being edited any more. (Turning `allowsUndo` off isn't enough, as the text field
    /// turns it on again.)
    override var undoManager: UndoManager? { nil }

    /// Undo and Redo are the document's.
    @objc func undo(_ sender: Any?) { owner?.undoManager?.undo() }
    @objc func redo(_ sender: Any?) { owner?.undoManager?.redo() }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        let manager = owner?.undoManager
        switch item.action {
        case #selector(undo(_:)):
            (item as? NSMenuItem)?.title = manager?.undoMenuItemTitle ?? String(localized: "Undo")
            return manager?.canUndo ?? false
        case #selector(redo(_:)):
            (item as? NSMenuItem)?.title = manager?.redoMenuItemTitle ?? String(localized: "Redo")
            return manager?.canRedo ?? false
        default:
            return super.validateUserInterfaceItem(item)
        }
    }

    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        guard owner?.configuration.autoPairsBrackets == true, !hasMarkedText(), replacementRange.location == NSNotFound,
              let typed = insertString as? String, typed.utf16.count == 1, let character = typed.utf16.first else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }
        let text = string as NSString
        let selection = selectedRange()
        let next = NSMaxRange(selection) < text.length ? text.character(at: NSMaxRange(selection)) : nil
        let isEscaped = selection.location > 0 && text.character(at: selection.location - 1) == Char.backslash
        if selection.length == 0, !isEscaped, AutoPair.isCloser(character), next == character {
            setSelectedRange(NSRange(location: selection.location + 1, length: 0))
            return
        }
        // A $ after an odd number of them closes the formula.
        let closesMath = character == Char.dollar && text.substring(to: selection.location).filter { $0 == "$" }.count % 2 == 1
        guard let closer = AutoPair.closer(for: character), !isEscaped, !closesMath, next.map(AutoPair.allowsPairing(before:)) ?? true || selection.length > 0 else {
            super.insertText(insertString, replacementRange: replacementRange)
            return
        }
        super.insertText(typed + text.substring(with: selection) + String(decoding: [closer], as: UTF16.self), replacementRange: selection)
        setSelectedRange(NSRange(location: selection.location + 1, length: selection.length))
    }

    override func deleteBackward(_ sender: Any?) {
        let text = string as NSString
        let location = selectedRange().location
        // Both halves of an empty pair.
        if owner?.configuration.autoPairsBrackets == true, !hasMarkedText(), selectedRange().length == 0, location > 0, location < text.length,
           AutoPair.closer(for: text.character(at: location - 1)) == text.character(at: location),
           location < 2 || text.character(at: location - 2) != Char.backslash {
            setSelectedRange(NSRange(location: location - 1, length: 2))
        }
        super.deleteBackward(sender)
    }

    /// Whether the insertion point is on the first or last line of the cell, from where the
    /// arrow keys leave it.
    func isOnEdgeLine(first: Bool) -> Bool {
        guard let layoutManager, let textContainer else { return true }
        layoutManager.ensureLayout(for: textContainer)
        let length = (string as NSString).length
        guard length > 0 else { return true }
        let location = first ? selectedRange().location : NSMaxRange(selectedRange())
        if !first, location == length { return true }
        let line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: min(location, length - 1)), effectiveRange: nil)
        let edge = layoutManager.lineFragmentRect(forGlyphAt: first ? 0 : layoutManager.glyphIndexForCharacter(at: length - 1), effectiveRange: nil)
        return abs(line.minY - edge.minY) < 1
    }
}

// MARK: - The editor

extension SourceTextView {
    /// Opens the table drawn as `region`, or the one in a float, for editing in place, at the
    /// cell under `point`. Returns false for what isn't a table, or is one this can't change
    /// safely; those show their source.
    func beginTableEditing(_ region: MathRegion, at point: NSPoint) -> Bool {
        guard configuration.showsRenderedMath, region.isBlock, let storage = textStorage, let manager = presentationLayoutManager,
              let drawn = manager.replacement(containing: region.range.location) else { return false }
        let drawnRect = manager.drawingRect(of: drawn, at: textContainerOrigin).insetBy(dx: RenderedPaper.padding, dy: RenderedPaper.padding)
        var target = region
        if region.isFloat {
            let inside = mathRegions.filter { $0.isBlock && !$0.isFloat && region.range.contains($0.range) }
            guard !inside.isEmpty, inside.allSatisfy({ $0.snippet.contains("\\begin{tabular") || $0.snippet.contains("\\begin {tabular") }) else { return false }
            let fraction = (point.y - drawnRect.minY) / max(drawnRect.height, 1)
            target = inside[min(max(Int(fraction * CGFloat(inside.count)), 0), inside.count - 1)]
        }
        guard NSMaxRange(target.range) <= storage.length,
              let table = TableSource(storage.mutableString.substring(with: target.range)),
              table.rows.count * table.columnCount <= TableEditorView.largestTable else { return false }

        closeTableEditor()
        let grid = TableEditorView(textView: self, range: target.range, outer: region.range, table: table, standsAlone: target.standsAlone)
        inPlace.table = grid
        addSubview(grid)
        updatePresentation()
        guard inPlace.table === grid else { return false }

        // The cell under the pointer, going by the sizes of the rows and columns; a float's
        // table is in the middle of it, above or below the caption.
        var tableRect = drawnRect
        if region.isFloat, let float = renderedMath[region.key], let own = renderedMath[target.key], float.size.width > 0 {
            let scale = drawnRect.width / float.size.width
            let size = CGSize(width: own.size.width * scale, height: own.size.height * scale)
            let caption = storage.mutableString.range(of: "\\caption", range: region.range).location
            let isBelow = caption != NSNotFound && caption < target.range.location
            tableRect = NSRect(x: drawnRect.midX - size.width / 2, y: isBelow ? drawnRect.maxY - size.height : drawnRect.minY, width: size.width, height: size.height)
        }
        let cell = grid.cell(atFraction: CGPoint(x: (point.x - tableRect.minX) / max(tableRect.width, 1), y: (point.y - tableRect.minY) / max(tableRect.height, 1)))
        // All of it in view, with its controls, if there's room.
        if grid.frame.height < visibleRect.height { scrollToVisible(grid.frame.insetBy(dx: 0, dy: -8)) }
        grid.focus(row: cell.row, column: cell.column)
        return true
    }

    /// Takes the grid away, showing the typeset table, or its source until there is one.
    func closeTableEditor() {
        guard let grid = inPlace.table else { return }
        let hadFocus = (window?.firstResponder as? NSView)?.isDescendant(of: grid) ?? false
        inPlace.table = nil
        grid.stopObserving()
        if hadFocus { window?.makeFirstResponder(self) }
        grid.removeFromSuperview()
        keepingSelectionInPlace { updatePresentation() }
    }

    /// The same once what is being laid out is done.
    func closeTableEditorSoon() {
        guard let grid = inPlace.table else { return }
        DispatchQueue.main.async { [weak self, weak grid] in
            guard let self, let grid, self.inPlace.table === grid else { return }
            guard grid.isBroken || grid.isClosing || !self.configuration.showsRenderedMath || self.folds.contains(where: { NSIntersectionRange($0.range, grid.range).length > 0 }) else { return }
            self.closeTableEditor()
        }
    }

    /// Whether the table at `range`, or the float it's in, is typeset as it is now, or can't be.
    func isTableDrawn(_ range: NSRange) -> Bool {
        guard let region = mathRegions.first(where: { $0.isBlock && $0.range.contains(range) }) else { return false }
        return renderedMath[region.key] != nil || failedRenderKeys.contains(region.key)
    }

    func typesetTable(_ range: NSRange) -> NSImage? {
        mathRegions.first { $0.isBlock && $0.range.contains(range) }.flatMap { renderedMath[$0.key]?.image }
    }

    /// The first place after the table at `range` where the insertion point leaves everything
    /// around it drawn: past the end of its float, or of the `center` it's in.
    func locationOutside(_ range: NSRange) -> Int {
        guard let string = textStorage?.mutableString else { return 0 }
        let drawn = mathRegions.filter { $0.isBlock }.map(\.range) + visualElements.map(\.range)
        func isFree(_ location: Int) -> Bool {
            location <= string.length && !NSRange(location: location, length: 0).touches(range)
                && !drawn.contains { NSRange(location: location, length: 0).touches($0) }
        }
        var location = NSMaxRange(range) + 1
        let limit = min(location + 3000, string.length)
        while location <= limit {
            if isFree(location) { return location }
            // On past whatever it's in.
            let next = drawn.filter { NSRange(location: location, length: 0).touches($0) && NSMaxRange($0) < limit }.map { NSMaxRange($0) + 1 }.min()
            location = max(next ?? location + 1, location + 1)
        }
        if NSMaxRange(range) + 1 <= string.length { return NSMaxRange(range) + 1 }
        return range.location > 0 ? range.location - 1 : NSMaxRange(range)
    }

    // MARK: - Undo

    /// Whether the document has changes since it was last saved. After saving, more typing in
    /// the same cell has to be a step of its own, or the document wouldn't know of it.
    fileprivate var hasUnsavedChanges: Bool {
        guard let undoManager else { return false }
        return NSDocumentController.shared.documents.first { $0.undoManager === undoManager }?.hasUnautosavedChanges ?? true
    }

    /// Writes a table without registering undo: typing in a cell changes the text at every
    /// key, and is one step, registered by the first.
    fileprivate func writeTable(at location: Int, from old: String, to new: String) -> Bool {
        undoManager?.disableUndoRegistration()
        defer { undoManager?.enableUndoRegistration() }
        return writeInPlace(at: location, from: old, to: new)
    }

    fileprivate func registerUndo(of step: TableStep, reverting: Bool) {
        undoManager?.registerUndo(withTarget: self) { textView in
            guard textView.writeTable(at: step.location, from: reverting ? step.after : step.before, to: reverting ? step.before : step.after) else {
                NSSound.beep()
                return
            }
            textView.registerUndo(of: step, reverting: !reverting)
        }
        undoManager?.setActionName(step.name)
    }
}

extension TableEditorView {
    /// The cell at a place given as fractions of the table's width and height.
    fileprivate func cell(atFraction point: CGPoint) -> (row: Int, column: Int) {
        func index(_ fraction: CGFloat, in sizes: [CGFloat]) -> Int {
            var left = min(max(fraction, 0), 1) * sizes.reduce(0, +)
            for (index, size) in sizes.enumerated() {
                left -= size
                if left < 0 { return index }
            }
            return max(sizes.count - 1, 0)
        }
        let sizes = gridSizes
        return (index(point.y, in: sizes.rows), index(point.x, in: sizes.columns))
    }

    private var gridSizes: (rows: [CGFloat], columns: [CGFloat]) { (rowHeights, columnWidths) }
}
