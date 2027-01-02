//
//  PreambleDraft.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// A change to a preamble, worked out on a copy as small edits in order. Each edit's range
/// is right once the ones before it are made, so the editor can make them one by one.
nonisolated struct PreambleDraft: Sendable {
    struct Edit: Hashable, Sendable {
        var range: NSRange
        var text: String
        /// What the range held, to check before writing.
        var original: String
    }

    private(set) var preamble: Preamble
    private(set) var edits: [Edit] = []

    init(_ preamble: Preamble) {
        self.preamble = preamble
    }

    init(_ text: String) {
        preamble = Preamble(text)
    }

    var text: String { preamble.text }

    mutating func replace(_ range: NSRange, with text: String) {
        let original = preamble.substring(range)
        guard original != text else { return }
        edits.append(Edit(range: range, text: text, original: original))
        preamble = Preamble(preamble.string.replacingCharacters(in: range, with: text))
    }

    // MARK: - Options

    /// Adds an option, or changes the value of the one that counts: the last. Returns false,
    /// leaving everything as it was, if the list can't be taken apart safely.
    @discardableResult
    mutating func setOption(_ key: String, to value: String?, statement index: Int, slot: Int) -> Bool {
        guard let options = preamble.options(in: preamble.statements[index].argument(slot)) else { return false }
        if let existing = options.last(where: { $0.key == key }) {
            if let value {
                if let range = existing.valueRange {
                    replace(range, with: value)
                } else {
                    replace(NSRange(location: NSMaxRange(existing.range), length: 0), with: "=" + value)
                }
            } else if existing.value != nil {
                replace(existing.range, with: key)
            }
            return true
        }
        return addOption(value.map { "\(key)=\($0)" } ?? key, statement: index, slot: slot)
    }

    @discardableResult
    mutating func addOption(_ option: String, statement index: Int, slot: Int) -> Bool {
        let statement = preamble.statements[index]
        guard let argument = statement.argument(slot) else {
            replace(NSRange(location: statement.nameEnd, length: 0), with: "[\(option)]")
            return true
        }
        guard let options = preamble.options(in: argument) else { return false }
        let string = preamble.string
        guard let last = options.last else {
            let isBlank = preamble.substring(argument.content).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            replace(isBlank ? argument.content : NSRange(location: argument.content.location, length: 0), with: option)
            return true
        }
        let end = NSMaxRange(last.range)
        let line = string.lineRange(for: NSRange(location: last.range.location, length: 0))
        let indent = string.substring(with: NSRange(location: line.location, length: last.range.location - line.location))
        guard line.location > argument.content.location, indent.allSatisfy(\.isWhitespace) else {
            replace(NSRange(location: end, length: 0), with: ", " + option)
            return true
        }
        // One option to a line: a line of its own, after the last one's comment.
        let lineContentEnd = NSMaxRange(string.lineRange(for: NSRange(location: end, length: 0)))
        guard lineContentEnd <= NSMaxRange(argument.content) else {
            replace(NSRange(location: end, length: 0), with: "," + preamble.lineBreak + indent + option)
            return true
        }
        var comma = end
        while comma < NSMaxRange(argument.content), string.character(at: comma) == 32 { comma += 1 }
        let hasComma = string.character(at: comma) == 44
        replace(NSRange(location: lineContentEnd, length: 0), with: indent + option + (hasComma ? "," : "") + preamble.lineBreak)
        if !hasComma {
            replace(NSRange(location: end, length: 0), with: ",")
        }
        return true
    }

    /// Takes out every option in `keys`, and the brackets when nothing is left in them.
    @discardableResult
    mutating func removeOptions(_ keys: Set<String>, statement index: Int, slot: Int) -> Bool {
        while true {
            guard let options = preamble.options(in: preamble.statements[index].argument(slot)) else { return false }
            guard let position = options.lastIndex(where: { keys.contains($0.key) }) else { return true }
            removeItem(position, of: options, in: preamble.statements[index].argument(slot)!, deletesEmpty: preamble.statements[index].command.hasSuffix("package") || preamble.statements[index].command == "documentclass")
        }
    }

    private mutating func removeItem(_ position: Int, of options: [PreambleOption], in argument: PreambleArgument, deletesEmpty: Bool) {
        let string = preamble.string
        if options.count == 1, !preamble.hasComment(in: argument) {
            replace(deletesEmpty ? argument.range : argument.content, with: "")
            return
        }
        let item = options[position].range
        let limit = NSMaxRange(argument.content)
        var end = NSMaxRange(item)
        while end < limit, string.character(at: end) == 32 || string.character(at: end) == 9 { end += 1 }
        let hasComma = end < limit && string.character(at: end) == 44
        if hasComma {
            end += 1
            while end < limit, string.character(at: end) == 32 || string.character(at: end) == 9 { end += 1 }
        } else {
            end = NSMaxRange(item)
        }
        var start = item.location
        let line = string.lineRange(for: NSRange(location: start, length: 0))
        let before = string.substring(with: NSRange(location: line.location, length: start - line.location))
        let isFirstOnLine = before.allSatisfy(\.isWhitespace) && line.location >= argument.content.location
        if isFirstOnLine, end < limit, Preamble.isSpace(string.character(at: end)) {
            // The whole line.
            replace(NSRange(location: line.location, length: NSMaxRange(string.lineRange(for: NSRange(location: end, length: 0))) - line.location), with: "")
            return
        }
        if !hasComma, position > 0 {
            // The last one, with the comma before it.
            let previous = NSMaxRange(options[position - 1].range)
            let between = string.substring(with: NSRange(location: previous, length: start - previous))
            if !between.contains("%") { start = previous }
        }
        replace(NSRange(location: start, length: end - start), with: "")
    }

    // MARK: - Lines

    /// Removes a command, with its line and the comment after it when it has the line to itself.
    mutating func removeStatement(_ index: Int) {
        let string = preamble.string
        let range = preamble.statements[index].range
        var lines = string.lineRange(for: range)
        let before = string.substring(with: NSRange(location: lines.location, length: range.location - lines.location))
        let after = string.substring(with: NSRange(location: NSMaxRange(range), length: NSMaxRange(lines) - NSMaxRange(range))).trimmingCharacters(in: .whitespacesAndNewlines)
        guard before.allSatisfy(\.isWhitespace), after.isEmpty || after.hasPrefix("%") else {
            replace(range, with: "")
            return
        }
        // Not two blank lines where the line stood between two.
        func isBlank(_ line: NSRange) -> Bool { line.length > 0 && string.substring(with: line).allSatisfy(\.isWhitespace) }
        if lines.location > 0, NSMaxRange(lines) < string.length {
            let next = string.lineRange(for: NSRange(location: NSMaxRange(lines), length: 0))
            if isBlank(string.lineRange(for: NSRange(location: lines.location - 1, length: 0))), isBlank(next) {
                lines.length += next.length
            }
        }
        replace(lines, with: "")
    }

    /// The start of the line after `location`, past anything the line opens that closes later.
    func nextLine(after location: Int) -> Int {
        let string = preamble.string
        let limit = preamble.end ?? string.length
        var point = location
        while true {
            point = NSMaxRange(string.lineRange(for: NSRange(location: min(point, string.length), length: 0)))
            if point >= limit { return limit }
            let holders = preamble.statements.map(\.range) + preamble.blocks
            guard let holder = holders.first(where: { $0.location < point && NSMaxRange($0) > point }) else { return point }
            point = NSMaxRange(holder)
        }
    }

    /// Puts whole lines at `point`, the start of a line or `\begin{document}`.
    mutating func insertLines(_ lines: [String], at point: Int) {
        let string = preamble.string
        let lineBreak = preamble.lineBreak
        let atLineStart = point == 0 || [10, 13].contains(string.character(at: point - 1))
        replace(NSRange(location: point, length: 0), with: (atLineStart ? "" : lineBreak) + lines.joined(separator: lineBreak) + lineBreak)
    }

    /// Where settings that nothing else belongs with go: the end of the preamble, before the
    /// blank line above `\begin{document}`.
    var endOfSettings: Int {
        let string = preamble.string
        var point = preamble.end ?? string.length
        guard point > 0 else { return 0 }
        let line = string.lineRange(for: NSRange(location: point, length: 0))
        guard line.location < point || point == line.location else { return point }
        point = line.location
        if string.substring(with: NSRange(location: point, length: (preamble.end ?? string.length) - point)).contains(where: { !$0.isWhitespace }) {
            return preamble.end ?? string.length
        }
        while point > 0 {
            let previous = string.lineRange(for: NSRange(location: point - 1, length: 0))
            guard string.substring(with: previous).allSatisfy(\.isWhitespace), !(preamble.statements.map(\.range) + preamble.blocks).contains(where: { NSLocationInRange(previous.location, $0) && $0.location < previous.location }) else { break }
            point = previous.location
        }
        return point
    }

    mutating func insertSettings(_ lines: [String]) {
        insertLines(lines, at: endOfSettings)
    }

    // MARK: - Packages

    /// Where packages that need to come late go, after all others: hyperref, then those
    /// that build on it, and cleveref last.
    static let lateness: [String: Int] = [
        "hyperref": 10, "bookmark": 11, "hypcap": 12, "hyperxmp": 12, "glossaries": 13, "glossaries-extra": 13, "cleveref": 20,
    ]

    /// Packages that stop with an error unless another is loaded first.
    static let needs: [String: String] = ["hypcap": "hyperref", "hyperxmp": "hyperref"]

    /// Packages that redefine what the maths packages define, and must come after them.
    static let mathFonts: Set<String> = [
        "newtxmath", "newpxmath", "mathptmx", "mathpazo", "libertinust1math", "stix2", "kpfonts", "fourier", "cmbright", "unicode-math", "eulervm", "arevmath",
    ]
    static let mathPackages: Set<String> = ["amsmath", "amssymb", "amsfonts", "amsthm", "mathtools", "mathrsfs", "bm", "physics"]

    /// Commands that set a package up, which stay beside it.
    static let setupCommands: [String: String] = [
        "graphicspath": "graphicx", "usetikzlibrary": "tikz", "tikzset": "tikz", "pgfplotsset": "pgfplots", "usepgfplotslibrary": "pgfplots",
        "sisetup": "siunitx", "DeclareSIUnit": "siunitx", "hypersetup": "hyperref", "captionsetup": "caption", "setlist": "enumitem",
        "geometry": "geometry", "lstset": "listings", "lstdefinestyle": "listings", "lstdefinelanguage": "listings", "setminted": "minted", "usemintedstyle": "minted",
        "tcbuselibrary": "tcolorbox", "tcbset": "tcolorbox", "addbibresource": "biblatex", "sethlcolor": "soul", "crefname": "cleveref", "Crefname": "cleveref",
        "crefformat": "cleveref", "titleformat": "titlesec", "titlespacing": "titlesec", "fancyhf": "fancyhdr", "fancyhead": "fancyhdr", "fancyfoot": "fancyhdr",
        "fancypagestyle": "fancyhdr", "lhead": "fancyhdr", "chead": "fancyhdr", "rhead": "fancyhdr", "lfoot": "fancyhdr", "cfoot": "fancyhdr", "rfoot": "fancyhdr",
        "onehalfspacing": "setspace", "doublespacing": "setspace", "singlespacing": "setspace", "setstretch": "setspace", "microtypesetup": "microtype",
        "setmainfont": "fontspec", "setsansfont": "fontspec", "setmonofont": "fontspec", "newfontfamily": "fontspec", "theoremstyle": "amsthm", "newtheoremstyle": "amsthm",
        "setdefaultlanguage": "polyglossia", "setmainlanguage": "polyglossia", "setotherlanguage": "polyglossia", "MakeOuterQuote": "csquotes",
        "glsxtrsetup": "glossaries-extra", "makeglossaries": "glossaries", "makenomenclature": "nomencl", "DeclarePairedDelimiter": "mathtools", "forestset": "forest",
        "definecolor": "xcolor", "colorlet": "xcolor", "chemsetup": "chemmacros", "setchemfig": "chemfig", "newcolumntype": "array", "presetkeys": "todonotes",
        "ExecuteBibliographyOptions": "biblatex", "DeclareFieldFormat": "biblatex", "setcitestyle": "natbib", "bibpunct": "natbib", "allowdisplaybreaks": "amsmath",
        "numberwithin": "amsmath", "setenumerate": "enumitem", "setitemize": "enumitem", "newlist": "enumitem", "floatstyle": "float", "restylefloat": "float",
    ]

    /// What loads each package in turn, so one that needs options comes before those.
    static func loads(_ package: String, _ other: String) -> Bool {
        package != other && PackageRequirements.closure(of: [package]).contains(other)
    }

    /// Loads a package where a careful person would: after the others, hyperref and what
    /// follows it kept late, and before anything that loads it itself when it has options.
    mutating func addPackage(_ name: String, options: String = "") {
        guard !preamble.loads(name) else { return }
        if let base = Self.needs[name] { addPackage(base) }
        let line = "\\usepackage" + (options.isEmpty ? "" : "[\(options)]") + "{\(name)}"
        let rank = Self.lateness[name] ?? 0
        var previous: Int?
        var following: Int?
        for index in preamble.statements.indices where !preamble.statements[index].isConditional {
            let names = preamble.packages(ofStatement: index).map(\.key)
            guard !names.isEmpty else { continue }
            let comesAfter = names.contains { other in
                (Self.lateness[other] ?? 0) > rank
                    || (Self.mathFonts.contains(other) && Self.mathPackages.contains(name))
                    || (!options.isEmpty && Self.loads(other, name))
            }
            if comesAfter {
                following = index
                break
            }
            previous = index
        }
        if following == nil, rank == 0, previous == nil {
            previous = preamble.documentClassIndex
        }
        if let previous {
            insertLines([line], at: lineAfterSetup(of: previous))
        } else if let following {
            insertLines([line], at: lineStart(aboveCommentsOf: following))
        } else if let documentClass = preamble.documentClassIndex {
            insertLines([line], at: nextLine(after: NSMaxRange(preamble.statements[documentClass].range)))
        } else {
            insertSettings([line])
        }
    }

    /// After a package and the lines just below that set it up.
    func lineAfterSetup(of index: Int) -> Int {
        var point = nextLine(after: NSMaxRange(preamble.statements[index].range))
        var next = index + 1
        let names = preamble.packages(ofStatement: index).map(\.key)
        while next < preamble.statements.count {
            let statement = preamble.statements[next]
            next += 1
            if statement.range.location < point { continue }
            let line = preamble.string.lineRange(for: NSRange(location: min(point, preamble.string.length), length: 0))
            guard !statement.isConditional, NSLocationInRange(statement.range.location, line), let owner = Self.setupCommands[statement.command], names.contains(owner) else { break }
            point = nextLine(after: NSMaxRange(statement.range))
        }
        return point
    }

    private func lineStart(aboveCommentsOf index: Int) -> Int {
        let string = preamble.string
        var start = string.lineRange(for: NSRange(location: preamble.statements[index].range.location, length: 0)).location
        while start > 0 {
            let line = string.lineRange(for: NSRange(location: start - 1, length: 0))
            guard string.substring(with: line).trimmingCharacters(in: .whitespaces).hasPrefix("%") else { break }
            start = line.location
        }
        return start
    }

    /// Whether a package shares a `\usepackage` with others in a way that can't be untangled:
    /// options given to all of them, or comments in the list.
    func isEntangled(_ package: String) -> Bool {
        guard let index = preamble.statement(loading: package) else { return false }
        let statement = preamble.statements[index]
        if statement.isConditional || !statement.isComplete { return true }
        guard preamble.packages(ofStatement: index).count > 1 else { return false }
        return statement.argument(0) != nil || statement.argument(2) != nil || preamble.hasComment(in: statement.argument(1))
    }

    /// Gives a package a `\usepackage` of its own, keeping the order. Returns its statement.
    mutating func isolate(_ package: String) -> Int? {
        guard !isEntangled(package), let index = preamble.statement(loading: package) else { return nil }
        let list = preamble.packages(ofStatement: index)
        guard list.count > 1 else { return index }
        guard let position = list.firstIndex(where: { $0.key == package }) else { return nil }
        let command = "\\" + preamble.statements[index].command
        if position + 1 < list.count {
            let start = NSMaxRange(list[position].range)
            replace(NSRange(location: start, length: list[position + 1].range.location - start), with: "}" + preamble.lineBreak + command + "{")
        }
        if position > 0 {
            let start = NSMaxRange(list[position - 1].range)
            replace(NSRange(location: start, length: list[position].range.location - start), with: "}" + preamble.lineBreak + command + "{")
        }
        return preamble.statement(loading: package)
    }

    /// Sets an option of a package the document loads; nil as the option's value adds just
    /// its name. A package something before it loads first is moved ahead of that, as
    /// LaTeX refuses new options later.
    @discardableResult
    mutating func setPackageOption(_ key: String, to value: String?, package: String) -> Bool {
        // The class has loaded it already, and LaTeX refuses new options after that.
        guard !isLoadedByClass(package) else { return false }
        guard let index = isolate(package) else { return false }
        guard setOption(key, to: value, statement: index, slot: 0) else { return false }
        moveAheadOfLoaders(package)
        return true
    }

    @discardableResult
    mutating func removePackageOptions(_ keys: Set<String>, package: String) -> Bool {
        guard !isEntangled(package), let index = preamble.statement(loading: package) else { return false }
        return removeOptions(keys, statement: index, slot: 0)
    }

    private mutating func moveAheadOfLoaders(_ package: String) {
        guard let index = preamble.statement(loading: package) else { return }
        let loader = preamble.statements.indices.first { other in
            other < index && !preamble.statements[other].isConditional && preamble.packages(ofStatement: other).contains { Self.loads($0.key, package) }
        }
        guard let loader else { return }
        let line = preamble.substring(preamble.statements[index].range)
        removeStatement(index)
        insertLines([line], at: lineStart(aboveCommentsOf: loader))
    }

    func isLoadedByClass(_ package: String) -> Bool {
        PackageRequirements.closure(of: Set(PackageRequirements.classes[preamble.documentClass] ?? [])).contains(package)
    }

    /// Loaded packages that stop with an error without `package`.
    func dependents(of package: String) -> [String] {
        isLoadedByClass(package) ? [] : Self.needs.filter { $0.value == package && preamble.loads($0.key) }.keys.sorted()
    }

    /// Stops loading a package, and removes the commands that only set it up.
    mutating func removePackage(_ package: String) {
        for dependent in dependents(of: package) { removePackage(dependent) }
        let setup = setupStatements(of: package)
        for index in setup.reversed() {
            removeStatement(index)
        }
        while let index = preamble.statements.indices.last(where: { !preamble.statements[$0].isConditional && preamble.packages(ofStatement: $0).contains { $0.key == package } }) {
            let list = preamble.packages(ofStatement: index)
            guard list.count > 1, let position = list.firstIndex(where: { $0.key == package }), let argument = preamble.statements[index].argument(1) else {
                removeStatement(index)
                continue
            }
            removeItem(position, of: list, in: argument, deletesEmpty: false)
        }
    }

    /// The commands in the preamble that set `package` up and mean nothing without it.
    func setupStatements(of package: String) -> [Int] {
        return preamble.statements.indices.filter { index in
            let statement = preamble.statements[index]
            guard !statement.isConditional else { return false }
            if statement.command == "pagestyle" { return package == "fancyhdr" && preamble.value(statement.argument(0)) == "fancy" }
            guard let owner = Self.setupCommands[statement.command], owner == package else { return false }
            // Something else loaded before it has the command too.
            let provided = PackageRequirements.closure(of: Set(preamble.statements.indices.prefix(index).flatMap { preamble.packages(ofStatement: $0).map(\.key) }.filter { $0 != package && !($0 == "mathtools" && package == "graphicx") }))
            if provided.contains(package) { return false }
            let alternatives = PackageRequirements.commands[statement.command] ?? []
            return !alternatives.contains { $0 != package && provided.contains($0) }
        }
    }
}
