//
//  VisualCatalog.swift
//  TexLab
//

import Foundation

/// The theorem-like environments and lists a document has: the usual ones, and those it
/// defines or relabels itself — in the shown file, or elsewhere in its project.
nonisolated struct VisualCatalog: Sendable {
    /// A theorem-like environment.
    nonisolated struct Theorem: Sendable, Equatable {
        /// What the block is called, such as Definition; empty when only its argument says.
        var title: String
        var style: VisualBlock.Style
        /// The arguments its `\begin` takes, as `LayoutScanner.read` describes them.
        var signature = "o"
        /// Which argument is the block's own title.
        var titleArgument: Int? = 0
        /// Whether the title goes on from what the block is called, as in Proof of #1.
        var joinsTitle = false
    }

    /// An environment that lists items.
    nonisolated struct List: Sendable, Equatable {
        nonisolated enum Kind: String, Sendable {
            case itemize, enumerate, description
        }
        var kind: Kind
        /// Options that always apply, from the environment's definition.
        var options = ""
        /// Set in the running text, as `enumerate*` is.
        var isInline = false
    }

    private var theorems: [String: Theorem] = Self.standardTheorems
    private var lists: [String: List] = Self.standardLists
    /// Environments of the document's own whose markers have nothing to show, with the
    /// arguments they take.
    private(set) var plain: [String: String] = [:]
    // External TexLab specialist
    /// The text commands without arguments stand for, by name.
    private(set) var texts: [String: String] = [:]
    /// What `\setlist` sets, and for which lists: names, and levels.
    private var listSettings: [(names: Set<String>, levels: Set<Int>, options: String)] = []

    // MARK: - Standard environments

    private static let words: [VisualBlock.Style: [String: String]] = [
        .result: ["theorem": "Theorem", "lemma": "Lemma", "corollary": "Corollary", "proposition": "Proposition", "conjecture": "Conjecture",
                  "claim": "Claim", "fact": "Fact", "thm": "Theorem", "lem": "Lemma", "cor": "Corollary", "coro": "Corollary",
                  "prop": "Proposition", "conj": "Conjecture"],
        .definition: ["definition": "Definition", "notation": "Notation", "assumption": "Assumption", "axiom": "Axiom",
                      "defn": "Definition", "defi": "Definition", "dfn": "Definition"],
        .example: ["example": "Example", "exmp": "Example", "eg": "Example"],
        .exercise: ["exercise": "Exercise", "problem": "Problem", "question": "Question", "solution": "Solution"],
        .remark: ["remark": "Remark", "note": "Note", "rem": "Remark", "rmk": "Remark"],
        .proof: ["proof": "Proof"],
    ]

    /// More words that say what a block is, for the colour of ones the document defines.
    private static let styleWords: [String: VisualBlock.Style] = {
        var all: [String: VisualBlock.Style] = [:]
        let more: [(VisualBlock.Style, String)] = [
            (.result, "result hypothesis criterion law principle identity postulate property properties sublemma subclaim formula "
                + "teorema lema corollario corolario proposizione proposición théorème lemme corollaire satz hilfssatz korollar folgerung"),
            (.definition, "convention terminology construction setup definizione definición définition begriff annahme"),
            (.example, "counterexample application illustration esempio ejemplo exemple beispiel"),
            (.exercise, "answer hint challenge task activity practice puzzle esercizio ejercicio exercice aufgabe soluzione solución lösung"),
            (.remark, "observation warning intuition motivation comment caution tip summary recall aside osservazione nota observación remarque bemerkung"),
            (.proof, "dimostrazione demostración démonstration preuve beweis"),
        ]
        for (style, names) in more {
            for name in names.split(separator: " ") { all[String(name)] = style }
        }
        for (style, names) in words {
            for name in names.keys { all[name] = style }
        }
        return all
    }()

    private static let standardTheorems: [String: Theorem] = {
        var all: [String: Theorem] = [:]
        for (style, names) in words {
            for (name, title) in names { all[name] = Theorem(title: title, style: style) }
        }
        return all
    }()

    private static let standardLists: [String: List] = {
        var all: [String: List] = [:]
        for (kind, short) in [(List.Kind.itemize, "item"), (.enumerate, "enum"), (.description, "desc")] {
            all[kind.rawValue] = List(kind: kind)
            all[kind.rawValue + "*"] = List(kind: kind, isInline: true)
            // paralist's
            all["compact" + short] = List(kind: kind)
            all["aspara" + short] = List(kind: kind)
            all["inpara" + short] = List(kind: kind, isInline: true)
        }
        return all
    }()

    // MARK: - Reading definitions

    /// The commands that define or relabel environments, with their arguments.
    static let signatures: [String: String] = [
        "newtheorem": "momo", "spnewtheorem": "momo", "newframedtheorem": "momo", "newshadedtheorem": "momo",
        "declaretheorem": "om", "newtcbtheorem": "ommmm", "renewtcbtheorem": "ommmm", "newmdtheoremenv": "omomo", "mdtheorem": "omomo",
        "newenvironment": "moomm", "renewenvironment": "moomm", "newmdenv": "om",
        "NewDocumentEnvironment": "mmmm", "RenewDocumentEnvironment": "mmmm", "ProvideDocumentEnvironment": "mmmm", "DeclareDocumentEnvironment": "mmmm",
        "newtcolorbox": "omoom", "renewtcolorbox": "omoom", "NewTColorBox": "ommm", "DeclareTColorBox": "ommm",
        "theoremstyle": "m", "setlist": "om", "newlist": "mmm", "renewlist": "mmm", "renewcommand": "moom",
        // External TexLab specialist
        "newcommand": "moom", "providecommand": "moom", "DeclareRobustCommand": "moom",
    ]

    private static let commandPattern = try! NSRegularExpression(
        pattern: #"\\("# + signatures.keys.sorted { $0.count > $1.count }.joined(separator: "|") + #")(?![A-Za-z@])\*?"#
    )
    private static let labelCommandPattern = try! NSRegularExpression(pattern: #"^\\label(enum|item)(iii|ii|iv|i)$"#)
    private static let environmentPattern = try! NSRegularExpression(pattern: #"\\begin\s*\{([^{}]+)\}(?:\s*\[([^\]]*)\])?"#)
    private static let titleKeyPattern = try! NSRegularExpression(pattern: #"(?:^|,)\s*(?:frame)?title\s*=\s*(\{(?:[^{}]|\{[^{}]*\})*\}|[^,]*)"#)
    private static let nameKeyPattern = try! NSRegularExpression(pattern: #"(?:^|,)\s*(?:name|title|heading)\s*=\s*(\{(?:[^{}]|\{[^{}]*\})*\}|[^,]*)"#)
    private static let styleKeyPattern = try! NSRegularExpression(pattern: #"(?:^|,)\s*style\s*=\s*\{?([A-Za-z]+)"#)
    private static let boldPattern = try! NSRegularExpression(
        pattern: #"\\(?:textbf|textsc|textit|emph|textsf)\s*\{([^{}]*)\}|\\(?:bfseries|itshape|scshape|bf|it|em)(?![A-Za-z])\s*([^{}\\]+)"#
    )
    private static let parameterPattern = try! NSRegularExpression(pattern: #"#(\d)"#)
    /// Keys of thmtools' `\begin{theorem}[name=Zorn, label=thm:zorn]`.
    private static let keyedOptionsPattern = try! NSRegularExpression(pattern: #"^\s*(?:name|label|restate|continues|note|title)\s*="#)

    private nonisolated struct Command {
        var name: String
        var range: NSRange
        var arguments: [String?]
    }

    private static func commands(in string: NSString) -> [Command] {
        var commands: [Command] = []
        var end = 0
        for match in commandPattern.matches(in: string as String, range: NSRange(location: 0, length: string.length)) {
            // Not one inside another's definition.
            guard match.range.location >= end, !VisualBlockScanner.isCommentedOut(match.range.location, in: string) else { continue }
            let name = string.substring(with: match.range(at: 1))
            guard let signature = signatures[name],
                  let (arguments, stop) = LayoutScanner.read(signature, from: NSMaxRange(match.range), in: string, end: string.length, overLines: true) else { continue }
            // External TexLab specialist
            if signature == "moom", firstMatch(labelCommandPattern, arguments[0] ?? "") == nil, !isText(arguments) { continue }
            end = stop
            commands.append(Command(name: name, range: NSRange(location: match.range.location, length: stop - match.range.location), arguments: arguments))
        }
        return commands
    }

    /// The definitions in a file, as written, for the project to pass on to its other files.
    static func definitionSource(in text: String) -> String {
        let string = text as NSString
        return commands(in: string).map { string.substring(with: $0.range) }.joined(separator: "\n")
    }

    /// Reads the definitions in `string`, after those of the rest of the project.
    init(_ string: NSString, definitions: String = "") {
        for source in [definitions as NSString, string] where source.length > 0 {
            /// The `\theoremstyle` in force, for blocks whose name doesn't say what they are.
            var theoremStyle = "plain"
            for command in Self.commands(in: source) {
                if command.name == "theoremstyle" {
                    theoremStyle = command.arguments[0] ?? "plain"
                } else {
                    read(command, theoremStyle: theoremStyle)
                }
            }
        }
    }

    private mutating func read(_ command: Command, theoremStyle: String) {
        let arguments = command.arguments
        func argument(_ index: Int) -> String { arguments[index] ?? "" }
        switch command.name {
        case "newtheorem", "spnewtheorem", "newframedtheorem", "newshadedtheorem":
            define(argument(0), title: argument(2), theoremStyle: theoremStyle)
        case "newmdtheoremenv", "mdtheorem":
            define(argument(1), title: argument(3), theoremStyle: theoremStyle)
        case "newtcbtheorem", "renewtcbtheorem":
            // \begin{name}[options]{title}{label}
            define(argument(1), title: argument(2), theoremStyle: theoremStyle, signature: "omm", titleArgument: 1)
        case "declaretheorem":
            let options = argument(0)
            let style = Self.firstMatch(Self.styleKeyPattern, options) ?? theoremStyle
            for name in argument(1).split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) {
                let title = Self.firstMatch(Self.nameKeyPattern, options) ?? name.prefix(1).uppercased() + name.dropFirst()
                define(name, title: title, theoremStyle: style)
            }
        case "newenvironment", "renewenvironment":
            defineEnvironment(argument(0), signature: Self.signature(count: arguments[1], hasDefault: arguments[2] != nil), body: argument(3))
        case "NewDocumentEnvironment", "RenewDocumentEnvironment", "ProvideDocumentEnvironment", "DeclareDocumentEnvironment":
            defineEnvironment(argument(0), signature: Self.signature(specification: argument(1)), body: argument(2))
        case "newtcolorbox", "renewtcolorbox":
            defineBox(argument(1), signature: Self.signature(count: arguments[2], hasDefault: arguments[3] != nil), options: argument(4))
        case "NewTColorBox", "DeclareTColorBox":
            defineBox(argument(1), signature: Self.signature(specification: argument(2)), options: argument(3))
        case "newmdenv":
            defineBox(argument(1), signature: "o", options: argument(0))
        case "newlist", "renewlist":
            let type = argument(1)
            if let kind = List.Kind(rawValue: type.replacingOccurrences(of: "*", with: "")) {
                lists[argument(0)] = List(kind: kind, isInline: type.hasSuffix("*"))
            }
        case "setlist":
            var names: Set<String> = []
            var levels: Set<Int> = []
            for part in argument(0).split(separator: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                if let level = Int(part) { levels.insert(level) } else { names.insert(part) }
            }
            listSettings.append((names, levels, argument(1)))
        // External TexLab specialist
        case "newcommand", "providecommand", "DeclareRobustCommand":
            defineText(arguments, isNew: command.name == "providecommand")
        case "renewcommand":
            defineText(arguments, isNew: false)
            let name = argument(0) as NSString
            guard let match = Self.labelCommandPattern.firstMatch(in: argument(0), range: NSRange(location: 0, length: name.length)) else { return }
            let level = ["i": 1, "ii": 2, "iii": 3, "iv": 4][name.substring(with: match.range(at: 2))] ?? 1
            // Before what \setlist says, which takes over from it.
            listSettings.insert(([match.range(at: 1).length == 4 && argument(0).hasPrefix("\\labelenum") ? "enumerate" : "itemize"], [level], "label={\(argument(3))}"), at: 0)
        default:
            break
        }
    }

    // External TexLab specialist
    private static let allowedPattern = try! NSRegularExpression(
        pattern: #"\\(?:textbf|textit|emph|textsc|textsf|textrm|textup|textnormal|texttt)\s*(?=\{)|\\[&%$#_ ,]|\\(?:LaTeX|TeX|dots|ldots)(?![A-Za-z])(?:\{\})?|\\[A-Za-z]+(?![A-Za-z@])(?:\{\})?"#
    )
    private static let textSymbols = ["\\LaTeX": "LaTeX", "\\TeX": "TeX", "\\dots": "…", "\\ldots": "…", "\\ ": " ", "\\,": "\u{2009}"]

    /// Whether a definition without arguments may stand for text rather than markup.
    private static func isText(_ arguments: [String?]) -> Bool {
        guard arguments.count == 4, arguments[1] == nil, let name = arguments[0], name.hasPrefix("\\"),
              let body = arguments[3], !body.isEmpty, body.count <= 300 else { return false }
        return !body.contains { "$#^\n".contains($0) }
    }

    private mutating func defineText(_ arguments: [String?], isNew: Bool) {
        guard let name = arguments[0]?.dropFirst(), !name.isEmpty else { return }
        if isNew, texts[String(name)] != nil { return }
        texts[String(name)] = Self.isText(arguments) ? text(of: arguments[3] ?? "") : nil
    }

    /// The text a definition stands for, or nil when it has other commands in it.
    private func text(of body: String) -> String? {
        let string = body as NSString
        var result = ""
        var index = 0
        func plain(_ range: NSRange) -> String {
            string.substring(with: range).filter { $0 != "{" && $0 != "}" }
                .replacingOccurrences(of: "---", with: "—").replacingOccurrences(of: "--", with: "–")
                .replacingOccurrences(of: "``", with: "“").replacingOccurrences(of: "''", with: "”")
                .replacingOccurrences(of: "`", with: "‘").replacingOccurrences(of: "'", with: "’")
                .replacingOccurrences(of: "~", with: "\u{A0}")
        }
        for match in Self.allowedPattern.matches(in: body, range: NSRange(location: 0, length: string.length)) {
            result += plain(NSRange(location: index, length: match.range.location - index))
            index = NSMaxRange(match.range)
            let command = string.substring(with: match.range).replacingOccurrences(of: "{}", with: "")
            if let symbol = Self.textSymbols[command] {
                result += symbol
            } else if let other = texts[String(command.dropFirst())] {
                result += other
            } else if command.count == 2, let character = command.last, "&%$#_".contains(character) {
                result.append(character)
            } else if string.length > index, string.character(at: index) == Char.openBrace, command.hasPrefix("\\text") || command.hasPrefix("\\emph") {
                continue
            } else {
                return nil
            }
        }
        result += plain(NSRange(location: index, length: string.length - index))
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty || result.contains("\\") ? nil : result
    }

    private static func firstMatch(_ pattern: NSRegularExpression, _ text: String) -> String? {
        let string = text as NSString
        guard let match = pattern.firstMatch(in: text, range: NSRange(location: 0, length: string.length)) else { return nil }
        for index in 1..<max(match.numberOfRanges, 1) where match.range(at: index).location != NSNotFound {
            return string.substring(with: match.range(at: index))
        }
        return string.substring(with: match.range)
    }

    /// `[2][default]` as arguments: the first is optional when it has a default.
    private static func signature(count: String?, hasDefault: Bool) -> String {
        let count = min(max(Int((count ?? "").trimmingCharacters(in: .whitespaces)) ?? 0, 0), 9)
        guard count > 0 else { return "" }
        return hasDefault ? "o" + String(repeating: "m", count: count - 1) : String(repeating: "m", count: count)
    }

    /// xparse's `O{} m o` as arguments, as far as it's braces and brackets.
    private static func signature(specification: String) -> String {
        var signature = ""
        var depth = 0
        for character in specification {
            if character == "{" { depth += 1 } else if character == "}" { depth -= 1 } else if depth == 0 {
                if character == "m" { signature += "m" } else if character == "o" || character == "O" { signature += "o" }
            }
        }
        return signature
    }

    // MARK: Defining

    private static func plainTitle(_ source: String) -> String {
        OutlineParser.cleanTitle(source).replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: " .:–—-"))
    }

    /// What a block is, from the words it's called by: "Main Theorem" is a theorem.
    private static func style(for title: String, name: String) -> VisualBlock.Style? {
        let words = title.lowercased().split { !$0.isLetter }.map(String.init)
        for word in words.reversed() + [name.lowercased().filter(\.isLetter)] {
            if let style = styleWords[word] ?? (word.hasSuffix("s") ? styleWords[String(word.dropLast())] : nil) { return style }
        }
        return nil
    }

    private mutating func define(_ rawName: String, title rawTitle: String, theoremStyle: String, signature: String = "o", titleArgument: Int? = 0) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var title = Self.plainTitle(rawTitle)
        if title.isEmpty { title = Self.standardTheorems[name]?.title ?? name.prefix(1).uppercased() + name.dropFirst() }
        let fallback: VisualBlock.Style = theoremStyle == "definition" ? .definition : theoremStyle == "remark" ? .remark : .result
        theorems[name] = Theorem(title: title, style: Self.style(for: title, name: name) ?? fallback, signature: signature, titleArgument: titleArgument)
        plain[name] = nil
    }

    /// An environment made with `\newenvironment`: a block if it starts one or says what it
    /// is in bold, a list if it starts one, and otherwise markers with nothing to show.
    private mutating func defineEnvironment(_ rawName: String, signature: String, body: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let string = body as NSString
        for match in Self.environmentPattern.matches(in: body, range: NSRange(location: 0, length: string.length)) {
            let inner = string.substring(with: match.range(at: 1))
            let options = match.range(at: 2).location == NSNotFound ? "" : string.substring(with: match.range(at: 2))
            if let list = lists[inner] {
                lists[name] = List(kind: list.kind, options: options.contains("#") ? list.options : options, isInline: list.isInline)
                return
            }
            let base = inner.hasSuffix("*") ? String(inner.dropLast()) : inner
            if LayoutScanner.sourceEnvironments.contains(base) || LaTeXLanguage.mathEnvironments.contains(inner) || LaTeXLanguage.verbatimEnvironments.contains(inner) {
                // Its body isn't text.
                return
            }
            if let known = theorem(for: inner) {
                let parameter = Self.firstMatch(Self.parameterPattern, options).flatMap { Int($0) }
                let literal = Self.plainTitle(options.replacingOccurrences(of: #"#\d"#, with: "", options: .regularExpression))
                theorems[name] = Theorem(
                    title: literal.isEmpty ? known.title : literal, style: Self.style(for: literal, name: name) == .exercise ? .exercise : known.style,
                    signature: signature, titleArgument: parameter.map { $0 - 1 }, joinsTitle: parameter != nil && !literal.isEmpty
                )
                return
            }
        }
        let bold = Self.firstMatch(Self.boldPattern, body)
        let title = bold.map { Self.plainTitle($0.replacingOccurrences(of: "#", with: "").filter { !$0.isNumber }) } ?? ""
        if let standard = Self.standardTheorems[name] {
            theorems[name] = Theorem(title: title.isEmpty ? standard.title : title, style: standard.style, signature: signature, titleArgument: signature.isEmpty ? nil : 0)
        } else if !title.isEmpty || Self.styleWords[name.lowercased()] != nil {
            let shown = title.isEmpty ? name.prefix(1).uppercased() + name.dropFirst() : title
            theorems[name] = Theorem(title: shown, style: Self.style(for: shown, name: name) ?? .remark, signature: signature, titleArgument: signature.isEmpty ? nil : 0)
        } else {
            plain[name] = signature
        }
    }

    /// A box made with tcolorbox or mdframed, titled by its options.
    private mutating func defineBox(_ rawName: String, signature: String, options: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let source = Self.firstMatch(Self.titleKeyPattern, options) ?? ""
        let parameter = Self.firstMatch(Self.parameterPattern, source).flatMap { Int($0) }
        let literal = Self.plainTitle(source.replacingOccurrences(of: #"#\d"#, with: "", options: .regularExpression))
        var title = literal
        if title.isEmpty {
            title = Self.standardTheorems[name]?.title ?? (parameter == nil ? name.prefix(1).uppercased() + name.dropFirst() : "")
        }
        theorems[name] = Theorem(title: title, style: Self.style(for: title, name: name) ?? .remark, signature: signature, titleArgument: parameter.map { $0 - 1 })
    }

    // MARK: - Asking

    /// The theorem-like environment called `environment`, starred or not.
    func theorem(for environment: String) -> Theorem? {
        if let theorem = theorems[environment] { return theorem }
        return environment.hasSuffix("*") ? theorems[String(environment.dropLast())] : nil
    }

    func list(for environment: String) -> List? {
        lists[environment]
    }

    /// The heading of the block whose `\begin{…}` ends at `location`: what it is, its own
    /// title, and where the arguments end.
    func heading(of theorem: Theorem, at location: Int, in string: NSString) -> (text: String, title: String?, end: Int) {
        var end = location
        var title: String?
        if let (arguments, stop) = LayoutScanner.read(theorem.signature, from: location, in: string, end: string.length) {
            end = stop
            if let index = theorem.titleArgument, index < arguments.count, var source = arguments[index] {
                if theorem.signature == "o", Self.firstMatch(Self.keyedOptionsPattern, source) != nil {
                    source = Self.firstMatch(Self.nameKeyPattern, source) ?? ""
                }
                let text = OutlineParser.cleanTitle(source).replacingOccurrences(of: "$", with: "")
                title = text.isEmpty ? nil : text
            }
        }
        if theorem.title.isEmpty { return (title ?? String(localized: "Note"), nil, end) }
        if theorem.joinsTitle { return ([theorem.title, title ?? ""].filter { !$0.isEmpty }.joined(separator: " "), nil, end) }
        // \begin{proof}[Proof of the lemma] replaces the word.
        if theorem.style == .proof, let title { return (title, nil, end) }
        return (theorem.title, title, end)
    }

    /// How a list labels its items: what the document sets for its kind and level, then its
    /// own options.
    func format(of name: String, list: List, level: Int, options: String) -> ListFormat {
        let settings = listSettings.filter { setting in
            (setting.names.isEmpty || setting.names.contains(name) || (setting.names.contains(list.kind.rawValue) && Self.standardLists[name] != nil))
                && (setting.levels.isEmpty || setting.levels.contains(level))
        }
        return ListFormat(settings: settings.map(\.options) + [list.options], own: options)
    }
}

/// How a list labels its items: enumitem's `[label=(\roman*)]`, the short `[(a)]` of
/// enumerate and shortlabels, or a definition such as `\labelenumi`.
nonisolated struct ListFormat: Sendable, Equatable {
    var start = 1
    var resumes = false
    var isBold = false
    /// The label, with stand-ins from the private use area where the numbers go.
    private var template: String?

    private static let counters = ["roman", "Roman", "alph", "Alph", "arabic"]
    private static let counterPattern = try! NSRegularExpression(
        pattern: #"\\(roman|Roman|alph|Alph|arabic)\s*(?:\*|\{\s*(?:\*|[A-Za-z]*?(iii|ii|iv|i))\s*\})|\\(theenum|labelenum)(iii|ii|iv|i)(?![A-Za-z])"#
    )
    private static let shorthand: [Character: Int] = ["i": 0, "I": 1, "a": 2, "A": 3, "1": 4]
    /// Stands for the label of the list this one is in.
    private static let parentLabel: Character = "\u{E0FF}"

    private static let symbolPattern = try! NSRegularExpression(pattern: #"\\ding\s*\{(\d+)\}|\\([A-Za-z]+)|---|--"#)
    private static let symbols: [String: String] = [
        "textbullet": "•", "bullet": "•", "circ": "◦", "bigcirc": "○", "ast": "∗", "textasteriskcentered": "∗", "star": "⋆", "bigstar": "★",
        "checkmark": "✓", "triangleright": "▹", "blacktriangleright": "▸", "triangleleft": "◃", "diamond": "⋄", "Diamond": "◇", "blacklozenge": "◆",
        "cdot": "·", "textperiodcentered": "·", "to": "→", "rightarrow": "→", "Rightarrow": "⇒", "square": "□", "Box": "□", "blacksquare": "■",
        "dagger": "†", "ddagger": "‡", "textendash": "–", "textemdash": "—", "S": "§", "P": "¶", "times": "×", "quad": " ",
    ]
    private static let dingbats: [String: String] = [
        "43": "☞", "51": "✓", "52": "✔", "53": "✕", "54": "✖", "55": "✗", "56": "✘", "70": "✦", "72": "★", "108": "●", "110": "■", "118": "❖", "223": "➙", "228": "➤",
    ]

    /// `settings` apply in order, then the list's `own` options, which can be short ones.
    init(settings: [String], own: String) {
        for options in settings { apply(options, isOwn: false) }
        // Only the list's own options say where it starts.
        start = 1
        resumes = false
        apply(own, isOwn: true)
        if template?.isEmpty == true { template = nil }
    }

    private mutating func apply(_ options: String, isOwn: Bool) {
        for (index, option) in Self.split(options).enumerated() {
            let parts = option.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let key = parts[0]
            if parts.count == 2, key.allSatisfy({ $0.isLetter || $0 == "*" || $0 == " " }) {
                switch key {
                case "label", "label*":
                    template = (key == "label*" ? String(Self.parentLabel) : "") + Self.template(from: parts[1])
                    isBold = Self.isBold(parts[1])
                case "start": start = Int(parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "{}"))) ?? 1
                case "font" where Self.isBold(parts[1]): isBold = true
                default: break
                }
            } else if key == "resume" || key == "resume*" {
                resumes = true
            } else if isOwn, index == 0 {
                // [(a)], [i.], [Step 1:] or [--]: one letter or number says how to count.
                if Self.counterPattern.firstMatch(in: key, range: NSRange(location: 0, length: (key as NSString).length)) != nil {
                    template = Self.template(from: key)
                    isBold = Self.isBold(key)
                } else if let short = Self.shortTemplate(Self.plainText(key), source: key) {
                    template = short
                    isBold = Self.isBold(key)
                }
            }
        }
    }

    private static func isBold(_ source: String) -> Bool {
        source.contains("\\textbf") || source.contains("\\bfseries") || source.contains("\\bf")
    }

    /// The label for short options: the mark that stands alone, not part of a word, counts.
    private static func shortTemplate(_ text: String, source: String) -> String? {
        var characters = Array(text)
        for index in characters.indices {
            guard let kind = shorthand[characters[index]] else { continue }
            let before = index > 0 ? characters[index - 1] : " "
            let after = index + 1 < characters.count ? characters[index + 1] : " "
            guard !before.isLetter, !before.isNumber, !after.isLetter, !after.isNumber else { continue }
            characters[index] = stand(kind: kind, level: nil)
            return String(characters)
        }
        // A word alone is an option such as noitemsep; a symbol is a bullet.
        return !text.isEmpty && !text.contains { $0.isLetter || $0.isNumber } ? text : nil
    }

    private static func stand(kind: Int, level: Int?) -> Character {
        Character(Unicode.Scalar(UInt32(0xE000 + (level ?? 0) * 8 + kind)) ?? "?")
    }

    private static func template(from source: String) -> String {
        let string = source as NSString
        var result = ""
        var index = 0
        for match in counterPattern.matches(in: source, range: NSRange(location: 0, length: string.length)) {
            result += string.substring(with: NSRange(location: index, length: match.range.location - index))
            func level(_ group: Int) -> Int? {
                guard match.range(at: group).location != NSNotFound else { return nil }
                return ["i": 1, "ii": 2, "iii": 3, "iv": 4][string.substring(with: match.range(at: group))]
            }
            if match.range(at: 1).location != NSNotFound {
                let kind = counters.firstIndex(of: string.substring(with: match.range(at: 1))) ?? 4
                result.append(stand(kind: kind, level: level(2)))
            } else if string.substring(with: match.range(at: 3)) == "labelenum" {
                result.append(parentLabel)
            } else {
                // \theenumi, as LaTeX numbers each level: 1, a, i, A.
                let level = level(4) ?? 1
                result.append(stand(kind: [4, 2, 0, 3][level - 1], level: level))
            }
            index = NSMaxRange(match.range)
        }
        return plainText(result + string.substring(from: index))
    }

    /// The label of an item. `numbers` counts the items of each list of this kind around it,
    /// outermost first and its own last.
    func label(for numbers: [Int], parent: String?) -> String? {
        guard let template, let own = numbers.last else { return nil }
        return template.map { character -> String in
            if character == Self.parentLabel { return parent ?? "" }
            guard let value = character.unicodeScalars.first?.value, (0xE000..<0xE028).contains(value) else { return String(character) }
            let code = Int(value - 0xE000)
            let level = code / 8
            let number = level == 0 ? own : level <= numbers.count ? numbers[level - 1] : 1
            switch code % 8 {
            case 0: return VisualScanner.roman(number)
            case 1: return VisualScanner.roman(number).uppercased()
            case 2: return VisualScanner.letters(number, uppercase: false)
            case 3: return VisualScanner.letters(number, uppercase: true)
            default: return String(number)
            }
        }.joined()
    }

    /// A label's text without markup, with the symbols lists often use.
    static func plainText(_ source: String) -> String {
        let string = source as NSString
        var result = ""
        var index = 0
        for match in symbolPattern.matches(in: source, range: NSRange(location: 0, length: string.length)) {
            let whole = string.substring(with: match.range)
            let symbol: String?
            if whole == "---" {
                symbol = "—"
            } else if whole == "--" {
                symbol = "–"
            } else if match.range(at: 1).location != NSNotFound {
                symbol = dingbats[string.substring(with: match.range(at: 1))] ?? "•"
            } else {
                symbol = symbols[string.substring(with: match.range(at: 2))]
            }
            guard let symbol else { continue }
            result += string.substring(with: NSRange(location: index, length: match.range.location - index)) + symbol
            index = NSMaxRange(match.range)
        }
        return OutlineParser.cleanTitle(result + string.substring(from: index)).replacingOccurrences(of: "$", with: "")
    }

    /// The options, separated at the commas outside braces.
    private static func split(_ options: String) -> [String] {
        var parts = [""]
        var depth = 0
        for character in options {
            if character == "{" { depth += 1 }
            if character == "}" { depth -= 1 }
            if character == ",", depth == 0 {
                parts.append("")
            } else {
                parts[parts.count - 1].append(character)
            }
        }
        return parts
    }
}
