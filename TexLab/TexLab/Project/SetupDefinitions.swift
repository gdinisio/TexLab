//
//  SetupDefinitions.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

/// The commands and environments a file uses, and where, outside comments and verbatim text.
nonisolated struct SourceNames: Sendable {
    /// Where each command's backslash is.
    private(set) var commands: [String: [Int]] = [:]
    /// Where each environment's `\begin` is.
    private(set) var environments: [String: [Int]] = [:]

    private static let verbatim: Set<String> = ["verbatim", "verbatim*", "Verbatim", "BVerbatim", "LVerbatim", "lstlisting", "minted", "comment", "filecontents", "filecontents*"]

    init(_ text: String) {
        let units = Array(text.utf16)
        let string = text as NSString
        var index = 0
        while index < units.count {
            if units[index] == 37 {
                index = Preamble.lineEnd(units, index)
                continue
            }
            guard units[index] == 92 else {
                index += 1
                continue
            }
            let start = index
            let name = Preamble.name(units, index)
            guard !name.isEmpty else {
                index += 2
                continue
            }
            index += 1 + name.utf16.count
            if name == "begin" || name == "end" {
                guard index < units.count, units[index] == 123, let close = units[index...].prefix(60).firstIndex(of: 125) else { continue }
                let environment = string.substring(with: NSRange(location: index + 1, length: close - index - 1))
                index = close + 1
                guard name == "begin" else { continue }
                environments[environment, default: []].append(start)
                if Self.verbatim.contains(environment) {
                    let end = string.range(of: "\\end{\(environment)}", options: [], range: NSRange(location: index, length: units.count - index))
                    index = end.location == NSNotFound ? units.count : NSMaxRange(end)
                }
            } else {
                commands[name, default: []].append(start)
                if name == "verb" || name == "lstinline" {
                    if index < units.count, units[index] == 42 { index += 1 }
                    if index < units.count, units[index] != 91, units[index] != 123, !Preamble.isSpace(units[index]), let close = units[(index + 1)...].firstIndex(of: units[index]) { index = close + 1 }
                }
            }
        }
    }
}

/// One of the document's own commands.
nonisolated struct SetupCommand: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case command, operatorName, environment
        /// `\renewcommand`, which changes a command LaTeX or a package has.
        case change
        /// `\def`, `\let` and others, shown but not edited.
        case other
    }

    var name: String
    var kind: Kind
    /// How many blanks it has to fill in.
    var blanks = 0
    /// What the first blank is when it's left out.
    var usualFirst: String?
    /// What it stands for, as written.
    var body: String
    var bodyRange: NSRange?
    /// Where its own name is, which isn't a use of it.
    var nameLocation: Int
    var statement: Int
    var range: NSRange
    var isConditional: Bool

    var id: Int { range.location }
    var isEditable: Bool { kind != .other && kind != .environment && !isConditional && bodyRange != nil }

    static func all(in preamble: Preamble) -> [SetupCommand] {
        preamble.statements.indices.compactMap { index in
            let statement = preamble.statements[index]
            guard statement.isComplete, statement.isKnown, let target = statement.argument(0), let name = preamble.value(target)?.replacingOccurrences(of: "\\", with: "") else { return nil }
            func command(_ kind: Kind, body slot: Int) -> SetupCommand? {
                guard kind == .environment || TeXInput.isCommandName(name), let body = statement.argument(slot) else { return nil }
                let location = preamble.string.range(of: "\\" + name, options: [], range: target.range).location
                return SetupCommand(name: name, kind: kind, body: preamble.value(body) ?? "", bodyRange: body.content, nameLocation: location == NSNotFound ? target.content.location : location, statement: index, range: statement.range, isConditional: statement.isConditional)
            }
            switch statement.command {
            case "newcommand", "providecommand", "DeclareRobustCommand", "renewcommand":
                // The line spacing is on the Page tab.
                guard name != "baselinestretch", var found = command(statement.command == "renewcommand" ? .change : .command, body: 3) else { return nil }
                found.blanks = Int(preamble.value(statement.argument(1)) ?? "") ?? 0
                found.usualFirst = preamble.value(statement.argument(2))
                return found
            case "DeclareMathOperator": return command(.operatorName, body: 1)
            case "NewDocumentCommand", "DeclareDocumentCommand", "ProvideDocumentCommand", "RenewDocumentCommand", "def", "gdef", "edef", "xdef": return command(.other, body: 2)
            case "DeclarePairedDelimiter", "let": return command(.other, body: 1)
            case "newenvironment", "renewenvironment": return command(.environment, body: 3)
            case "NewDocumentEnvironment": return command(.environment, body: 2)
            default: return nil
            }
        }
    }
}

