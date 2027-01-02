//
//  TableSource.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// A change to a table's source: text put in place of a range of it.
nonisolated struct TableEdit: Equatable {
    var range: NSRange
    var text: String
}

/// How a column sets its cells.
nonisolated enum TableAlignment: Int, CaseIterable, Sendable {
    case left, center, right

    var letter: String { ["l", "c", "r"][rawValue] }
    /// What sets a paragraph column, such as `p{3cm}` or `X`, this way.
    var declaration: String { ["\\raggedright", "\\centering", "\\raggedleft"][rawValue] + "\\arraybackslash" }
}

/// A `tabular` (or `tabular*`, `tabularx`, `tabulary`) taken apart into rows and cells, with
/// where each is in the source, so a cell, row or column can be changed and everything else —
/// comments, rules, spacing — stays as it was written.
///
/// It reads only what it's sure of: a table with something in it that makes rows or cells in
/// another way is nil, and is edited as source. Every operation gives the table's new source
/// after reading it back and finding in it what was asked for, or nil if it can't be done.
nonisolated struct TableSource {
    struct Cell {
        /// Everything between the `&` or row start before the cell and what ends it.
        var slot: NSRange
        /// The cell without the spaces and comments around it.
        var outer: NSRange
        /// What is edited: `outer`, or the text in its `\multicolumn` or `\multirow`.
        var content: NSRange
        /// The first column it's in, and how many it takes.
        var column: Int
        var span = 1
        /// How many rows a `\multirow` takes; nil when that isn't a plain number.
        var rows: Int? = 1
    }

    struct Rule {
        var name: String
        var range: NSRange
        /// The columns `\cline{2-3}` names, as written.
        var columns: NSRange?
    }

    struct Row {
        /// The rules above it.
        var rules: [Rule]
        /// Where the row's own source starts, after the rules; with its `\rowcolor`.
        var start: Int
        var cells: [Cell]
        /// The `\\`, `\\*` or `\\[2pt]` that ends it; the last row can do without.
        var terminator: NSRange?

        var end: Int { terminator.map { NSMaxRange($0) } ?? NSMaxRange(cells.last!.slot) }
        var columnCount: Int { cells.reduce(0) { $0 + $1.span } }
    }

    let source: String
    let environment: String
    /// Between the braces of the column specification.
    let specRange: NSRange
    let body: NSRange
    let rows: [Row]
    /// The rules below the last row.
    let closingRules: [Rule]
    /// Nil when the specification has something in it this can't read.
    let spec: TableColumnSpec?

    private var string: NSString { source as NSString }

    /// The columns to show: as many as are specified, or as the longest row has.
    var columnCount: Int { max(spec?.count ?? 0, rows.map(\.columnCount).max() ?? 0) }

    // MARK: - Reading

    private static let opening = try! NSRegularExpression(pattern: #"^\\begin\s*\{(tabular\*?|tabularx|tabulary)\}"#)

    private static let ending = try! NSRegularExpression(pattern: #"\\end\s*\{([a-z]+\*?)\}$"#)

    init?(_ source: String) {
        let string = source as NSString
        guard let match = Self.opening.firstMatch(in: source, range: NSRange(location: 0, length: string.length)) else { return nil }
        environment = string.substring(with: match.range(at: 1))
        let tail = NSRange(location: max(string.length - 40, 0), length: min(string.length, 40))
        guard let closing = Self.ending.firstMatch(in: source, range: tail), string.substring(with: closing.range(at: 1)) == environment else { return nil }
        let end = closing.range.location

        // \begin{tabularx}{\linewidth}[t]{lX}
        var index = NSMaxRange(match.range)
        func skipSpace() {
            while index < end, Char.isWhitespace(string.character(at: index)) { index += 1 }
        }
        func group() -> NSRange? {
            skipSpace()
            guard index < end, string.character(at: index) == Char.openBrace,
                  let close = LayoutScanner.closingBrace(from: index + 1, in: string, limit: end) else { return nil }
            defer { index = close + 1 }
            return NSRange(location: index + 1, length: close - index - 1)
        }
        if environment != "tabular", group() == nil { return nil }
        skipSpace()
        if index < end, string.character(at: index) == Char.openBracket {
            let close = string.range(of: "]", range: NSRange(location: index, length: end - index))
            guard close.location != NSNotFound else { return nil }
            index = NSMaxRange(close)
        }
        guard let specRange = group() else { return nil }
        self.source = source
        self.specRange = specRange
        spec = TableColumnSpec(string.substring(with: specRange))
        body = NSRange(location: index, length: end - index)

        var reader = Reader(string: string, index: index, end: end)
        guard let found = reader.rows(), !found.rows.isEmpty else { return nil }
        rows = found.rows
        closingRules = found.closing
    }

    /// Reads the rows of a table's body.
    private struct Reader {
        let string: NSString
        var index: Int
        let end: Int

        /// What rules and the like take: `o` for `[…]`, `p` for `(…)`, `m` for `{…}`, `c` for
        /// `{2-3}`, the columns it spans.
        static let rules: [String: String] = [
            "hline": "", "firsthline": "", "lasthline": "", "toprule": "o", "midrule": "o", "bottomrule": "o",
            "cmidrule": "opc", "cline": "c", "specialrule": "mmm", "addlinespace": "o", "morecmidrules": "",
            "hdashline": "o", "cdashline": "co", "Xhline": "m", "hhline": "m", "noalign": "m", "arrayrulecolor": "om",
            "doublerulesepcolor": "om", "rowcolor": "omoo",
        ]
        /// Commands that make or end rows and cells in a way that can't be seen here.
        static let opaque: Set<String> = [
            "cr", "crcr", "span", "omit", "noalign", "input", "include", "foreach", "csvreader", "csvautotabular", "DTLforeach",
            "loop", "multido", "forloop", "whiledo", "def", "gdef", "newcommand", "renewcommand", "halign",
        ]

        private mutating func skipBlank() {
            while index < end {
                let c = string.character(at: index)
                if Char.isWhitespace(c) {
                    index += 1
                } else if c == Char.percent {
                    skipComment()
                } else {
                    return
                }
            }
        }

        private mutating func skipComment() {
            while index < end, string.character(at: index) != Char.newline { index += 1 }
            index = min(index + 1, end)
        }

        private func commandName(at location: Int) -> String {
            var stop = location + 1
            while stop < end, Char.isCommandLetter(string.character(at: stop)), string.character(at: stop) != Char.at { stop += 1 }
            return string.substring(with: NSRange(location: location + 1, length: stop - location - 1))
        }

        /// The rules from `index` on, leaving `index` at the first cell, and where the row
        /// starts: there, or at its `\rowcolor`. Nil if one of them is cut short.
        private mutating func leading() -> (rules: [Rule], start: Int)? {
            var rules: [Rule] = []
            var start: Int?
            while true {
                skipBlank()
                guard index < end, string.character(at: index) == Char.backslash else { break }
                let name = commandName(at: index)
                guard let arguments = Self.rules[name] else { break }
                var rule = Rule(name: name, range: NSRange(location: index, length: 0))
                index += 1 + (name as NSString).length
                for argument in arguments {
                    let before = index
                    while index < end, Char.isWhitespace(string.character(at: index)) { index += 1 }
                    let next = index < end ? string.character(at: index) : 0
                    switch argument {
                    case "o" where next == Char.openBracket, "p" where next == Char.openParen:
                        let close = string.range(of: argument == "o" ? "]" : ")", range: NSRange(location: index, length: end - index))
                        guard close.location != NSNotFound else { return nil }
                        index = NSMaxRange(close)
                    case "o", "p":
                        index = before
                    default:
                        guard next == Char.openBrace, let close = LayoutScanner.closingBrace(from: index + 1, in: string, limit: end) else { return nil }
                        if argument == "c" { rule.columns = NSRange(location: index + 1, length: close - index - 1) }
                        index = close + 1
                    }
                }
                rule.range.length = index - rule.range.location
                if name == "rowcolor" {
                    start = start ?? rule.range.location
                } else {
                    rules.append(rule)
                }
            }
            return (rules, start ?? index)
        }

        mutating func rows() -> (rows: [Row], closing: [Rule])? {
            var rows: [Row] = []
            while true {
                guard let (rules, start) = leading() else { return nil }
                guard index < end else {
                    // A \rowcolor with no row to colour.
                    return start == index ? (rows, rules) : nil
                }
                guard let row = row(rules: rules, start: start) else { return nil }
                rows.append(row)
                if row.terminator == nil { return (rows, []) }
            }
        }

        /// One row's cells, from `index` to past the `\\` that ends it.
        private mutating func row(rules: [Rule], start: Int) -> Row? {
            var cells: [Cell] = []
            var column = 0
            var slotStart = index
            /// The first and last things in the cell that aren't spaces or comments.
            var first: Int?
            var last = index
            /// What is open: `}`, `$`, or the name of an environment.
            var open: [String] = []

            func endCell(at stop: Int) -> Bool {
                let slot = NSRange(location: slotStart, length: stop - slotStart)
                let outer: NSRange
                if let first {
                    outer = NSRange(location: first, length: last - first)
                } else {
                    // Between the spaces around an empty cell.
                    let isSpaced = slot.length > 0 && string.character(at: slotStart) == Char.space
                    outer = NSRange(location: slotStart + (isSpaced ? 1 : 0), length: 0)
                }
                guard let cell = Self.cell(slot: slot, outer: outer, column: column, in: string) else { return false }
                cells.append(cell)
                column += cell.span
                return true
            }

            while index < end {
                let c = string.character(at: index)
                let tokenStart = index
                if Char.isWhitespace(c) {
                    index += 1
                    continue
                }
                switch c {
                case Char.percent:
                    skipComment()
                    continue
                case Char.openBrace:
                    open.append("}")
                    index += 1
                case Char.closeBrace:
                    guard open.popLast() == "}" else { return nil }
                    index += 1
                case Char.dollar:
                    if open.last == "$" { open.removeLast() } else { open.append("$") }
                    index += 1
                case Char.ampersand where open.isEmpty:
                    guard endCell(at: index) else { return nil }
                    index += 1
                    slotStart = index
                    first = nil
                    continue
                case Char.ampersand:
                    // In math, or in braces outside another alignment, TeX wouldn't take it.
                    guard open.contains(where: { $0 != "}" && $0 != "$" }) else { return nil }
                    index += 1
                case Char.backslash:
                    let next = index + 1 < end ? string.character(at: index + 1) : 0
                    let name = Char.isCommandLetter(next) && next != Char.at ? commandName(at: index) : ""
                    if open.isEmpty, next == Char.backslash || name == "tabularnewline" {
                        let stop = index
                        index += next == Char.backslash ? 2 : 1 + (name as NSString).length
                        guard readLineBreakOptions(star: next == Char.backslash) else { return nil }
                        guard endCell(at: stop) else { return nil }
                        return Row(rules: rules, start: start, cells: cells, terminator: NSRange(location: stop, length: index - stop))
                    }
                    guard !name.isEmpty else {
                        index = min(index + 2, end)
                        break
                    }
                    if open.isEmpty, Self.opaque.contains(name) { return nil }
                    index += 1 + (name as NSString).length
                    if name == "begin" || name == "end" {
                        while index < end, Char.isWhitespace(string.character(at: index)) { index += 1 }
                        guard index < end, string.character(at: index) == Char.openBrace else { return nil }
                        let close = string.range(of: "}", range: NSRange(location: index, length: end - index))
                        guard close.location != NSNotFound else { return nil }
                        let environment = string.substring(with: NSRange(location: index + 1, length: close.location - index - 1))
                        guard !environment.isEmpty, environment != "}", environment != "$" else { return nil }
                        index = NSMaxRange(close)
                        if name == "begin" {
                            open.append(environment)
                        } else if open.popLast() != environment {
                            return nil
                        }
                    } else if name == "verb" {
                        if index < end, string.character(at: index) == Char.star { index += 1 }
                        guard index < end else { return nil }
                        let close = string.range(of: string.substring(with: NSRange(location: index, length: 1)), range: NSRange(location: index + 1, length: end - index - 1))
                        guard close.location != NSNotFound else { return nil }
                        index = NSMaxRange(close)
                    }
                default:
                    index += 1
                }
                first = first ?? tokenStart
                last = index
            }
            guard open.isEmpty, endCell(at: end) else { return nil }
            return Row(rules: rules, start: start, cells: cells, terminator: nil)
        }

        /// The `*` and `[2pt]` of a `\\`, which TeX also finds on the next line.
        private mutating func readLineBreakOptions(star: Bool) -> Bool {
            func next() -> Int {
                var ahead = self
                ahead.skipBlank()
                return ahead.index
            }
            if star, next() < end, string.character(at: next()) == Char.star {
                index = next() + 1
            }
            guard next() < end, string.character(at: next()) == Char.openBracket else { return true }
            let close = string.range(of: "]", range: NSRange(location: next(), length: end - next()))
            guard close.location != NSNotFound else { return false }
            index = NSMaxRange(close)
            return true
        }

        private static let multicolumn = try! NSRegularExpression(pattern: #"^\\multicolumn\s*\{"#)
        private static let multirow = try! NSRegularExpression(pattern: #"^\\multirow\s*(?:\[[^\]]*\])?\s*\{"#)

        /// A cell, looking inside its `\multicolumn` and `\multirow`.
        private static func cell(slot: NSRange, outer: NSRange, column: Int, in string: NSString) -> Cell? {
            var cell = Cell(slot: slot, outer: outer, content: outer, column: column)
            func wrapped(_ pattern: NSRegularExpression) -> (number: String, text: NSRange)? {
                guard let match = pattern.firstMatch(in: string as String, options: .anchored, range: cell.content) else { return nil }
                let limit = NSMaxRange(cell.content)
                var groups: [NSRange] = []
                var start = NSMaxRange(match.range)
                while groups.count < 3, let close = LayoutScanner.closingBrace(from: start, in: string, limit: limit) {
                    groups.append(NSRange(location: start, length: close - start))
                    start = close + 1
                    // \multirow has optional arguments in between, which leave it as it is.
                    while groups.count < 3, start < limit, Char.isWhitespace(string.character(at: start)) { start += 1 }
                    guard groups.count < 3 else { break }
                    guard start < limit, string.character(at: start) == Char.openBrace else { break }
                    start += 1
                }
                guard let first = groups.first else { return nil }
                let text = groups.count == 3 && start == limit ? trimmed(groups[2], in: string) : cell.content
                return (string.substring(with: first).trimmingCharacters(in: .whitespaces), text)
            }
            if string.substring(with: outer).hasPrefix("\\multicolumn") {
                guard let (number, text) = wrapped(multicolumn), let span = Int(number), span > 0 else { return nil }
                cell.span = span
                cell.content = text
            }
            let text = string.substring(with: cell.content)
            if text.contains("\\multirow") {
                cell.rows = nil
                if let (number, inner) = wrapped(multirow), let count = Int(number), count != 0 {
                    cell.rows = count
                    cell.content = inner
                }
            }
            return cell
        }

        private static func trimmed(_ range: NSRange, in string: NSString) -> NSRange {
            // A comment in there is left alone.
            guard !string.substring(with: range).contains("%") else { return range }
            var start = range.location
            var stop = NSMaxRange(range)
            while start < stop, Char.isWhitespace(string.character(at: start)) { start += 1 }
            while stop > start, Char.isWhitespace(string.character(at: stop - 1)),
                  stop - 2 < start || string.character(at: stop - 2) != Char.backslash { stop -= 1 }
            return NSRange(location: start, length: stop - start)
        }
    }

    // MARK: - Cells

    /// The index in its row of the cell that takes up `column`; nil past the end of a short row.
    func cellIndex(row: Int, column: Int) -> Int? {
        rows[row].cells.firstIndex { $0.column <= column && column < $0.column + $0.span }
    }

    func text(row: Int, column: Int) -> String {
        guard let index = cellIndex(row: row, column: column) else { return "" }
        return string.substring(with: rows[row].cells[index].content)
    }

    /// Every cell as written, for telling whether an operation did what it should.
    private var texts: [[String]] {
        rows.map { row in row.cells.map { string.substring(with: $0.outer) } }
    }

    /// The source with a cell's text set to `text`, which `TableCellText` has made safe.
    func settingText(_ text: String, row: Int, column: Int) -> String? {
        var text = text
        let index = cellIndex(row: row, column: column)
        var expected = texts
        var edit: TableEdit
        if let index {
            let cell = rows[row].cells[index]
            if cell.column == 0, cell.outer == cell.content, text.hasPrefix("[") || text.hasPrefix("*") {
                // After a \\ these would belong to it.
                text = "{" + text.prefix(1) + "}" + text.dropFirst()
            }
            if text.isEmpty, cell.outer == cell.content, rows[row].cells.count == 1, rows[row].terminator == nil {
                // Or there would be no row.
                text = "{}"
            }
            edit = TableEdit(range: cell.content, text: text)
            let outer = string.substring(with: cell.outer) as NSString
            expected[row][index] = outer.replacingCharacters(in: NSRange(location: cell.content.location - cell.outer.location, length: cell.content.length), with: text)
        } else {
            let missing = column - rows[row].columnCount
            guard missing >= 0, let last = rows[row].cells.last else { return nil }
            edit = TableEdit(range: NSRange(location: NSMaxRange(last.outer), length: 0), text: String(repeating: " &", count: missing + 1) + " " + text)
            expected[row] += Array(repeating: "", count: missing) + [text]
        }
        // Apart from what is beside it: `\hline& b`, `a&&b`.
        if !edit.text.isEmpty {
            let end = NSMaxRange(edit.range)
            if edit.range.location > 0, edit.range.length == 0, !edit.text.hasPrefix(" ") {
                let previous = string.character(at: edit.range.location - 1)
                if previous != Char.openBrace, !Char.isWhitespace(previous) { edit.text = " " + edit.text }
            }
            if edit.range.length == 0, end < string.length {
                let next = string.character(at: end)
                if next == Char.ampersand || next == Char.backslash || next == Char.percent { edit.text += " " }
            }
        }
        return applying([edit], expecting: expected, columns: nil)
    }

    // MARK: - Rows

    private var newline: String { source.contains("\r\n") ? "\r\n" : "\n" }

    /// Whether there's a line between every two rows, which a new row then gets as well.
    private var isRuled: Bool {
        let between = rows.dropFirst().allSatisfy { row in row.rules.contains { $0.name == "hline" } }
        let around = rows[0].rules.contains { $0.name == "hline" } && closingRules.contains { $0.name == "hline" }
        return between && (rows.count > 2 || around)
    }

    /// Whether a `\multirow` reaches across the boundary above `row`, or might.
    private func isJoined(above row: Int) -> Bool {
        for (index, other) in rows.enumerated() {
            for cell in other.cells {
                guard let count = cell.rows else { return true }
                let covered = count > 0 ? index..<(index + count) : (index + count + 1)..<(index + 1)
                if covered.count > 1, covered.contains(row), covered.contains(row - 1) { return true }
            }
        }
        return false
    }

    /// The source with an empty row added above `row`, or below the last one.
    func insertingRow(at row: Int) -> String? {
        guard (0...rows.count).contains(row), row == 0 || row == rows.count || !isJoined(above: row) else { return nil }
        let isInline = !string.substring(with: body).contains("\n")
        let model = rows[min(row, rows.count - 1)]
        let count = max(spec?.count ?? model.columnCount, 1)
        let cells = count == 1 ? "{} \\\\" : Array(repeating: "&", count: count - 1).joined(separator: " ") + " \\\\"
        let separator = isInline ? " " : newline + indent(of: model)
        let rule = isRuled ? "\\hline" + separator : ""
        var expected = texts
        expected.insert(count == 1 ? ["{}"] : Array(repeating: "", count: count), at: row)

        if row == 0 {
            return applying([TableEdit(range: NSRange(location: rows[0].start, length: 0), text: cells + separator + rule)], expecting: expected, columns: nil)
        }
        let previous = rows[row - 1]
        guard previous.terminator != nil else {
            // The last row ended with the table; now it ends with \\.
            let contentEnd = NSMaxRange(previous.cells.last!.outer)
            let rest = string.substring(with: NSRange(location: contentEnd, length: NSMaxRange(body) - contentEnd)) as NSString
            var kept = rest.length
            while kept > 0, Char.isWhitespace(rest.character(at: kept - 1)) { kept -= 1 }
            return applying([
                TableEdit(range: NSRange(location: contentEnd, length: 0), text: " \\\\"),
                TableEdit(range: NSRange(location: contentEnd + kept, length: 0), text: separator + rule + cells),
            ], expecting: expected, columns: nil)
        }
        // After a comment beside the \\, which is about the row it follows.
        var location = previous.end
        var ahead = location
        while ahead < NSMaxRange(body), string.character(at: ahead) == Char.space || string.character(at: ahead) == Char.tab { ahead += 1 }
        if ahead < NSMaxRange(body), string.character(at: ahead) == Char.percent {
            while ahead < NSMaxRange(body), string.character(at: ahead) != Char.newline { ahead += 1 }
            location = ahead
        }
        return applying([TableEdit(range: NSRange(location: location, length: 0), text: separator + rule + cells)], expecting: expected, columns: nil)
    }

    private func indent(of row: Row) -> String {
        let line = string.lineRange(for: NSRange(location: row.start, length: 0))
        let start = max(line.location, body.location)
        let before = string.substring(with: NSRange(location: start, length: max(row.start - start, 0)))
        return String(before.prefix { $0 == " " || $0 == "\t" })
    }

    func deletingRow(_ row: Int) -> String? {
        guard rows.indices.contains(row), rows.count > 1, !isJoined(above: row), !isJoined(above: row + 1),
              rows[row].cells.allSatisfy({ $0.rows == 1 }) else { return nil }
        let deleted = rows[row]
        var start = deleted.start
        var end = deleted.terminator == nil ? NSMaxRange(deleted.cells.last!.outer) : deleted.end
        let limit = NSMaxRange(body)
        func isBlank(_ c: unichar) -> Bool { c == Char.space || c == Char.tab }
        // With the line it was on, if nothing else is on it.
        var before = start
        while before > body.location, isBlank(string.character(at: before - 1)) { before -= 1 }
        var after = end
        while after < limit, isBlank(string.character(at: after)) || string.character(at: after) == Char.carriageReturn { after += 1 }
        let startsLine = before == body.location || string.character(at: before - 1) == Char.newline
        let endsLine = after == limit || string.character(at: after) == Char.newline
        if startsLine, endsLine {
            start = before
            end = after
            if after < limit { end += 1 }
        } else if startsLine || !endsLine {
            end = after
        }
        var edits = [TableEdit(range: NSRange(location: start, length: end - start), text: "")]
        // Of the lines above and below it, one stays.
        let below = row + 1 < rows.count ? rows[row + 1].rules : closingRules
        if let upper = deleted.rules.last, upper.name == "hline", let lower = below.first, lower.name == "hline",
           deleted.rules.filter({ $0.name == "hline" }).count == 1 || below.filter({ $0.name == "hline" }).count == 1 {
            var ruleEnd = NSMaxRange(lower.range)
            var ruleStart = lower.range.location
            while ruleStart > end, isBlank(string.character(at: ruleStart - 1)) { ruleStart -= 1 }
            while ruleEnd < limit, isBlank(string.character(at: ruleEnd)) { ruleEnd += 1 }
            let isLine = ruleStart == 0 || ruleStart == end || string.character(at: ruleStart - 1) == Char.newline
            if isLine, ruleEnd < limit, string.character(at: ruleEnd) == Char.newline { ruleEnd += 1 } else { ruleStart = lower.range.location; ruleEnd = NSMaxRange(lower.range) }
            edits.append(TableEdit(range: NSRange(location: ruleStart, length: ruleEnd - ruleStart), text: ""))
        }
        var expected = texts
        expected.remove(at: row)
        return applying(edits, expecting: expected, columns: nil)
    }

    // MARK: - Columns

    /// Whether the columns can change at all: the specification was read, and no row has more
    /// cells than it or a rule that draws each column by itself.
    private var canChangeColumns: Bool {
        guard let spec, spec.count > 0, rows.allSatisfy({ $0.columnCount <= spec.count }) else { return false }
        return !(closingRules + rows.flatMap(\.rules)).contains { $0.name == "hhline" }
    }

    /// The source with an empty column added before `column`, or after the last one.
    func insertingColumn(at column: Int) -> String? {
        guard canChangeColumns, let spec, (0...spec.count).contains(column), let newSpec = spec.inserting(at: column) else { return nil }
        var edits = [TableEdit(range: specRange, text: newSpec)]
        var expected = texts
        for (index, row) in rows.enumerated() where row.columnCount >= column {
            if column == 0 {
                edits.append(TableEdit(range: NSRange(location: row.cells[0].outer.location, length: 0), text: "& "))
                expected[index].insert("", at: 0)
                continue
            }
            guard let position = row.cells.firstIndex(where: { $0.column + $0.span == column }) else { return nil }
            edits.append(TableEdit(range: NSRange(location: NSMaxRange(row.cells[position].outer), length: 0), text: " & "))
            expected[index].insert("", at: position + 1)
        }
        guard let rules = movedRules({ first, last in (first > column ? first + 1 : first, last > column ? last + 1 : last) }) else { return nil }
        return applying(edits + rules, expecting: expected, columns: spec.count + 1)
    }

    func deletingColumn(_ column: Int) -> String? {
        guard canChangeColumns, let spec, spec.count > 1, (0..<spec.count).contains(column), let newSpec = spec.deleting(column) else { return nil }
        var edits = [TableEdit(range: specRange, text: newSpec)]
        var expected = texts
        for (index, row) in rows.enumerated() where row.columnCount > column {
            guard let position = cellIndex(row: index, column: column), row.cells[position].span == 1, row.cells[position].rows == 1 else { return nil }
            let cell = row.cells[position]
            if position > 0 {
                // From the & before it. A comment after it stays.
                let trailing = NSRange(location: NSMaxRange(cell.outer), length: NSMaxRange(cell.slot) - NSMaxRange(cell.outer))
                let isLast = position == row.cells.count - 1 && row.terminator == nil
                let keepsTrailing = isLast || string.substring(with: trailing).contains("%") || string.substring(with: trailing).contains("\n")
                let leading = string.substring(with: NSRange(location: cell.slot.location, length: cell.outer.location - cell.slot.location))
                let end = keepsTrailing ? NSMaxRange(cell.outer) : NSMaxRange(cell.slot)
                if leading.contains("%") {
                    edits.append(TableEdit(range: NSRange(location: cell.slot.location - 1, length: 1), text: ""))
                    edits.append(TableEdit(range: NSRange(location: cell.outer.location, length: end - cell.outer.location), text: ""))
                } else {
                    edits.append(TableEdit(range: NSRange(location: cell.slot.location - 1, length: end - cell.slot.location + 1), text: ""))
                }
            } else if row.cells.count > 1 {
                // To the next cell; comments on the way stay.
                let separator = NSMaxRange(cell.slot)
                let trailing = string.substring(with: NSRange(location: NSMaxRange(cell.outer), length: separator - NSMaxRange(cell.outer)))
                let isPlain = trailing.allSatisfy { $0 == " " }
                edits.append(TableEdit(range: NSRange(location: cell.outer.location, length: (isPlain ? separator : NSMaxRange(cell.outer)) - cell.outer.location), text: ""))
                var end = separator + 1
                while end < row.cells[1].outer.location, string.character(at: end) == Char.space { end += 1 }
                edits.append(TableEdit(range: NSRange(location: separator, length: end - separator), text: ""))
            } else {
                // A row that is only this cell keeps its place, empty.
                edits.append(TableEdit(range: cell.outer, text: "{}"))
                expected[index][position] = "{}"
                continue
            }
            expected[index].remove(at: position)
        }
        let number = column + 1
        guard let rules = movedRules({ first, last in (first > number ? first - 1 : first, last >= number ? last - 1 : last) }) else { return nil }
        return applying(edits + rules, expecting: expected, columns: spec.count - 1)
    }

    /// Edits that renumber the columns of `\cline` and `\cmidrule`, and take out those with no
    /// column left.
    private func movedRules(_ move: (Int, Int) -> (Int, Int)) -> [TableEdit]? {
        var edits: [TableEdit] = []
        for rule in closingRules + rows.flatMap(\.rules) {
            guard let columns = rule.columns else { continue }
            let text = string.substring(with: columns)
            let ends = text.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard let first = ends.first ?? nil, let last = ends.last ?? nil, ends.count <= 2 else { return nil }
            let moved = move(first, last)
            if moved.0 > moved.1 {
                edits.append(TableEdit(range: rule.range, text: ""))
            } else if moved != (first, last) {
                edits.append(TableEdit(range: columns, text: "\(moved.0)-\(moved.1)"))
            }
        }
        return edits
    }

    // MARK: - Alignment

    func alignment(ofColumn column: Int) -> TableAlignment? {
        spec?.alignment(of: column)
    }

    func settingAlignment(_ alignment: TableAlignment, ofColumn column: Int) -> String? {
        guard let spec, let newSpec = spec.aligning(column, alignment, in: environment) else { return nil }
        return applying([TableEdit(range: specRange, text: newSpec)], expecting: texts, columns: spec.count)
    }

    // MARK: - Changing

    /// The source with `edits` made, if what comes out reads back as `expected`.
    private func applying(_ edits: [TableEdit], expecting expected: [[String]], columns: Int?) -> String? {
        let result = NSMutableString(string: source)
        for edit in edits.enumerated().sorted(by: {
            $0.element.range.location != $1.element.range.location ? $0.element.range.location > $1.element.range.location : $0.offset > $1.offset
        }).map(\.element) {
            result.replaceCharacters(in: edit.range, with: edit.text)
        }
        guard let read = TableSource(result as String), read.texts == expected, read.spec?.count == columns ?? spec?.count else { return nil }
        return result as String
    }
}

// MARK: - Column specifications

/// What is between the braces of `\begin{tabular}{|l|*{3}{c}|p{3cm}|}`.
nonisolated struct TableColumnSpec {
    private enum Kind: Equatable {
        case column
        /// `*{3}{c}`, and what it stands for.
        case repeated(String)
        /// A `|`.
        case rule
        /// `@{…}` and `!{…}`.
        case between
    }

    private struct Item {
        var kind: Kind
        /// All of it, with a column's `>{…}` and `<{…}`.
        var range: NSRange
        /// The column itself: `c`, `p{3cm}`.
        var core: NSRange
        /// What is in its `>{…}`.
        var before: NSRange?
        var count = 0
    }

    let text: String
    let count: Int
    private let items: [Item]
    private var string: NSString { text as NSString }

    init?(_ text: String) {
        let string = text as NSString
        let length = string.length
        // A macro's name could stand for any columns; a comment would hide some.
        guard !text.contains("%") else { return nil }
        var items: [Item] = []
        var index = 0
        func skipSpace() {
            while index < length, Char.isWhitespace(string.character(at: index)) { index += 1 }
        }
        func group() -> NSRange? {
            skipSpace()
            guard index < length, string.character(at: index) == Char.openBrace,
                  let close = LayoutScanner.closingBrace(from: index + 1, in: string, limit: length) else { return nil }
            defer { index = close + 1 }
            return NSRange(location: index + 1, length: close - index - 1)
        }
        var pending: (start: Int, text: NSRange)?
        while true {
            skipSpace()
            guard index < length else { break }
            let start = index
            let character = string.character(at: index)
            index += 1
            switch character {
            case 0x7C: // |
                guard pending == nil else { return nil }
                items.append(Item(kind: .rule, range: NSRange(location: start, length: 1), core: NSRange(location: start, length: 1)))
            case Char.at, 0x21: // @{…} !{…}
                guard pending == nil, group() != nil else { return nil }
                items.append(Item(kind: .between, range: NSRange(location: start, length: index - start), core: NSRange(location: start, length: index - start)))
            case 0x3E: // >{…}
                guard pending == nil, let text = group() else { return nil }
                pending = (start, text)
            case 0x3C: // <{…}
                guard pending == nil, let last = items.indices.last, items[last].kind == .column, group() != nil else { return nil }
                items[last].range.length = index - items[last].range.location
            case Char.star:
                guard pending == nil, let number = group(), let inner = group(),
                      let times = Int(string.substring(with: number).trimmingCharacters(in: .whitespaces)), (1...200).contains(times),
                      let repeated = TableColumnSpec(string.substring(with: inner)) else { return nil }
                let range = NSRange(location: start, length: index - start)
                items.append(Item(kind: .repeated(String(repeating: repeated.text, count: times)), range: range, core: range, count: times * repeated.count))
            default:
                guard Char.isCommandLetter(character) else { return nil }
                if character != 0x6C, character != 0x63, character != 0x72 { // l c r
                    // p{3cm}, w{c}{2cm}, S[table-format=2.1] and columns the document defines.
                    while index < length, [Char.openBrace, Char.openBracket].contains(string.character(at: index)) {
                        if string.character(at: index) == Char.openBrace {
                            guard group() != nil else { return nil }
                        } else {
                            let close = string.range(of: "]", range: NSRange(location: index, length: length - index))
                            guard close.location != NSNotFound else { return nil }
                            index = NSMaxRange(close)
                        }
                    }
                }
                let core = NSRange(location: start, length: index - start)
                let from = pending?.start ?? start
                items.append(Item(kind: .column, range: NSRange(location: from, length: index - from), core: core, before: pending?.text, count: 1))
                pending = nil
            }
        }
        guard pending == nil else { return nil }
        self.text = text
        self.items = items
        count = items.reduce(0) { $0 + $1.count }
    }

    /// The item holding `column`, in a specification where it's written out by itself.
    private func writtenOut(_ column: Int) -> (spec: TableColumnSpec, item: Int)? {
        var first = 0
        for (index, item) in items.enumerated() {
            if column < first + item.count {
                guard case .repeated(let expansion) = item.kind else { return (self, index) }
                return TableColumnSpec(string.replacingCharacters(in: item.range, with: expansion))?.writtenOut(column)
            }
            first += item.count
        }
        return nil
    }

    private func isRule(_ index: Int) -> Bool {
        items.indices.contains(index) && items[index].kind == .rule
    }

    /// Adds a column like its neighbour, with lines if that has them on both sides.
    func inserting(at column: Int) -> String? {
        guard let (spec, item) = writtenOut(max(column - 1, 0)) else { return nil }
        let neighbour = spec.items[item]
        let isBoxed = spec.isRule(item - 1) && spec.isRule(item + 1)
        let isLast = column == count
        let core = spec.string.substring(with: neighbour.core)
        var location = neighbour.range.location
        if column > 0 {
            location = NSMaxRange(spec.isRule(item + 1) && (isBoxed || !isLast) ? spec.items[item + 1].range : neighbour.range)
        }
        let text = core + (isBoxed ? "|" : "")
        return spec.string.replacingCharacters(in: NSRange(location: location, length: 0), with: text)
    }

    func deleting(_ column: Int) -> String? {
        guard count > 1, let (spec, item) = writtenOut(column) else { return nil }
        var range = spec.items[item].range
        if spec.isRule(item + 1), spec.isRule(item - 1) || column == 0 {
            range.length = NSMaxRange(spec.items[item + 1].range) - range.location
        } else if spec.isRule(item - 1), column == count - 1 {
            let start = spec.items[item - 1].range.location
            range = NSRange(location: start, length: NSMaxRange(range) - start)
        }
        return spec.string.replacingCharacters(in: range, with: "")
    }

    private static let declarations = try! NSRegularExpression(pattern: #"^\s*\\(raggedright|centering|raggedleft)\s*(?:\\arraybackslash)?\s*$"#)

    func alignment(of column: Int) -> TableAlignment? {
        guard let (spec, index) = writtenOut(column) else { return nil }
        let item = spec.items[index]
        if let before = item.before {
            let text = spec.string.substring(with: before)
            for (alignment, name) in [(TableAlignment.left, "\\raggedright"), (.center, "\\centering"), (.right, "\\raggedleft")] where text.contains(name) {
                return alignment
            }
        }
        switch spec.string.substring(with: item.core).prefix(1) {
        case "l", "L", "p", "m", "b", "X": return .left
        case "c", "C": return .center
        case "r", "R": return .right
        default: return nil
        }
    }

    /// Nil for columns set some other way, such as `S` or one the document defines.
    func aligning(_ column: Int, _ alignment: TableAlignment, in environment: String) -> String? {
        guard let (spec, index) = writtenOut(column) else { return nil }
        let item = spec.items[index]
        let core = spec.string.substring(with: item.core)
        if ["l", "c", "r"].contains(core) {
            return spec.string.replacingCharacters(in: item.core, with: alignment.letter)
        }
        if environment == "tabulary", ["L", "C", "R", "J"].contains(core) {
            return spec.string.replacingCharacters(in: item.core, with: alignment.letter.uppercased())
        }
        // >{…} needs the array package, which these show is there.
        guard ["p", "m", "b", "X"].contains(core.prefix(1)), core.count > 1 || environment == "tabularx",
              environment != "tabular" && environment != "tabular*" || spec.text.contains(">") || ["m", "b"].contains(core.prefix(1)) else { return nil }
        if let before = item.before {
            let old = spec.string.substring(with: before)
            guard Self.declarations.firstMatch(in: old, range: NSRange(location: 0, length: (old as NSString).length)) != nil else { return nil }
            return spec.string.replacingCharacters(in: before, with: alignment.declaration)
        }
        return spec.string.replacingCharacters(in: NSRange(location: item.core.location, length: 0), with: ">{" + alignment.declaration + "}")
    }
}

// MARK: - What is typed

/// Makes what is typed in a cell safe to put in the table.
nonisolated enum TableCellText {
    /// The source for `typed`: with `&` and `%` escaped where they would end the cell or hide
    /// the rest of it, and a top-level `\\` a break within the cell. Nil while something in it
    /// is still open, such as `\textbf{`. With `completes`, what is open is closed instead.
    static func source(for typed: String, allowsLineBreaks: Bool, completes: Bool = false) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !allowsLineBreaks {
            text = text.components(separatedBy: .newlines).joined(separator: " ")
        }
        let string = text as NSString
        let length = string.length
        var output = ""
        var open: [String] = []
        var index = 0
        func copy(_ count: Int) {
            output += string.substring(with: NSRange(location: index, length: min(count, length - index)))
            index = min(index + count, length)
        }
        while index < length {
            let c = string.character(at: index)
            switch c {
            case Char.openBrace:
                open.append("}")
                copy(1)
            case Char.closeBrace:
                if open.last == "}" {
                    open.removeLast()
                    copy(1)
                } else {
                    guard completes else { return nil }
                    index += 1
                }
            case Char.dollar:
                if open.last == "$" { open.removeLast() } else { open.append("$") }
                copy(1)
            case Char.ampersand where !open.contains(where: { $0 != "}" && $0 != "$" }):
                output += "\\&"
                index += 1
            case Char.percent:
                let rest = string.range(of: "\n", range: NSRange(location: index, length: length - index))
                if rest.location == NSNotFound {
                    output += "\\%"
                    index += 1
                } else {
                    copy(NSMaxRange(rest) - index)
                }
            case Char.backslash:
                guard index + 1 < length else {
                    guard completes else { return nil }
                    index += 1
                    continue
                }
                let next = string.character(at: index + 1)
                guard Char.isCommandLetter(next), next != Char.at else {
                    if next == Char.backslash, open.isEmpty {
                        output += "\\newline "
                        index += 2
                    } else {
                        copy(2)
                    }
                    continue
                }
                var stop = index + 1
                while stop < length, Char.isCommandLetter(string.character(at: stop)), string.character(at: stop) != Char.at { stop += 1 }
                let name = string.substring(with: NSRange(location: index + 1, length: stop - index - 1))
                if name == "begin" || name == "end" {
                    guard stop < length, string.character(at: stop) == Char.openBrace,
                          case let close = string.range(of: "}", range: NSRange(location: stop, length: length - stop)), close.location != NSNotFound else {
                        guard completes else { return nil }
                        index = stop
                        continue
                    }
                    let environment = string.substring(with: NSRange(location: stop + 1, length: close.location - stop - 1))
                    if name == "begin" {
                        open.append(environment)
                        copy(NSMaxRange(close) - index)
                    } else if open.last == environment {
                        open.removeLast()
                        copy(NSMaxRange(close) - index)
                    } else {
                        guard completes else { return nil }
                        index = NSMaxRange(close)
                    }
                } else if name == "verb" {
                    if stop < length, string.character(at: stop) == Char.star { stop += 1 }
                    guard stop < length, case let close = string.range(of: string.substring(with: NSRange(location: stop, length: 1)), range: NSRange(location: stop + 1, length: length - stop - 1)),
                          close.location != NSNotFound else {
                        guard completes else { return nil }
                        index = length
                        continue
                    }
                    copy(NSMaxRange(close) - index)
                } else {
                    copy(stop - index)
                }
            default:
                // Whole characters, so none is cut in two.
                copy(string.rangeOfComposedCharacterSequence(at: index).upperBound - index)
            }
        }
        if !open.isEmpty {
            guard completes else { return nil }
            for closer in open.reversed() {
                output += closer == "}" || closer == "$" ? closer : "\\end{\(closer)}"
            }
        }
        return output
    }
}
