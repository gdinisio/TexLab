//
//  Preamble.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// An argument of a preamble command: `[…]`, `{…}`, or a single token as in `\setlength\parindent`.
nonisolated struct PreambleArgument: Hashable, Sendable {
    /// With its brackets or braces.
    var range: NSRange
    /// Without them.
    var content: NSRange
}

/// A command of the preamble with its arguments, and exactly where each is.
nonisolated struct PreambleStatement: Hashable, Sendable {
    /// Without the backslash.
    var command: String
    var isStarred = false
    /// From the backslash to the end of the last argument.
    var range: NSRange
    /// One for each place the command's signature has, nil for one left out. Commands
    /// without a known signature have just the arguments written.
    var arguments: [PreambleArgument?] = []
    /// Inside `\if…\fi`, so it may not apply.
    var isConditional = false
    /// False when an argument is missing or never closes.
    var isComplete = true
    /// Whether its arguments were read by a known signature.
    var isKnown = false

    func argument(_ index: Int) -> PreambleArgument? {
        arguments.indices.contains(index) ? arguments[index] : nil
    }

    /// Just after the command's name and star, where an optional argument goes.
    var nameEnd: Int {
        range.location + 1 + (command as NSString).length + (isStarred ? 1 : 0)
    }
}

/// One `key` or `key=value` of an option list.
nonisolated struct PreambleOption: Hashable, Sendable {
    var key: String
    var value: String?
    var range: NSRange
    var valueRange: NSRange?

    /// The value without the braces that protect commas in it.
    var plainValue: String? {
        guard let value, value.hasPrefix("{"), value.hasSuffix("}") else { return value }
        return String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Reads a preamble as its commands, each with exact ranges, so a change can touch only the
/// option or line it concerns. Comments, the insides of definitions and what it doesn't
/// know are left alone; nothing is ever written back from what was read.
nonisolated struct Preamble: Sendable {
    let text: String
    nonisolated(unsafe) let string: NSString
    private let units: [UInt16]
    /// Where `\begin{document}` is; nil for a file without one.
    private(set) var end: Int?
    private(set) var statements: [PreambleStatement] = []
    /// `\if…\fi` from the outside, and files written with `filecontents`: nothing is put inside.
    private(set) var blocks: [NSRange] = []
    private(set) var conditionals: [NSRange] = []

    init(_ text: String) {
        self.text = text
        string = text as NSString
        units = Array(text.utf16)
        scan()
    }

    /// How new lines end, as the file's do.
    var lineBreak: String {
        text.contains("\r\n") ? "\r\n" : "\n"
    }

    // MARK: - Looking things up

    func substring(_ range: NSRange) -> String {
        string.substring(with: range)
    }

    /// What is in an argument, trimmed.
    func value(_ argument: PreambleArgument?) -> String? {
        argument.map { substring($0.content).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Like `value`, for an argument with comments in it.
    func code(_ argument: PreambleArgument?) -> String? {
        argument.map { Self.removingComments(substring($0.content)).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func indices(of commands: String...) -> [Int] {
        statements.indices.filter { commands.contains(statements[$0].command) }
    }

    var documentClassIndex: Int? {
        indices(of: "documentclass").first { statements[$0].isComplete }
    }

    var documentClass: String {
        documentClassIndex.flatMap { code(statements[$0].argument(1)) } ?? ""
    }

    static let loadingCommands: Set<String> = ["usepackage", "RequirePackage"]

    /// The packages a `\usepackage` names, each with its place in the list.
    func packages(ofStatement index: Int) -> [PreambleOption] {
        guard Self.loadingCommands.contains(statements[index].command), let list = statements[index].argument(1) else { return [] }
        return options(in: list) ?? []
    }

    /// Every package loaded, in order.
    var packageNames: [String] {
        statements.indices.flatMap { packages(ofStatement: $0).map(\.key) }
    }

    /// The statement that loads `package`, the last if several do.
    func statement(loading package: String) -> Int? {
        statements.indices.last { packages(ofStatement: $0).contains { $0.key == package } }
    }

    func loads(_ package: String) -> Bool {
        statement(loading: package) != nil
    }

    /// The options of a list, or nil when a comment or brace in it makes them unsafe to
    /// take apart. Comments between options are fine, and stay.
    func options(in argument: PreambleArgument?) -> [PreambleOption]? {
        guard let argument else { return [] }
        var found: [PreambleOption] = []
        let end = NSMaxRange(argument.content)
        var index = argument.content.location
        while index < end {
            // To the start of an option.
            while index < end, Self.isSpace(units[index]) || units[index] == 44 || units[index] == 37 {
                index = units[index] == 37 ? min(Self.lineEnd(units, index), end) : index + 1
            }
            guard index < end else { break }
            let start = index
            var last = index
            var equals: Int?
            while index < end, units[index] != 44 {
                let unit = units[index]
                if unit == 92 {
                    index += 2
                    last = min(index, end)
                } else if unit == 123 {
                    guard let close = Self.closingBrace(units, index), close < end else { return nil }
                    index = close + 1
                    last = index
                } else if unit == 125 {
                    return nil
                } else if unit == 37 {
                    index = min(Self.lineEnd(units, index), end)
                    // More of the same option after a comment.
                    var next = index
                    while next < end, Self.isSpace(units[next]) || units[next] == 37 {
                        next = units[next] == 37 ? min(Self.lineEnd(units, next), end) : next + 1
                    }
                    if next < end, units[next] != 44 { return nil }
                } else {
                    if unit == 61, equals == nil { equals = index }
                    index += 1
                    if !Self.isSpace(unit) { last = index }
                }
            }
            last = min(last, end)
            let keyEnd = equals ?? last
            let key = string.substring(with: NSRange(location: start, length: max(keyEnd - start, 0))).trimmingCharacters(in: .whitespacesAndNewlines)
            var valueRange: NSRange?
            if let equals {
                var valueStart = equals + 1
                while valueStart < last, Self.isSpace(units[valueStart]) { valueStart += 1 }
                valueRange = NSRange(location: valueStart, length: max(last - valueStart, 0))
            }
            found.append(PreambleOption(key: key, value: valueRange.map(string.substring), range: NSRange(location: start, length: last - start), valueRange: valueRange))
        }
        return found
    }

    /// Whether `argument` has a comment in it.
    func hasComment(in argument: PreambleArgument?) -> Bool {
        guard let argument else { return false }
        return Self.removingComments(substring(argument.content)) != substring(argument.content)
    }

    // MARK: - Scanning

    /// How known commands take their arguments: `o` optional, `m` required, `s` a star,
    /// `=` an optional equals sign.
    static let signatures: [String: String] = [
        "documentclass": "omo", "usepackage": "omo", "RequirePackage": "omo", "PassOptionsToPackage": "mm", "PassOptionsToClass": "mm",
        "newcommand": "smoom", "renewcommand": "smoom", "providecommand": "smoom", "DeclareRobustCommand": "smoom",
        "DeclareMathOperator": "smm", "DeclarePairedDelimiter": "mmm",
        "NewDocumentCommand": "mmm", "RenewDocumentCommand": "mmm", "ProvideDocumentCommand": "mmm", "DeclareDocumentCommand": "mmm",
        "newtheorem": "smomo", "theoremstyle": "m", "declaretheorem": "om", "newtheoremstyle": "mmmmmmmmm",
        "newenvironment": "smoomm", "renewenvironment": "smoomm", "NewDocumentEnvironment": "mmmm",
        "setlength": "mm", "addtolength": "mm", "setcounter": "mm", "newcounter": "mo", "newlength": "m", "newif": "m", "let": "m=m",
        "geometry": "m", "hypersetup": "m", "pagestyle": "m", "pagenumbering": "m",
        "fancyhf": "om", "fancyhead": "om", "fancyfoot": "om", "lhead": "om", "chead": "om", "rhead": "om", "lfoot": "om", "cfoot": "om", "rfoot": "om",
        "fancypagestyle": "mom", "setstretch": "m", "linespread": "m", "onehalfspacing": "", "doublespacing": "", "singlespacing": "",
        "setmainfont": "omo", "setsansfont": "omo", "setmonofont": "omo", "setmathfont": "omo",
        "graphicspath": "m", "usetikzlibrary": "m", "usepgfplotslibrary": "m", "pgfplotsset": "m", "tikzset": "m",
        "setdefaultlanguage": "om", "setmainlanguage": "om", "setotherlanguage": "om",
        "title": "om", "author": "om", "date": "m", "input": "m", "include": "m", "addbibresource": "om",
    ]

    /// Conditionals that take their branches as arguments rather than ending with `\fi`.
    private static let argumentConditionals: Set<String> = [
        "ifthenelse", "ifstrequal", "ifstrempty", "ifblank", "ifdef", "ifundef", "ifcsdef", "ifcsundef", "ifdefempty", "ifdefstring", "ifdefvoid",
        "iftoggle", "ifbool", "ifboolexpr", "ifboolexpe", "ifnumcomp", "ifnumequal", "ifnumgreater", "ifnumless", "ifdimcomp", "ifdimequal",
        "ifpackageloaded", "ifclassloaded", "ifinlist", "ifcsempty", "ifcsstring", "ifdefmacro", "ifstrequalcase", "iflanguage",
    ]

    /// Lengths set as `\parindent=0pt` or `\parindent 0pt`.
    static let lengths: Set<String> = [
        "parindent", "parskip", "textwidth", "textheight", "oddsidemargin", "evensidemargin", "topmargin", "headheight", "headsep", "footskip",
        "hoffset", "voffset", "marginparwidth", "columnsep", "baselineskip",
    ]

    private mutating func scan() {
        var index = 0
        var conditionalStarts: [Int] = []
        var usesAt = false
        let count = units.count
        scanning: while index < count {
            let unit = units[index]
            if unit == 37 {
                index = Self.lineEnd(units, index)
            } else if unit == 123 {
                let close = Self.closingBrace(units, index) ?? count - 1
                blocks.append(NSRange(location: index, length: close + 1 - index))
                index = close + 1
            } else if unit == 92 {
                let start = index
                let name = Self.name(units, index, at: usesAt)
                guard !name.isEmpty else {
                    index += 2
                    continue
                }
                index += 1 + name.utf16.count
                switch name {
                case "makeatletter":
                    usesAt = true
                case "makeatother":
                    usesAt = false
                case "begin":
                    guard let argument = self.argument(after: index, optional: false) else { continue }
                    index = NSMaxRange(argument.range)
                    let environment = string.substring(with: argument.content).trimmingCharacters(in: .whitespaces)
                    if environment == "document" {
                        end = start
                        break scanning
                    }
                    let close = string.range(of: "\\end{\(environment)}", options: [], range: NSRange(location: index, length: count - index))
                    index = close.location == NSNotFound ? count : NSMaxRange(close)
                    blocks.append(NSRange(location: start, length: index - start))
                    statements.append(PreambleStatement(command: "begin", range: NSRange(location: start, length: index - start), arguments: [argument], isConditional: !conditionalStarts.isEmpty, isComplete: close.location != NSNotFound))
                case "else", "or", "unless", "relax":
                    break
                case "fi":
                    if let opening = conditionalStarts.popLast(), conditionalStarts.isEmpty {
                        let range = NSRange(location: opening, length: index - opening)
                        blocks.append(range)
                        conditionals.append(range)
                    }
                case _ where name.hasPrefix("if") && !Self.argumentConditionals.contains(name):
                    conditionalStarts.append(start)
                default:
                    let statement = self.statement(name, start: start, nameEnd: index, conditional: !conditionalStarts.isEmpty)
                    statements.append(statement)
                    index = max(NSMaxRange(statement.range), index)
                }
            } else {
                index += 1
            }
        }
        if let open = conditionalStarts.first {
            let range = NSRange(location: open, length: (end ?? count) - open)
            blocks.append(range)
            conditionals.append(range)
        }
    }

    private func statement(_ name: String, start: Int, nameEnd: Int, conditional: Bool) -> PreambleStatement {
        var statement = PreambleStatement(command: name, range: NSRange(location: start, length: nameEnd - start), isConditional: conditional)
        var index = nameEnd
        if ["def", "gdef", "edef", "xdef"].contains(name) {
            statement.isKnown = true
            guard let target = argument(after: index, optional: false), let brace = units[NSMaxRange(target.range)...].firstIndex(of: 123),
                  let close = Self.closingBrace(units, brace) else {
                statement.isComplete = false
                return statement
            }
            let parameters = NSRange(location: NSMaxRange(target.range), length: brace - NSMaxRange(target.range))
            statement.arguments = [target, PreambleArgument(range: parameters, content: parameters), PreambleArgument(range: NSRange(location: brace, length: close + 1 - brace), content: NSRange(location: brace + 1, length: close - brace - 1))]
            statement.range.length = close + 1 - start
            return statement
        }
        if Self.lengths.contains(name) {
            // \parindent=0pt, to the end of the line.
            statement.isKnown = true
            var valueStart = index
            while valueStart < units.count, units[valueStart] == 32 || units[valueStart] == 61 || units[valueStart] == 9 { valueStart += 1 }
            var valueEnd = valueStart
            while valueEnd < units.count, ![10, 13, 37].contains(units[valueEnd]), units[valueEnd] != 92 || valueEnd == valueStart { valueEnd += 1 }
            while valueEnd > valueStart, Self.isSpace(units[valueEnd - 1]) { valueEnd -= 1 }
            let value = NSRange(location: valueStart, length: valueEnd - valueStart)
            statement.arguments = [PreambleArgument(range: value, content: value)]
            statement.range.length = valueEnd - start
            return statement
        }
        guard let signature = Self.signatures[name] else {
            // A command it doesn't know: whatever brackets and braces follow are its own.
            if index < units.count, units[index] == 42 {
                statement.isStarred = true
                index += 1
            }
            while let argument = argument(after: index, optional: true) ?? group(after: index) {
                statement.arguments.append(argument)
                index = NSMaxRange(argument.range)
            }
            statement.range.length = index - start
            return statement
        }
        statement.isKnown = true
        for slot in signature {
            switch slot {
            case "s":
                if index < units.count, units[index] == 42 {
                    statement.isStarred = true
                    index += 1
                }
            case "=":
                let next = skipSpace(index)
                if next < units.count, units[next] == 61 { index = next + 1 }
            case "o":
                let argument = argument(after: index, optional: true)
                statement.arguments.append(argument)
                if let argument { index = NSMaxRange(argument.range) }
            default:
                let argument = argument(after: index, optional: false)
                statement.arguments.append(argument)
                if let argument {
                    index = NSMaxRange(argument.range)
                } else {
                    statement.isComplete = false
                }
            }
        }
        statement.range.length = index - start
        return statement
    }

    private func group(after index: Int) -> PreambleArgument? {
        let next = skipSpace(index)
        guard next < units.count, units[next] == 123 else { return nil }
        return argument(after: index, optional: false)
    }

    private func argument(after index: Int, optional: Bool) -> PreambleArgument? {
        let start = skipSpace(index)
        guard start < units.count else { return nil }
        if optional {
            guard units[start] == 91 else { return nil }
            var end = start + 1
            while end < units.count, units[end] != 93 {
                switch units[end] {
                case 92: end += 2
                case 37: end = Self.lineEnd(units, end)
                case 123:
                    guard let close = Self.closingBrace(units, end) else { return nil }
                    end = close + 1
                default: end += 1
                }
            }
            guard end < units.count else { return nil }
            return PreambleArgument(range: NSRange(location: start, length: end + 1 - start), content: NSRange(location: start + 1, length: end - start - 1))
        }
        if units[start] == 123 {
            guard let close = Self.closingBrace(units, start) else { return nil }
            return PreambleArgument(range: NSRange(location: start, length: close + 1 - start), content: NSRange(location: start + 1, length: close - start - 1))
        }
        guard !Self.isSpace(units[start]), units[start] != 125, units[start] != 93 else { return nil }
        let length = units[start] == 92 ? 1 + max(Self.name(units, start, at: true).utf16.count, 1) : 1
        guard start + length <= units.count else { return nil }
        let range = NSRange(location: start, length: length)
        return PreambleArgument(range: range, content: range)
    }

    /// Past spaces, comments and single line breaks, as TeX looks for an argument.
    private func skipSpace(_ index: Int) -> Int {
        var index = index
        var breaks = 0
        while index < units.count {
            if units[index] == 37 {
                index = Self.lineEnd(units, index)
                while index < units.count, units[index] == 32 || units[index] == 9 { index += 1 }
                continue
            }
            guard Self.isSpace(units[index]) else { break }
            if units[index] == 10 || (units[index] == 13 && (index + 1 >= units.count || units[index + 1] != 10)) {
                breaks += 1
                if breaks > 1 { break }
            }
            index += 1
        }
        return index
    }

    // MARK: - Characters

    static func isSpace(_ unit: UInt16) -> Bool {
        unit == 32 || unit == 9 || unit == 10 || unit == 13
    }

    static func isLetter(_ unit: UInt16) -> Bool {
        (65...90).contains(unit) || (97...122).contains(unit)
    }

    /// The letters after the backslash at `index`.
    static func name(_ units: [UInt16], _ index: Int, at usesAt: Bool = false) -> String {
        var end = index + 1
        while end < units.count, isLetter(units[end]) || (usesAt && units[end] == 64) { end += 1 }
        return String(decoding: units[(index + 1)..<max(end, index + 1)], as: UTF16.self)
    }

    /// Past the line break of the line `index` is on.
    static func lineEnd(_ units: [UInt16], _ index: Int) -> Int {
        var index = index
        while index < units.count {
            if units[index] == 10 { return index + 1 }
            if units[index] == 13 { return index + 1 < units.count && units[index + 1] == 10 ? index + 2 : index + 1 }
            index += 1
        }
        return index
    }

    /// The brace that closes the one at `open`, past comments and escaped braces.
    static func closingBrace(_ units: [UInt16], _ open: Int) -> Int? {
        var depth = 0
        var index = open
        while index < units.count {
            switch units[index] {
            case 92: index += 1
            case 37: index = lineEnd(units, index) - 1
            case 123: depth += 1
            case 125:
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index += 1
        }
        return nil
    }

    /// `text` without its comments.
    static func removingComments(_ text: String) -> String {
        let units = Array(text.utf16)
        var result: [UInt16] = []
        var index = 0
        while index < units.count {
            if units[index] == 92, index + 1 < units.count {
                result += units[index...(index + 1)]
                index += 2
            } else if units[index] == 37 {
                index = lineEnd(units, index)
            } else {
                result.append(units[index])
                index += 1
            }
        }
        return String(decoding: result, as: UTF16.self)
    }
}

/// What someone types into a field, made safe to put in LaTeX.
nonisolated enum TeXInput {
    /// Whether braces match and nothing in `text` would swallow what comes after it.
    static func isBalanced(_ text: String) -> Bool {
        var depth = 0
        var isEscaped = false
        for character in text {
            if isEscaped {
                isEscaped = false
                continue
            }
            switch character {
            case "\\": isEscaped = true
            case "{": depth += 1
            case "}":
                depth -= 1
                if depth < 0 { return false }
            case "%": return false
            default: break
            }
        }
        return depth == 0 && !isEscaped && !text.contains("\n\n")
    }

    /// Words for a title or a header. Plain words have `&`, `%`, `#` and `_` escaped; text
    /// with commands or formulas is taken as written, or refused when it couldn't work.
    static func words(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains(where: { "\\$".contains($0) }) {
            guard !text.contains(where: { "{}^~".contains($0) }) else { return nil }
            return text.reduce(into: "") { result, character in
                if "&%#_".contains(character) { result.append("\\") }
                result.append(character)
            }
        }
        guard isBalanced(text), text.filter({ $0 == "$" }).count.isMultiple(of: 2), !text.contains("\\par") || text.contains("\\part"),
              text.range(of: #"(?<!\\)[#&]"#, options: .regularExpression) == nil else { return nil }
        return text
    }

    /// A length as written in a field: `2.5 cm`, `1in`, `12`, which is taken as centimetres.
    static func length(_ text: String) -> String? {
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ",", with: ".").lowercased()
        guard let match = compact.wholeMatch(of: #/(\d+(?:\.\d+)?|\.\d+)(cm|mm|in|pt|em|ex|pc|bp)?/#), let number = Double(match.1), number < 1000 else { return nil }
        return String(match.1) + String(match.2 ?? "cm")
    }

    /// A length in points, if it is a plain one.
    static func points(_ text: String) -> Double? {
        guard let length = length(text), text.contains(where: \.isLetter), let match = length.wholeMatch(of: #/([\d.]+)([a-z]+)/#), let number = Double(match.1) else { return nil }
        let units: [String: Double] = ["cm": 28.45274, "mm": 2.845274, "in": 72.27, "pt": 1, "em": 10, "ex": 4.3, "pc": 12, "bp": 1.00375]
        return units[String(match.2)].map { number * $0 }
    }

    static func isCommandName(_ name: String) -> Bool {
        !name.isEmpty && name.utf16.allSatisfy(Preamble.isLetter)
    }
}