nonisolated enum TheoremNumbering: Hashable, Sendable {
    case own, none
    /// Starts again with each section, or another heading or theorem.
    case within(String)
    /// Counts on from another theorem-like environment.
    case shared(String)
}

/// A theorem-like environment the document defines with `\newtheorem`.
nonisolated struct SetupTheorem: Identifiable, Hashable, Sendable {
    var name: String
    var title: String
    var numbering: TheoremNumbering
    /// The `\theoremstyle` in force where it's defined.
    var style: String
    var statement: Int
    var range: NSRange
    var isConditional: Bool

    var id: String { name }

    static let styles = ["plain", "definition", "remark"]

    static func all(in preamble: Preamble) -> [SetupTheorem] {
        var style = "plain"
        var found: [SetupTheorem] = []
        for (index, statement) in preamble.statements.enumerated() where statement.isComplete {
            if statement.command == "theoremstyle", !statement.isConditional { style = preamble.value(statement.argument(0)) ?? style }
            guard statement.command == "newtheorem", let name = preamble.value(statement.argument(0)), !found.contains(where: { $0.name == name }) else { continue }
            let numbering: TheoremNumbering = statement.isStarred ? .none
                : preamble.value(statement.argument(1)).map { .shared($0) } ?? preamble.value(statement.argument(3)).map { .within($0) } ?? .own
            found.append(SetupTheorem(name: name, title: preamble.value(statement.argument(2)) ?? "", numbering: numbering, style: style, statement: index, range: statement.range, isConditional: statement.isConditional))
        }
        return found
    }

    /// Names the class or LaTeX has already, which can't be defined again.
    static func taken(by preamble: Preamble) -> Set<String> {
        var names: Set<String> = ["proof", "document", "abstract", "figure", "table", "equation", "center", "quote", "itemize", "enumerate", "description", "verse", "array", "picture", "titlepage", "verbatim"]
        if preamble.documentClass == "beamer" { names.formUnion(["theorem", "corollary", "fact", "lemma", "problem", "solution", "definition", "definitions", "example", "examples", "block"]) }
        for statement in preamble.statements where ["newtheorem", "newenvironment", "NewDocumentEnvironment", "newcounter", "declaretheorem"].contains(statement.command) {
            if let name = preamble.value(statement.argument(statement.command == "declaretheorem" ? 1 : 0)) { names.insert(name) }
        }
        return names
    }
}

// MARK: - Changing

