//
//  OwnCommands.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A piece of what a command of the document stands for: text in a style, or a formula.
nonisolated struct VisualRun: Sendable, Equatable {
    var text: String
    var style: TextStyle = []
    /// The name of its colour, when the command sets one.
    var colour: String?
    /// The formula, as TeX typesets it, instead of text.
    var math: String?

    /// The formula as a region to typeset with the document's others.
    var region: MathRegion? {
        math.map { math in
            let nowhere = NSRange(location: 0, length: 0)
            return MathRegion(range: nowhere, contentRange: nowhere, isDisplay: false, standsAlone: false, snippet: math)
        }
    }
}

// External TexLab specialist
/// The colours every document has by name.
nonisolated enum VisualColours {
    static let names: Set<String> = ["red", "blue", "green", "orange", "purple", "violet", "brown", "gray", "teal", "cyan", "magenta", "black"]
}

// External TexLab specialist
/// The commands a document defines for text, such as `\newcommand{\person}[2][Dr]{#1~#2}`,
/// and what a use of one stands for. Only what is sure is shown: a body with conditionals,
/// counters, layout or a command this doesn't know leaves the source as it is.
nonisolated struct OwnCommands: Sendable, Equatable {
    nonisolated enum Parameter: Sendable, Equatable {
        case mandatory
        /// In brackets, with what it is when left out; nil is xparse's "no value".
        case optional(String?)
    }

    nonisolated struct Definition: Sendable, Equatable {
        var parameters: [Parameter]
        var body: String
    }

    private var definitions: [String: Definition] = [:]

    static let longestBody = 600

    /// Takes in `\newcommand{\name}[count][default]{body}`.
    mutating func define(_ rawName: String, count: String?, fallback: String?, body: String, unlessDefined: Bool) {
        let count = Int((count ?? "0").trimmingCharacters(in: .whitespaces)) ?? -1
        var parameters = [Parameter](repeating: .mandatory, count: max(min(count, 9), 0))
        if let fallback, !parameters.isEmpty { parameters[0] = .optional(fallback) }
        set(rawName, (0...9).contains(count) ? Definition(parameters: parameters, body: body) : nil, unlessDefined: unlessDefined)
    }

    /// Takes in xparse's `\NewDocumentCommand{\name}{O{default} m o}{body}`.
    mutating func define(_ rawName: String, specification: String, body: String, unlessDefined: Bool) {
        set(rawName, Self.parameters(specification).map { Definition(parameters: $0, body: body) }, unlessDefined: unlessDefined)
    }

    private static func parameters(_ specification: String) -> [Parameter]? {
        let source = Array(specification)
        var parameters: [Parameter] = []
        var index = 0
        while index < source.count {
            let character = source[index]
            index += 1
            if character.isWhitespace { continue }
            switch character {
            case "m": parameters.append(.mandatory)
            case "o": parameters.append(.optional(nil))
            case "O":
                guard index < source.count, source[index] == "{", let end = Expansion.close(source, from: index + 1) else { return nil }
                parameters.append(.optional(String(source[(index + 1)..<end])))
                index = end + 1
            default: return nil
            }
        }
        return parameters.count <= 9 ? parameters : nil
    }

    private mutating func set(_ rawName: String, _ definition: Definition?, unlessDefined: Bool) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.hasPrefix("\\"), name.count > 1 else { return }
        let key = String(name.dropFirst())
        if unlessDefined, definitions[key] != nil { return }
        // One this can't show still takes the place of an earlier one.
        definitions[key] = definition.flatMap { $0.body.utf16.count <= Self.longestBody ? $0 : nil }
    }

    func definition(_ rawName: String) -> Definition? {
        definitions[String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst())]
    }

    /// What a command without arguments prints, if it's only text.
    func plainText(of name: String) -> String? {
        guard let definition = definitions[name], definition.parameters.isEmpty else { return nil }
        var expansion = Expansion(commands: self)
        guard let pieces = expansion.pieces(of: definition.body), !pieces.contains(where: { $0.argument != nil || $0.run.math != nil }) else { return nil }
        return pieces.map(\.run.text).joined()
    }

    /// A command changed in the middle of the text means one thing here and another there.
    mutating func forget(_ rawName: String) {
        definitions[String(rawName.trimmingCharacters(in: .whitespacesAndNewlines).dropFirst())] = nil
    }

    // MARK: - Uses

    private static let usePattern = try! NSRegularExpression(pattern: #"\\([A-Za-z]+)(?![A-Za-z@])"#)
    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"\\(?:(?:re)?newcommand|providecommand|DeclareRobustCommand|(?:New|Renew|Provide|Declare)DocumentCommand|def|let)\*?(?![A-Za-z@])\s*\{?\s*\\[A-Za-z@]+\s*\}?"#
    )

    /// The uses of the commands in `range`. An argument that is printed as it was typed stays
    /// text, with the markup around it hidden; otherwise the whole use is drawn.
    func elements(in string: NSString, range: NSRange, excluding exclusions: Exclusions, taken: Exclusions, stylesOnly: Bool) -> [VisualElement] {
        guard !definitions.isEmpty else { return [] }
        let defined = Exclusions(Self.definitionPattern.matches(in: string as String, range: range).map { match in
            // As far as the end of the definition, whose body isn't text either.
            let signature = string.substring(with: match.range).contains("DocumentCommand") ? "mm" : "oom"
            let end = LayoutScanner.read(signature, from: NSMaxRange(match.range), in: string, end: string.length, overLines: true)?.end ?? NSMaxRange(match.range)
            return NSRange(location: match.range.location, length: end - match.range.location)
        })
        var elements: [VisualElement] = []
        for match in Self.usePattern.matches(in: string as String, range: range) {
            guard let definition = definitions[string.substring(with: match.range(at: 1))],
                  !Self.isEscaped(match.range.location, in: string),
                  !exclusions.overlaps(match.range), !taken.overlaps(match.range), !defined.overlaps(match.range) else { continue }
            elements += use(of: definition, command: match.range, in: string, stylesOnly: stylesOnly)
        }
        return elements
    }

    private func use(of definition: Definition, command: NSRange, in string: NSString, stylesOnly: Bool) -> [VisualElement] {
        // The arguments: what is in the braces or brackets, or nil for an optional one left out.
        var contents: [NSRange?] = []
        var end = NSMaxRange(command)
        for parameter in definition.parameters {
            var next = end
            var lines = 0
            while next < string.length, Char.isWhitespace(string.character(at: next)) {
                if string.character(at: next) == Char.newline { lines += 1 }
                next += 1
            }
            guard lines < 2 else { return [] }
            switch parameter {
            case .mandatory:
                guard next < string.length, string.character(at: next) == Char.openBrace,
                      let content = VisualScanner.argument(after: NSRange(location: next, length: 1), in: string) else { return [] }
                contents.append(content)
                end = NSMaxRange(content) + 1
            case .optional:
                guard next < string.length, string.character(at: next) == Char.openBracket else {
                    contents.append(nil)
                    continue
                }
                guard let (values, stop) = LayoutScanner.read("o", from: next, in: string, end: string.length), values[0] != nil else { return [] }
                contents.append(NSRange(location: next + 1, length: stop - next - 2))
                end = stop
            }
        }

        // An argument that is printed once, in its place, stays as it is in the text.
        let given = contents.indices.filter { contents[$0] != nil }
        if !given.isEmpty {
            var expansion = Expansion(commands: self)
            let values = contents.indices.map { contents[$0] != nil ? "#\($0 + 1)" : Self.fallback(definition.parameters[$0]) }
            guard let pieces = expansion.pieces(of: Self.fill(definition.body, with: values)) else { return [] }
            let formulas = pieces.compactMap(\.run.math).joined()
            let used = pieces.compactMap(\.argument)
            if used == given, !formulas.contains("#") {
                let whole = NSRange(location: command.location, length: end - command.location)
                return live(pieces, contents: given.compactMap { contents[$0] }, whole: whole, stylesOnly: stylesOnly)
            }
            // One that isn't printed at all would vanish from view.
            guard given.allSatisfy({ used.contains($0) || formulas.contains("#\($0 + 1)") }) else { return [] }
        }
        guard !stylesOnly else { return [] }

        var expansion = Expansion(commands: self)
        let values = contents.indices.map { index in
            contents[index].map { string.substring(with: $0) } ?? Self.fallback(definition.parameters[index])
        }
        guard let pieces = expansion.pieces(of: Self.fill(definition.body, with: values)), !pieces.contains(where: { $0.argument != nil }) else { return [] }
        let runs = pieces.map(\.run)
        guard runs.contains(where: { $0.math != nil || !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }) else { return [] }
        if definition.parameters.isEmpty {
            if end + 1 < string.length, string.character(at: end) == Char.openBrace, string.character(at: end + 1) == Char.closeBrace {
                end += 2
            } else if !expansion.keepsSpace {
                // TeX skips the spaces after a command's name: “\R is” prints as “Ris”.
                var next = end
                while next < string.length, string.character(at: next) == Char.space { next += 1 }
                if next < string.length, ![Char.newline, Char.percent, Char.backslash].contains(string.character(at: next)) { end = next }
            }
        }
        let whole = NSRange(location: command.location, length: end - command.location)
        return [VisualElement(range: whole, label: Self.label(runs, range: whole))]
    }

    /// The use with its arguments left in the text, and the markup between them hidden or
    /// drawn as what the command adds there.
    private func live(_ pieces: [Expansion.Piece], contents: [NSRange], whole: NSRange, stylesOnly: Bool) -> [VisualElement] {
        var elements: [VisualElement] = []
        var start = whole.location
        var runs: [VisualRun] = []
        func markup(to end: Int) -> VisualElement {
            let range = NSRange(location: start, length: end - start)
            return runs.isEmpty ? VisualElement(range: whole, hidden: [range]) : VisualElement(range: whole, label: Self.label(runs, range: range))
        }
        for piece in pieces {
            guard piece.argument != nil else {
                runs.append(piece.run)
                continue
            }
            let content = contents[elements.count]
            var element = markup(to: content.location)
            element.contentRange = content
            element.style = piece.run.style
            element.colour = piece.run.colour
            elements.append(element)
            start = NSMaxRange(content)
            runs = []
        }
        elements.append(markup(to: NSMaxRange(whole)))
        return stylesOnly ? elements.filter { $0.contentRange != nil && (!$0.style.isEmpty || $0.colour != nil) } : elements
    }

    private static func label(_ runs: [VisualRun], range: NSRange) -> VisualLabel {
        var label = VisualLabel(range: range, text: runs.map { $0.math ?? $0.text }.joined(), kind: .value(scale: 1, bold: false, italic: false))
        if runs.contains(where: { $0.math != nil || !$0.style.isEmpty || $0.colour != nil }) { label.runs = runs }
        return label
    }

    private static let noValue = "\u{1}"

    private static func fallback(_ parameter: Parameter) -> String {
        if case .optional(let value?) = parameter { return value }
        return noValue
    }

    /// `body` with its `#1` and so on replaced, as TeX does: by what was typed.
    private static func fill(_ body: String, with values: [String]) -> String {
        guard body.contains("#") else { return body }
        let source = Array(body)
        var result = ""
        var index = 0
        while index < source.count {
            if source[index] == "\\", index + 1 < source.count {
                result.append(source[index])
                result.append(source[index + 1])
                index += 2
            } else if source[index] == "#", index + 1 < source.count, let number = source[index + 1].wholeNumberValue, values.indices.contains(number - 1) {
                result += values[number - 1]
                index += 2
            } else {
                result.append(source[index])
                index += 1
            }
        }
        return result
    }

    private static func isEscaped(_ location: Int, in string: NSString) -> Bool {
        var index = location - 1
        while index >= 0, string.character(at: index) == Char.backslash { index -= 1 }
        return (location - 1 - index) % 2 == 1
    }

    // MARK: - Expanding

    /// Reads a body, and the commands of the document in it, as runs of text and formulas.
    private nonisolated struct Expansion {
        nonisolated struct Piece {
            var run: VisualRun
            /// The argument that goes here, counted from 0, instead of the run's text.
            var argument: Int?
        }

        let commands: OwnCommands
        /// Whether it ends with `\xspace`.
        private(set) var keepsSpace = false
        private var pieces: [Piece] = []
        private var open: [String] = []
        private var steps = 0
        private var length = 0

        init(commands: OwnCommands) {
            self.commands = commands
        }

        private static let symbols: [String: String] = [
            "LaTeX": "LaTeX", "TeX": "TeX", "dots": "…", "ldots": "…", "textellipsis": "…", "textendash": "–", "textemdash": "—",
            "textcopyright": "©", "copyright": "©", "textregistered": "®", "texttrademark": "™", "textbullet": "•", "textdegree": "°",
            "S": "§", "textsection": "§", "P": "¶", "textparagraph": "¶", "pounds": "£", "textsterling": "£", "texteuro": "€", "euro": "€",
            "textbackslash": "\\", "textasciitilde": "~", "space": " ", "nobreakspace": "\u{A0}", "thinspace": "\u{2009}", "quad": "\u{2003}",
            "ss": "ß", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ", "o": "ø", "O": "Ø", "aa": "å", "AA": "Å", "l": "ł", "L": "Ł",
            "protect": "", "leavevmode": "",
        ]
        private static let ligatures = [("---", "—"), ("--", "–"), ("``", "“"), ("''", "”"), ("`", "‘"), ("'", "’")]

        mutating func pieces(of body: String) -> [Piece]? {
            read(Array(body), style: [], colour: nil) ? pieces : nil
        }

        private mutating func add(_ text: String, _ style: TextStyle, _ colour: String?) -> Bool {
            guard !text.isEmpty else { return true }
            length += text.utf16.count
            guard length <= OwnCommands.longestBody, !text.contains(OwnCommands.noValue) else { return false }
            if let last = pieces.indices.last, pieces[last].argument == nil, pieces[last].run.math == nil,
               pieces[last].run.style == style, pieces[last].run.colour == colour {
                pieces[last].run.text += text
            } else {
                pieces.append(Piece(run: VisualRun(text: text, style: style, colour: colour)))
            }
            return true
        }

        private mutating func addMath(_ source: String) -> Bool {
            let math = source.trimmingCharacters(in: .whitespacesAndNewlines)
            length += math.utf16.count
            guard !math.isEmpty, length <= OwnCommands.longestBody, !math.contains(OwnCommands.noValue), !math.contains("\n\n") else { return false }
            pieces.append(Piece(run: VisualRun(text: "", math: math)))
            return true
        }

        /// The end of the group whose text starts at `start`.
        static func close(_ source: [Character], from start: Int) -> Int? {
            var depth = 0
            var index = start
            while index < source.count {
                switch source[index] {
                case "\\": index += 1
                case "{": depth += 1
                case "}":
                    if depth == 0 { return index }
                    depth -= 1
                default: break
                }
                index += 1
            }
            return nil
        }

        /// The argument at `index`: a group, `#1` or a single character.
        private static func argument(_ source: [Character], at index: inout Int) -> String? {
            while index < source.count, source[index].isWhitespace { index += 1 }
            guard index < source.count else { return nil }
            if source[index] == "{" {
                guard let end = close(source, from: index + 1) else { return nil }
                defer { index = end + 1 }
                return String(source[(index + 1)..<end])
            }
            if source[index] == "#", index + 1 < source.count {
                defer { index += 2 }
                return String(source[index...(index + 1)])
            }
            guard source[index] != "\\", source[index] != "}" else { return nil }
            defer { index += 1 }
            return String(source[index])
        }

        private static func combine(_ style: TextStyle, _ new: TextStyle) -> TextStyle {
            var result = style
            if new.contains(.upright) { result.remove(.italic) }
            if new.contains(.italic) { result.remove(.upright) }
            if new.contains(.medium) { result.remove(.bold) }
            if new.contains(.bold) { result.remove(.medium) }
            let families: TextStyle = [.monospace, .sansSerif, .serif, .smallCaps]
            if !new.isDisjoint(with: families) { result.subtract(families) }
            return result.union(new)
        }

        private mutating func read(_ source: [Character], style outer: TextStyle, colour outerColour: String?) -> Bool {
            var style = outer
            var colour = outerColour
            var index = 0
            func follows(_ text: String) -> Bool {
                index + text.count <= source.count && String(source[index..<(index + text.count)]) == text
            }
            while index < source.count {
                steps += 1
                guard steps < 2000 else { return false }
                let character = source[index]
                switch character {
                case "{":
                    guard let end = Self.close(source, from: index + 1),
                          read(Array(source[(index + 1)..<end]), style: style, colour: colour) else { return false }
                    index = end + 1
                case "}", "&", "^", "_":
                    return false
                case "%":
                    while index < source.count, !source[index].isNewline { index += 1 }
                    while index < source.count, source[index].isWhitespace { index += 1 }
                case "~":
                    guard add("\u{A0}", style, colour) else { return false }
                    index += 1
                case "#":
                    guard index + 1 < source.count, let number = source[index + 1].wholeNumberValue, number > 0 else { return false }
                    pieces.append(Piece(run: VisualRun(text: "", style: style, colour: colour), argument: number - 1))
                    index += 2
                case "$":
                    index += 1
                    let start = index
                    while index < source.count, source[index] != "$" { index += source[index] == "\\" ? 2 : 1 }
                    guard index < source.count, index > start, addMath(String(source[start..<index])) else { return false }
                    index += 1
                case _ where character.isWhitespace:
                    var lines = 0
                    while index < source.count, source[index].isWhitespace {
                        if source[index].isNewline { lines += 1 }
                        index += 1
                    }
                    guard lines < 2, add(" ", style, colour) else { return false }
                case "\\":
                    index += 1
                    guard index < source.count else { return false }
                    if source[index].isASCII, source[index].isLetter {
                        let start = index
                        while index < source.count, source[index].isASCII, source[index].isLetter { index += 1 }
                        guard index >= source.count || source[index] != "@",
                              command(String(source[start..<index]), source, &index, &style, &colour) else { return false }
                        continue
                    }
                    let symbol = source[index]
                    index += 1
                    switch symbol {
                    case "&", "%", "$", "#", "_", "{", "}":
                        guard add(String(symbol), style, colour) else { return false }
                    case " ", "\n":
                        guard add(" ", style, colour) else { return false }
                    case ",":
                        guard add("\u{2009}", style, colour) else { return false }
                    case "-", "/", "@":
                        break
                    case "(":
                        let start = index
                        while index < source.count, !follows("\\)") { index += 1 }
                        guard index < source.count, addMath(String(source[start..<index])) else { return false }
                        index += 2
                    default:
                        return false
                    }
                default:
                    // Quotes and dashes, as TeX joins them.
                    var text = String(character)
                    if !style.contains(.monospace), let (input, output) = Self.ligatures.first(where: { follows($0.0) }) {
                        index += input.count - 1
                        text = output
                    }
                    guard add(text, style, colour) else { return false }
                    index += 1
                }
            }
            return true
        }

        /// What the command `name`, read as far as `index`, does.
        private mutating func command(_ name: String, _ source: [Character], _ index: inout Int, _ style: inout TextStyle, _ colour: inout String?) -> Bool {
            func skipSpaces(_ index: inout Int) {
                while index < source.count, source[index].isWhitespace { index += 1 }
            }
            if let definition = commands.definitions[name] {
                guard open.count < 8, !open.contains(name) else { return false }
                var values: [String] = []
                for parameter in definition.parameters {
                    var next = index
                    skipSpaces(&next)
                    if case .optional = parameter {
                        guard next < source.count, source[next] == "[" else {
                            values.append(OwnCommands.fallback(parameter))
                            continue
                        }
                        guard let end = source[next...].firstIndex(of: "]") else { return false }
                        values.append(String(source[(next + 1)..<end]))
                        index = end + 1
                    } else {
                        guard let value = Self.argument(source, at: &index) else { return false }
                        values.append(value)
                    }
                }
                if definition.parameters.isEmpty { skipSpaces(&index) }
                open.append(name)
                defer { open.removeLast() }
                return read(Array(OwnCommands.fill(definition.body, with: values)), style: style, colour: colour)
            }
            if let new = VisualScanner.styles[name] {
                guard let value = Self.argument(source, at: &index) else { return false }
                // Emphasis in italics is upright.
                let applied: TextStyle = name == "emph" && style.contains(.italic) ? .upright : new
                return read(Array(value), style: Self.combine(style, applied), colour: colour)
            }
            if let declaration = LayoutScanner.declarations[name] {
                guard declaration.scale == nil else { return false }
                style = Self.combine(style, declaration.style)
                skipSpaces(&index)
                return true
            }
            switch name {
            case "textcolor", "color":
                guard let value = Self.argument(source, at: &index), VisualColours.names.contains(value) else { return false }
                if name == "color" {
                    colour = value
                    skipSpaces(&index)
                    return true
                }
                guard let text = Self.argument(source, at: &index) else { return false }
                return read(Array(text), style: style, colour: value)
            case "ensuremath":
                guard let value = Self.argument(source, at: &index) else { return false }
                return addMath(value)
            case "mbox", "text":
                guard let value = Self.argument(source, at: &index) else { return false }
                return read(Array(value), style: style, colour: colour)
            case "xspace":
                skipSpaces(&index)
                keepsSpace = index >= source.count
                return true
            case "IfNoValueTF", "IfValueTF", "IfNoValueT", "IfValueT", "IfNoValueF", "IfValueF":
                guard let value = Self.argument(source, at: &index), let first = Self.argument(source, at: &index) else { return false }
                let holds = (value == OwnCommands.noValue) == name.hasPrefix("IfNo")
                var other = ""
                if name.hasSuffix("TF") {
                    guard let second = Self.argument(source, at: &index) else { return false }
                    other = second
                }
                let chosen = name.hasSuffix("F") && !name.hasSuffix("TF") ? (holds ? "" : first) : (holds ? first : other)
                return read(Array(chosen), style: style, colour: colour)
            default:
                guard let symbol = Self.symbols[name] else { return false }
                if index + 1 < source.count, source[index] == "{", source[index + 1] == "}" { index += 2 } else { skipSpaces(&index) }
                return add(symbol, style, colour)
            }
        }
    }
}