nonisolated extension PreambleDraft {
    private func isBlankLine(before point: Int) -> Bool {
        guard point > 0 else { return true }
        return preamble.string.substring(with: preamble.string.lineRange(for: NSRange(location: point - 1, length: 0))).allSatisfy(\.isWhitespace)
    }

    /// Defines a command after the document's other ones, or after all its packages.
    mutating func addCommand(_ name: String, blanks: Int, body: String, isOperator: Bool) {
        if isOperator { addPackage("amsmath") }
        let line = isOperator ? "\\DeclareMathOperator{\\\(name)}{\(body)}" : "\\newcommand{\\\(name)}\(blanks > 0 ? "[\(blanks)]" : ""){\(body)}"
        let last = SetupCommand.all(in: preamble).last { $0.kind == .command || $0.kind == .operatorName }
        if let last, !last.isConditional {
            insertLines([line], at: nextLine(after: NSMaxRange(last.range)))
        } else {
            let point = endOfSettings
            insertLines((isBlankLine(before: point) ? [] : [""]) + [line], at: point)
        }
    }

    /// Changes what a command stands for and how many blanks it has.
    @discardableResult
    mutating func changeCommand(_ command: SetupCommand, blanks: Int, body: String) -> Bool {
        guard command.isEditable, let bodyRange = command.bodyRange, TeXInput.isBalanced(body) else { return false }
        if preamble.value(PreambleArgument(range: bodyRange, content: bodyRange)) != body { replace(bodyRange, with: body) }
        guard blanks != command.blanks, command.kind != .operatorName, command.usualFirst == nil, let name = preamble.statements[command.statement].argument(0) else { return true }
        if let count = preamble.statements[command.statement].argument(1) {
            replace(blanks == 0 ? count.range : count.content, with: blanks == 0 ? "" : "\(blanks)")
        } else {
            replace(NSRange(location: NSMaxRange(name.range), length: 0), with: "[\(blanks)]")
        }
        return true
    }

    // MARK: Theorems

    private func style(at location: Int) -> String {
        preamble.statements.last { $0.command == "theoremstyle" && !$0.isConditional && $0.range.location < location }.flatMap { preamble.value($0.argument(0)) } ?? "plain"
    }

    /// A theorem that shares another's numbers has none of its own to share.
    private func rooted(_ numbering: TheoremNumbering) -> TheoremNumbering {
        var numbering = numbering
        let theorems = SetupTheorem.all(in: preamble)
        for _ in theorems {
            guard case .shared(let other) = numbering, let base = theorems.first(where: { $0.name == other }), case .shared = base.numbering else { break }
            numbering = base.numbering
        }
        return numbering
    }

    /// Styles and unnumbered theorems need amsthm, unless something else has them.
    private mutating func ensureTheoremStyles() {
        if !["beamer", "amsart", "amsbook", "amsproc"].contains(preamble.documentClass), !preamble.loads("ntheorem") { addPackage("amsthm") }
    }

    mutating func addTheorem(_ name: String, title: String, numbering: TheoremNumbering, style: String) {
        ensureTheoremStyles()
        var line = "\\newtheorem\(numbering == .none ? "*" : ""){\(name)}"
        let numbering = rooted(numbering)
        if case .shared(let other) = numbering { line += "[\(other)]" }
        line += "{\(title)}"
        if case .within(let heading) = numbering { line += "[\(heading)]" }

        let theorems = SetupTheorem.all(in: preamble).filter { !$0.isConditional }
        var earliest = 0
        if case .shared(let other) = numbering { earliest = theorems.first { $0.name == other }?.range.location ?? 0 }
        if let sibling = theorems.last(where: { $0.style == style }), sibling.range.location >= earliest {
            insertLines([line], at: nextLine(after: NSMaxRange(sibling.range)))
            return
        }
        if let last = preamble.statements.last(where: { ["newtheorem", "theoremstyle"].contains($0.command) && !$0.isConditional }) {
            let point = nextLine(after: NSMaxRange(last.range))
            insertLines((self.style(at: point) == style ? [] : ["\\theoremstyle{\(style)}"]) + [line], at: point)
            return
        }
        // The first one, after the packages: cleveref has to know of theorems made later.
        let lines = (style == "plain" ? [] : ["\\theoremstyle{\(style)}"]) + [line]
        let package = preamble.statements.indices.last { !preamble.packages(ofStatement: $0).isEmpty }
        if let package {
            insertLines([""] + lines, at: lineAfterSetup(of: package))
        } else {
            insertSettings(lines)
        }
    }

    mutating func setTheoremTitle(_ title: String, of theorem: SetupTheorem) {
        guard let argument = preamble.statements[theorem.statement].argument(2) else { return }
        replace(argument.content, with: title)
    }

    mutating func setNumbering(_ numbering: TheoremNumbering, of theorem: SetupTheorem) {
        if numbering == .none { ensureTheoremStyles() }
        let numbering = rooted(numbering)
        guard let index = preamble.statements.firstIndex(where: { $0.command == "newtheorem" && preamble.value($0.argument(0)) == theorem.name }) else { return }
        for slot in [3, 1] {
            if let argument = preamble.statements[index].argument(slot) { replace(argument.range, with: "") }
        }
        let statement = preamble.statements[index]
        if statement.isStarred != (numbering == .none) {
            replace(NSRange(location: statement.nameEnd - (statement.isStarred ? 1 : 0), length: statement.isStarred ? 1 : 0), with: statement.isStarred ? "" : "*")
        }
        if case .shared(let other) = numbering, let name = preamble.statements[index].argument(0) {
            replace(NSRange(location: NSMaxRange(name.range), length: 0), with: "[\(other)]")
        }
        if case .within(let heading) = numbering {
            replace(NSRange(location: NSMaxRange(preamble.statements[index].range), length: 0), with: "[\(heading)]")
        }
    }

    mutating func setTheoremStyle(_ style: String, of theorem: SetupTheorem) {
        guard style != theorem.style else { return }
        ensureTheoremStyles()
        guard let index = preamble.statements.firstIndex(where: { $0.command == "newtheorem" && preamble.value($0.argument(0)) == theorem.name }) else { return }
        let statements = preamble.statements
        let controlling = statements[..<index].lastIndex { $0.command == "theoremstyle" && !$0.isConditional }
        let next = statements[(index + 1)...].firstIndex { $0.command == "theoremstyle" && !$0.isConditional } ?? statements.count
        let others = ((controlling ?? -1) + 1..<next).filter { $0 != index && statements[$0].command == "newtheorem" }
        if let controlling, others.isEmpty, let argument = statements[controlling].argument(0) {
            replace(argument.content, with: style)
            return
        }
        // Its own style just for it, and the old one again for those after it.
        if others.contains(where: { $0 > index }) {
            insertLines(["\\theoremstyle{\(theorem.style)}"], at: nextLine(after: NSMaxRange(statements[index].range)))
        }
        insertLines(["\\theoremstyle{\(style)}"], at: preamble.string.lineRange(for: NSRange(location: statements[index].range.location, length: 0)).location)
    }
}
