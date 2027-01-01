//
//  LayoutScanner.swift
//  TexLab
//

import Foundation

/// A length in the source, at TeX's usual 10 pt text size, so the editor can scale it to
/// its own.
nonisolated struct VisualLength: Sendable, Equatable {
    var points: Double
    /// The part that depends on the width of the text, as in `0.5\linewidth`.
    var fraction: Double = 0

    /// What `\vfill` and other stretchable space shows as: a page has no fixed height here.
    static let stretch: Double = 24

    private static let units: [String: Double] = [
        "pt": 1, "bp": 1.00375, "mm": 2.845, "cm": 28.45, "in": 72.27, "pc": 12,
        "ex": 4.3, "em": 10, "dd": 1.07, "cc": 12.84, "mu": 0.56, "sp": 0,
    ]
    private static let registers: [String: Double] = [
        "\\baselineskip": 12, "\\smallskipamount": 3, "\\medskipamount": 6, "\\bigskipamount": 12,
        "\\parskip": 6, "\\parindent": 15, "\\topsep": 8, "\\itemsep": 4, "\\columnsep": 10, "\\textheight": 550,
    ]
    private static let widths: Set<String> = ["\\linewidth", "\\textwidth", "\\columnwidth", "\\hsize", "\\paperwidth"]
    private static let pattern = try! NSRegularExpression(pattern: #"^\s*([-+]?)\s*(\d*[.,]?\d*)\s*(\\[A-Za-z]+|[a-z]{2})"#)

    init(points: Double, fraction: Double = 0) {
        self.points = points
        self.fraction = fraction
    }

    /// Reads `1.5cm`, `-6pt plus 2pt`, `0.4\textwidth` or `\fill`; nil if it's anything else.
    init?(_ source: String) {
        if source.contains("\\fill") || source.contains("\\stretch") {
            self.init(points: Self.stretch)
            return
        }
        let string = source as NSString
        guard let match = Self.pattern.firstMatch(in: source, range: NSRange(location: 0, length: string.length)) else { return nil }
        let digits = string.substring(with: match.range(at: 2)).replacingOccurrences(of: ",", with: ".")
        let unit = string.substring(with: match.range(at: 3))
        let sign: Double = string.substring(with: match.range(at: 1)) == "-" ? -1 : 1
        if unit.hasPrefix("\\") {
            guard let factor = digits.isEmpty ? 1 : Double(digits) else { return nil }
            if Self.widths.contains(unit) {
                self.init(points: 0, fraction: sign * factor)
            } else if let points = Self.registers[unit] {
                self.init(points: sign * factor * points)
            } else {
                return nil
            }
        } else {
            guard let value = Double(digits), let points = Self.units[unit] else { return nil }
            self.init(points: sign * value * points)
        }
    }
}

/// The room a layout command makes, in points at 10 pt text.
nonisolated struct VisualSpace: Sendable, Equatable {
    /// Room on the line, as `\quad` makes.
    var horizontal: Double = 0
    /// Room between lines, as `\medskip` makes.
    var vertical: Double = 0
    /// Starts a new line, as `\\` does.
    var breaksLine = false
}

/// How paragraphs are set, from an environment or a declaration such as `\centering`.
nonisolated struct VisualAlignment: Sendable, Equatable {
    nonisolated enum Kind: Sendable, Equatable {
        case centred
        case trailing
        /// Set in from both sides, as quotations are.
        case quoted
        /// A list, whose items hang beside their bullets or numbers.
        case list
        /// A table or drawing, whose source stays lined up at the leading edge.
        case source
    }

    var range: NSRange
    var kind: Kind

    /// The same paragraphs after an edit.
    func adjusted(editedRange: NSRange, changeInLength delta: Int) -> VisualAlignment {
        VisualAlignment(range: range.adjusted(editedRange: editedRange, changeInLength: delta), kind: kind)
    }
}

nonisolated extension NSRange {
    /// Where this range's text is after an edit put `editedRange` in place of text whose
    /// length differed by `delta`.
    func adjusted(editedRange: NSRange, changeInLength delta: Int) -> NSRange {
        let oldEnd = NSMaxRange(editedRange) - delta
        func moved(_ location: Int) -> Int {
            location >= oldEnd ? location + delta : min(location, editedRange.location)
        }
        let start = moved(location)
        return NSRange(location: start, length: max(moved(NSMaxRange(self)) - start, 0))
    }
}

/// Finds the commands that lay text out rather than say something — skips and spaces, line
/// breaks, indents, rules, alignment, type sizes, page settings — so the Visual editor can
/// show what they do in place of the commands.
nonisolated enum LayoutScanner {
    /// What a command does to the text around it.
    nonisolated enum Effect: Equatable {
        /// Nothing the editor shows, or something shown another way, such as centring.
        case none
        case vertical(Double)
        case horizontal(Double)
        /// `\\`, with the extra space of `\\[6pt]`.
        case lineBreak(Double)
        /// `\par`.
        case paragraph
        case rule(width: VisualLength, height: Double)
    }

    nonisolated struct Token: Equatable {
        /// The command and its arguments.
        var core: NSRange
        /// `core` and the spaces after it that TeX skips.
        var range: NSRange
        var effect: Effect
        /// The command's name, or the brace or character itself.
        var name: String
    }

    // MARK: - Commands

    /// The arguments a command takes: `m` in braces, `o` in optional brackets, `d` a length
    /// written after it, `r` a length assigned to it.
    private static let arguments: [String: String] = {
        var all: [String: String] = [:]
        for name in ["noindent", "centering", "raggedright", "raggedleft", "justifying", "sloppy", "fussy", "leavevmode", "relax",
                     "null", "samepage", "strut", "allowbreak", "goodbreak", "filbreak", "nobreak", "raggedbottom", "flushbottom",
                     "frenchspacing", "nonfrenchspacing", "boldmath", "unboldmath", "phantomsection", "ignorespaces", "unskip",
                     "singlespacing", "onehalfspacing", "doublespacing", "selectfont", "frontmatter", "mainmatter", "backmatter",
                     "FloatBarrier", "balance", "negthinspace",
                     "smallskip", "medskip", "bigskip", "smallbreak", "medbreak", "bigbreak", "vfill", "vfil", "par", "newline",
                     "indent", "quad", "qquad", "enspace", "enskip", "thinspace", "space", "nobreakspace", "hfill", "hfil",
                     "hrule", "hrulefill", "dotfill"] {
            all[name] = ""
        }
        for name in declarations.keys { all[name] = "" }
        for name in ["vspace", "addvspace", "hspace", "thispagestyle", "pagestyle", "pagenumbering", "setstretch", "linespread",
                     "enlargethispage", "hyphenation", "markright", "hypersetup", "needspace", "stepcounter", "refstepcounter"] {
            all[name] = "m"
        }
        for name in ["setlength", "addtolength", "setcounter", "addtocounter", "addtocontents", "markboth"] { all[name] = "mm" }
        for name in ["nopagebreak", "nolinebreak", "linebreak"] { all[name] = "o" }
        for name in ["vskip", "hskip"] { all[name] = "d" }
        for name in ["parindent", "parskip", "baselineskip"] { all[name] = "r" }
        all["addcontentsline"] = "mmm"
        all["captionsetup"] = "om"
        all["rule"] = "omm"
        // Definitions say nothing themselves.
        for (name, signature) in VisualCatalog.signatures { all[name] = signature }
        for name in ["newcommand", "providecommand", "DeclareRobustCommand"] { all[name] = "moom" }
        for name in ["tikzset", "pgfplotsset", "lstset", "graphicspath", "usetikzlibrary", "tcbset", "mdfsetup"] { all[name] = "m" }
        all["DeclareMathOperator"] = "mm"
        all["definecolor"] = "mmm"
        all["newcounter"] = "mo"
        return all
    }()

    /// Declarations that change the type, and how.
    static let declarations: [String: (style: TextStyle, scale: Double?)] = [
        "tiny": ([], 0.65), "scriptsize": ([], 0.75), "footnotesize": ([], 0.85), "small": ([], 0.92), "normalsize": ([], 1),
        "large": ([], 1.15), "Large": ([], 1.3), "LARGE": ([], 1.5), "huge": ([], 1.7), "Huge": ([], 1.9),
        "bfseries": (.bold, nil), "bf": (.bold, nil), "itshape": (.italic, nil), "slshape": (.italic, nil), "it": (.italic, nil),
        "sl": (.italic, nil), "em": (.italic, nil), "scshape": (.smallCaps, nil), "sc": (.smallCaps, nil),
        "ttfamily": (.monospace, nil), "tt": (.monospace, nil), "sffamily": (.sansSerif, nil), "sf": (.sansSerif, nil),
        "rmfamily": (.serif, nil), "rm": (.serif, nil), "upshape": (.upright, nil), "mdseries": (.medium, nil),
        "normalfont": ([.upright, .medium], nil),
    ]

    /// Commands whose arguments aren't text, so nothing in them is layout.
    private static let opaqueCommands: Set<String> = LaTeXLanguage.referenceCommands.union([
        "begin", "end", "href", "def",
    ])

    /// Environments that lay their source out in columns, where `\\` and spaces belong to
    /// the source.
    static let sourceEnvironments: Set<String> = [
        "tabular", "tabularx", "tabulary", "longtable", "supertabular", "tblr", "longtblr", "tabbing", "array", "tikzpicture",
        "circuitikz", "forest", "picture", "axis", "algorithmic", "algorithm", "algorithm2e",
    ]
    private static let floats: Set<String> = ["figure", "table", "wrapfigure", "wraptable", "subfigure", "subtable"]
    private static let quotes: Set<String> = ["quote", "quotation", "verse"]

    private static let prosePattern = try! NSRegularExpression(
        pattern: #"^(?:[A-Za-z]|\\(?:part|chapter|section|subsection|subsubsection|paragraph|begin|item)\b)"#, options: [.anchorsMatchLines]
    )

    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"^\\(?:(?:re)?newcommand|providecommand|DeclareMathOperator|usepackage|RequirePackage|Provides(?:Package|Class)|newtheorem|(?:re)?newenvironment|def|setlist|hypersetup)(?![A-Za-z])"#,
        options: [.anchorsMatchLines]
    )

    /// Whether the file is only settings and definitions, such as a preamble kept apart. It
    /// shows its source: it would look empty otherwise.
    private static func isPreamble(_ string: NSString) -> Bool {
        let whole = NSRange(location: 0, length: string.length)
        return string.range(of: "\\begin{document}").location == NSNotFound
            && definitionPattern.firstMatch(in: string as String, range: whole) != nil
            && prosePattern.firstMatch(in: string as String, range: whole) == nil
    }

    private static let environmentPattern = try! NSRegularExpression(
        pattern: #"\\(begin|end)\s*\{([^{}\n]+)\}|\\(centering|raggedleft)(?![A-Za-z@])"#
    )
    private static let dimensionPattern = try! NSRegularExpression(
        pattern: #"\G\s*=?\s*[-+]?\s*(?:\d*\.?\d+\s*(?:pt|bp|mm|cm|in|pc|ex|em|dd|cc|mu|sp)|\d*\.?\d*\\[A-Za-z]+)(?:\s+(?:plus|minus)\s+[\d.]+\s*[a-z]+)*"#
    )

    // MARK: - Tokens

    /// The layout commands in `range`, in source order.
    static func tokens(in string: NSString, range: NSRange, excluding exclusions: Exclusions) -> [Token] {
        var tokens: [Token] = []
        var closings: Set<Int> = []
        let end = NSMaxRange(range)
        var index = range.location

        func character(_ location: Int) -> unichar? {
            location < end ? string.character(at: location) : nil
        }
        func skippingSpaces(from location: Int) -> Int {
            var next = location
            while let c = character(next), c == Char.space || c == Char.tab { next += 1 }
            return next
        }
        func add(from start: Int, to stop: Int, effect: Effect, name: String, skipsSpaces: Bool) {
            let core = NSRange(location: start, length: stop - start)
            guard !exclusions.overlaps(core) else { return }
            let last = skipsSpaces ? skippingSpaces(from: stop) : stop
            tokens.append(Token(core: core, range: NSRange(location: start, length: last - start), effect: effect, name: name))
        }

        while index < end {
            let c = string.character(at: index)
            switch c {
            case Char.percent:
                while let next = character(index), next != Char.newline { index += 1 }
            case Char.tilde:
                add(from: index, to: index + 1, effect: .horizontal(3.3), name: "~", skipsSpaces: false)
                index += 1
            case Char.openBrace:
                // A group that starts with a declaration, as in {\Large …}, only limits it.
                let inside = skippingSpaces(from: index + 1)
                if let name = commandName(at: inside, in: string, end: end), startsGroup(name),
                   let close = closingBrace(from: index + 1, in: string, limit: end) {
                    closings.insert(close)
                    add(from: index, to: index + 1, effect: .none, name: "{", skipsSpaces: true)
                }
                index += 1
            case Char.closeBrace:
                if closings.remove(index) != nil {
                    add(from: index, to: index + 1, effect: .none, name: "}", skipsSpaces: false)
                }
                index += 1
            case Char.backslash:
                let start = index
                guard let name = commandName(at: start, in: string, end: end) else {
                    index = scanControlSymbol(at: start, in: string, end: end, add: add)
                    continue
                }
                var next = start + 1 + (name as NSString).length
                if character(next) == Char.star { next += 1 }
                index = next
                if opaqueCommands.contains(name) {
                    index = skipArguments(from: next, in: string, end: end)
                    continue
                }
                guard let signature = arguments[name], let (values, stop) = read(signature, from: next, in: string, end: end) else { continue }
                var last = stop
                if signature.isEmpty, character(last) == Char.openBrace, character(last + 1) == Char.closeBrace {
                    last += 2
                }
                let effect = effect(of: name, arguments: values)
                var skipsSpaces = true
                if case .horizontal = effect { skipsSpaces = last == next && signature.isEmpty }
                add(from: start, to: last, effect: effect, name: name, skipsSpaces: skipsSpaces)
                index = last
            default:
                index += 1
            }
        }
        return tokens
    }

    /// `\\`, `\,` and the like. Returns where to go on from.
    private static func scanControlSymbol(at start: Int, in string: NSString, end: Int, add: (Int, Int, Effect, String, Bool) -> Void) -> Int {
        guard start + 1 < end else { return start + 1 }
        var next = start + 2
        let horizontal: Double
        switch string.character(at: start + 1) {
        case Char.backslash:
            if next < end, string.character(at: next) == Char.star { next += 1 }
            var extra = 0.0
            if let (values, stop) = read("o", from: next, in: string, end: end), let value = values[0], let length = VisualLength(value) {
                extra = length.points
                next = stop
            }
            add(start, next, .lineBreak(extra), "\\", true)
            return next
        case Char.space: horizontal = 3.3
        case Char.comma: horizontal = 1.7
        case 0x3A: horizontal = 2.2 // \:
        case 0x3B: horizontal = 2.8 // \;
        case 0x21, 0x2F, 0x2D, Char.at: horizontal = 0 // \! \/ \- \@
        default: return next
        }
        add(start, next, horizontal > 0 ? .horizontal(horizontal) : .none, "space", false)
        return next
    }

    private static func effect(of name: String, arguments: [String?]) -> Effect {
        func length(_ index: Int) -> VisualLength? {
            index < arguments.count ? arguments[index].flatMap { VisualLength($0) } : nil
        }
        switch name {
        case "smallskip", "smallbreak": return .vertical(3)
        case "medskip", "medbreak": return .vertical(6)
        case "bigskip", "bigbreak": return .vertical(12)
        case "vfill", "vfil": return .vertical(VisualLength.stretch)
        case "vspace", "addvspace", "vskip": return .vertical(length(0)?.points ?? 12)
        case "hspace", "hskip":
            guard let value = length(0) else { return .horizontal(10) }
            return .horizontal(value.points + value.fraction * 345)
        case "quad": return .horizontal(10)
        case "qquad": return .horizontal(20)
        case "enspace", "enskip": return .horizontal(5)
        case "thinspace": return .horizontal(1.7)
        case "space", "nobreakspace": return .horizontal(3.3)
        case "indent": return .horizontal(15)
        case "hfill", "hfil": return .horizontal(40)
        case "par": return .paragraph
        case "newline", "linebreak": return .lineBreak(0)
        case "hrule": return .rule(width: VisualLength(points: 0, fraction: 1), height: 0.4)
        case "hrulefill", "dotfill": return .rule(width: VisualLength(points: 0, fraction: 0.3), height: 0.4)
        case "rule":
            guard let width = length(1), let height = length(2) else { return .none }
            // Without a width or a height it's a strut, which only makes room.
            let isVisible = (width.points > 0 || width.fraction > 0) && height.points > 0
            return isVisible ? .rule(width: width, height: height.points) : .none
        default: return .none
        }
    }

    private static func startsGroup(_ name: String) -> Bool {
        declarations[name] != nil || ["centering", "raggedright", "raggedleft", "sloppy", "singlespacing", "onehalfspacing", "doublespacing"].contains(name)
    }

    // MARK: - Reading

    /// The control word at `location`, without its backslash.
    private static func commandName(at location: Int, in string: NSString, end: Int) -> String? {
        guard location < end, string.character(at: location) == Char.backslash else { return nil }
        var next = location + 1
        while next < end, Char.isCommandLetter(string.character(at: next)) { next += 1 }
        return next > location + 1 ? string.substring(with: NSRange(location: location + 1, length: next - location - 1)) : nil
    }

    /// Reads the arguments `signature` describes, without their delimiters, and where they
    /// end; nil if one that is needed isn't there. With `overLines` they can be on lines of
    /// their own, as definitions often are.
    static func read(_ signature: String, from start: Int, in string: NSString, end: Int, overLines: Bool = false) -> (values: [String?], end: Int)? {
        var values: [String?] = []
        var index = start
        for kind in signature {
            var next = index
            var isNewLine = false
            while next < end {
                let c = string.character(at: next)
                if c == Char.space || c == Char.tab {
                    next += 1
                } else if overLines, c == Char.newline, !isNewLine {
                    isNewLine = true
                    next += 1
                } else if overLines, c == Char.percent, !isNewLine {
                    while next < end, string.character(at: next) != Char.newline { next += 1 }
                } else {
                    break
                }
            }
            switch kind {
            case "d", "r":
                guard let match = dimensionPattern.firstMatch(in: string as String, range: NSRange(location: index, length: end - index)) else { return nil }
                values.append(string.substring(with: match.range).trimmingCharacters(in: CharacterSet(charactersIn: " =\n\t")))
                index = NSMaxRange(match.range)
            case "o":
                guard next < end, string.character(at: next) == Char.openBracket,
                      let close = closingBracket(from: next + 1, in: string, limit: end) else {
                    values.append(nil)
                    continue
                }
                values.append(string.substring(with: NSRange(location: next + 1, length: close - next - 1)))
                index = close + 1
            default:
                // A command can stand for a braced argument: \setlength\parindent{0pt}.
                if let name = commandName(at: next, in: string, end: end) {
                    values.append("\\" + name)
                    index = next + 1 + (name as NSString).length
                    continue
                }
                guard next < end, string.character(at: next) == Char.openBrace,
                      let close = closingBrace(from: next + 1, in: string, limit: end) else { return nil }
                values.append(string.substring(with: NSRange(location: next + 1, length: close - next - 1)))
                index = close + 1
            }
        }
        return (values, index)
    }

    /// The end of the bracketed and braced arguments that follow `start` directly.
    private static func skipArguments(from start: Int, in string: NSString, end: Int) -> Int {
        var index = start
        while index < end {
            if string.character(at: index) == Char.openBrace, let close = closingBrace(from: index + 1, in: string, limit: end) {
                index = close + 1
            } else if let (values, stop) = read("o", from: index, in: string, end: end), values[0] != nil, stop > index {
                index = stop
            } else {
                break
            }
        }
        return index
    }

    /// The `]` that closes the optional argument whose text starts at `start`, outside any
    /// braces and before the paragraph ends.
    private static func closingBracket(from start: Int, in string: NSString, limit: Int) -> Int? {
        var depth = 0
        var index = start
        while index < min(limit, start + longestGroup) {
            switch string.character(at: index) {
            case Char.backslash: index += 1
            case Char.openBrace: depth += 1
            case Char.closeBrace:
                depth -= 1
                if depth < 0 { return nil }
            case Char.closeBracket where depth == 0: return index
            case Char.newline where index + 1 < limit && string.character(at: index + 1) == Char.newline: return nil
            default: break
            }
            index += 1
        }
        return nil
    }

    /// How far a group is followed, so an unclosed one can't slow typing down.
    private static let longestGroup = 20_000

    /// The `}` that closes the group whose text starts at `start`.
    static func closingBrace(from start: Int, in string: NSString, limit: Int) -> Int? {
        var depth = 1
        var index = start
        let end = min(limit, start + longestGroup)
        while index < end {
            switch string.character(at: index) {
            case Char.backslash:
                index += 1
            case Char.percent:
                while index < end, string.character(at: index) != Char.newline { index += 1 }
            case Char.openBrace:
                depth += 1
            case Char.closeBrace:
                depth -= 1
                if depth == 0 { return index }
            default:
                break
            }
            index += 1
        }
        return nil
    }

    // MARK: - Type

    /// The text each declaration such as `\Large` or `\bfseries` applies to, as far as the
    /// end of its paragraph.
    static func styles(in string: NSString, range: NSRange, excluding exclusions: Exclusions) -> [VisualElement] {
        tokens(in: string, range: range, excluding: exclusions).compactMap { token in
            guard let declaration = declarations[token.name] else { return nil }
            let start = NSMaxRange(token.range)
            let end = scopeEnd(from: start, in: string, limit: NSMaxRange(range))
            guard end > start else { return nil }
            var element = VisualElement(range: token.core, contentRange: NSRange(location: start, length: end - start))
            element.style = declaration.style
            element.scale = declaration.scale
            return element
        }
    }

    /// Where the group, environment or paragraph `start` is in ends.
    private static func scopeEnd(from start: Int, in string: NSString, limit: Int) -> Int {
        var depth = 0
        var environments = 0
        var index = start
        var lineIsBlank = false
        while index < limit {
            let c = string.character(at: index)
            switch c {
            case Char.newline:
                if lineIsBlank { return index }
                lineIsBlank = true
                index += 1
                continue
            case Char.space, Char.tab, Char.carriageReturn:
                index += 1
                continue
            case Char.backslash:
                let name = commandName(at: index, in: string, end: limit)
                if name == "begin" { environments += 1 }
                if name == "end" {
                    if environments == 0 { return index }
                    environments -= 1
                }
                index += 1
            case Char.openBrace: depth += 1
            case Char.closeBrace:
                if depth == 0 { return index }
                depth -= 1
            default: break
            }
            lineIsBlank = false
            index += 1
        }
        return limit
    }

    // MARK: - Elements

    /// The layout commands in `range`, as what they do. Those that follow one another are
    /// one element, and a line with nothing else on it leaves only its space.
    static func elements(in string: NSString, range: NSRange, excluding excluded: Exclusions) -> [VisualElement] {
        guard !isPreamble(string) else { return [] }
        var exclusions = excluded
        exclusions.insert(sourceRanges(in: string))
        var elements: [VisualElement] = []
        var group: [Token] = []
        /// Where a line whose blank neighbour was taken in with it ends.
        var takenIn = -1

        func finishGroup() {
            guard let first = group.first, let last = group.last else { return }
            defer { group = [] }
            var vertical = 0.0
            var breaks = false
            var isBreakAlone = false
            for token in group {
                switch token.effect {
                case .vertical(let points): vertical += points
                case .lineBreak(let points):
                    vertical += points
                    breaks = true
                    isBreakAlone = true
                case .paragraph: breaks = true
                default: break
                }
            }
            // A definition can go on over several lines.
            let line = string.lineRange(for: NSUnionRange(first.core, last.core))
            let isLeading = isBlank(from: line.location, to: first.core.location, in: string)
            var end = NSMaxRange(last.range)
            // A % at the end of the line only hides the line break from TeX.
            if end < NSMaxRange(line), string.character(at: end) == Char.percent, isBlank(from: end + 1, to: NSMaxRange(line), in: string) {
                end += 1
            }
            let isAlone = isLeading && isBlank(from: end, to: NSMaxRange(line), in: string) && NSMaxRange(line) < string.length

            guard isAlone else {
                let whole = NSRange(location: first.core.location, length: end - first.core.location)
                let touching = NSRange(location: whole.location, length: max(NSMaxRange(last.core), end == NSMaxRange(last.range) ? 0 : end) - whole.location)
                let space = VisualSpace(vertical: max(vertical, 0), breaksLine: breaks && !isLeading && hasText(from: end, to: NSMaxRange(line), in: string))
                if space.vertical > 0 || space.breaksLine {
                    elements.append(VisualElement(range: touching, label: VisualLabel(range: whole, text: "", kind: .space(space))))
                } else {
                    elements.append(VisualElement(range: touching, hidden: [whole]))
                }
                return
            }

            if isBreakAlone { vertical += 12 }
            // Between two blank lines it leaves one of them: in print there's one gap.
            var lines = line
            let followsBlank = line.location == takenIn || (line.location > 0 && isBlank(
                from: string.lineRange(for: NSRange(location: line.location - 1, length: 0)).location, to: line.location, in: string
            ))
            if followsBlank {
                while NSMaxRange(lines) < string.length {
                    let next = string.lineRange(for: NSRange(location: NSMaxRange(lines), length: 0))
                    guard NSMaxRange(next) < string.length, isBlank(from: next.location, to: NSMaxRange(next), in: string) else { break }
                    lines.length += next.length
                    takenIn = NSMaxRange(lines)
                }
            }
            let shown = NSRange(location: lines.location, length: lines.length - 1)
            if vertical > 0 {
                elements.append(VisualElement(range: shown, label: VisualLabel(range: shown, text: "", kind: .space(VisualSpace(vertical: vertical)))))
            } else {
                elements.append(VisualElement(range: shown, hidden: [lines]))
            }
        }

        for token in tokens(in: string, range: range, excluding: exclusions) {
            if let previous = group.last, NSMaxRange(previous.range) != token.core.location {
                finishGroup()
            }
            switch token.effect {
            case .horizontal(let points):
                finishGroup()
                if points > 0 {
                    let label = VisualLabel(range: token.range, text: "", kind: .space(VisualSpace(horizontal: points)))
                    elements.append(VisualElement(range: token.core, label: label))
                } else {
                    elements.append(VisualElement(range: token.core, hidden: [token.range]))
                }
            case .rule(let width, let height):
                finishGroup()
                elements.append(VisualElement(range: token.core, label: VisualLabel(range: token.core, text: "", kind: .rule(width: width, height: height))))
            default:
                group.append(token)
            }
        }
        finishGroup()
        elements += indentation(in: string, range: range, excluding: exclusions)
        return elements
    }

    /// The spaces that indent the source, which TeX ignores.
    private static func indentation(in string: NSString, range: NSRange, excluding exclusions: Exclusions) -> [VisualElement] {
        var elements: [VisualElement] = []
        var index = string.lineRange(for: NSRange(location: range.location, length: 0)).location
        let end = NSMaxRange(range)
        while index < end {
            let start = index
            while index < end, string.character(at: index) == Char.space || string.character(at: index) == Char.tab { index += 1 }
            let indent = NSRange(location: start, length: index - start)
            if start >= range.location, indent.length > 0, index < end, !Char.isWhitespace(string.character(at: index)), !exclusions.overlaps(indent) {
                elements.append(VisualElement(range: indent, hidden: [indent]))
            }
            index = NSMaxRange(string.lineRange(for: NSRange(location: index, length: 0)))
            if index == start { break }
        }
        return elements
    }

    private static func isBlank(from start: Int, to end: Int, in string: NSString) -> Bool {
        var index = start
        while index < end {
            guard Char.isWhitespace(string.character(at: index)) else { return false }
            index += 1
        }
        return true
    }

    /// Whether anything that prints follows: not only closing braces or a comment.
    private static func hasText(from start: Int, to end: Int, in string: NSString) -> Bool {
        var index = start
        while index < end {
            let c = string.character(at: index)
            if c == Char.percent { return false }
            if !Char.isWhitespace(c) && c != Char.closeBrace { return true }
            index += 1
        }
        return false
    }

    // MARK: - Paragraphs

    // External TexLab specialist
    private static let itemPattern = try! NSRegularExpression(pattern: #"\G[ \t]*\\item(?![A-Za-z@])"#)
    private static let markerPattern = try! NSRegularExpression(pattern: #"\G[ \t]*\\(begin|end)\s*\{([^{}\n]+)\}"#)

    /// Whether `line` starts with an `\item`.
    static func startsWithItem(_ line: NSRange, in string: NSString) -> Bool {
        itemPattern.firstMatch(in: string as String, range: line) != nil
    }

    /// Whether `line` holds only markup that the Visual editor hides with its line break, as
    /// `VisualScanner` and `elements` do, so that the next line shows in its place: a `\begin`
    /// or `\end`, or commands such as `\centering`.
    static func isHiddenLine(_ line: NSRange, in string: NSString, catalog: VisualCatalog) -> Bool {
        guard NSMaxRange(line) < string.length else { return false }
        guard let match = markerPattern.firstMatch(in: string as String, range: line) else {
            var index = line.location
            while index < NSMaxRange(line), Char.isWhitespace(string.character(at: index)) { index += 1 }
            guard index < NSMaxRange(line), string.character(at: index) == Char.backslash else { return false }
            for token in tokens(in: string, range: line, excluding: Exclusions([])) {
                guard token.core.location == index, token.effect == .none else { return false }
                index = NSMaxRange(token.range)
            }
            return isBlank(from: index, to: NSMaxRange(line), in: string)
        }
        let isBegin = match.range(at: 1).length == 5
        let name = string.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
        let base = name.hasSuffix("*") ? String(name.dropLast()) : name
        var end = NSMaxRange(match.range)
        if catalog.list(for: name) != nil {
            if isBegin, let (_, stop) = read("o", from: end, in: string, end: NSMaxRange(line)) { end = stop }
        } else if let theorem = catalog.theorem(for: name) {
            // A theorem's \begin shows as its heading, and the \end of a proof as its mark.
            guard !isBegin, theorem.style != .proof else { return false }
        } else if VisualScanner.plainEnvironments.contains(base) {
            // Hidden, whatever its name.
        } else if base == "abstract" {
            guard !isBegin else { return false }
        } else if let signature = catalog.plain[name] {
            if isBegin, let (_, stop) = read(signature, from: end, in: string, end: NSMaxRange(line)) { end = stop }
        } else {
            return false
        }
        return isBlank(from: end, to: NSMaxRange(line), in: string)
    }

    private static func sourceRanges(in string: NSString) -> [NSRange] {
        alignments(in: string).filter { $0.kind == .source }.map(\.range)
    }

    /// The paragraphs the body sets centred, at the trailing edge or as quotations, and the
    /// tables and drawings among them.
    static func alignments(in string: NSString, catalog: VisualCatalog? = nil) -> [VisualAlignment] {
        let bodyStart = VisualScanner.bodyStart(in: string)
        let body = NSRange(location: bodyStart, length: string.length - bodyStart)
        var open: [(name: String, location: Int)] = []
        /// Declarations that last until the environment they're in ends, with how many
        /// environments are open around each.
        var pending: [(kind: VisualAlignment.Kind, location: Int, depth: Int)] = []
        var verbatim: String?
        var found: [VisualAlignment] = []

        /// Whole lines from the one with `start` to the one before `end`'s, or to `end`'s
        /// own when there is text on it before `end`.
        func add(_ kind: VisualAlignment.Kind, from start: Int, to end: Int) {
            let first = string.lineRange(for: NSRange(location: start, length: 0)).location
            let lastLine = string.lineRange(for: NSRange(location: end, length: 0))
            var stop = lastLine.location
            if kind == .source || !isBlank(from: lastLine.location, to: end, in: string) || first == lastLine.location {
                stop = NSMaxRange(lastLine)
            }
            guard stop > first else { return }
            found.append(VisualAlignment(range: NSRange(location: first, length: stop - first), kind: kind))
        }

        for match in environmentPattern.matches(in: string as String, range: body) {
            let location = match.range.location
            if match.range(at: 1).location == NSNotFound {
                let isInFloat = open.contains { floats.contains($0.name) || sourceEnvironments.contains($0.name) }
                guard verbatim == nil, !isInFloat, !VisualBlockScanner.isCommentedOut(location, in: string) else { continue }
                let kind: VisualAlignment.Kind = string.substring(with: match.range(at: 3)) == "centering" ? .centred : .trailing
                if let close = closingBrace(from: NSMaxRange(match.range), in: string, limit: string.length) {
                    add(kind, from: location, to: close)
                } else {
                    pending.append((kind, location, open.count))
                }
                continue
            }
            let isBegin = match.range(at: 1).length == 5
            let fullName = string.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if let environment = verbatim {
                if !isBegin && fullName == environment { verbatim = nil }
                continue
            }
            guard !VisualBlockScanner.isCommentedOut(location, in: string) else { continue }
            if LaTeXLanguage.verbatimEnvironments.contains(fullName) {
                if isBegin { verbatim = fullName }
                continue
            }
            let list = catalog?.list(for: fullName)
            let name = fullName.hasSuffix("*") && list == nil ? String(fullName.dropLast()) : fullName
            if isBegin {
                open.append((name, location))
                continue
            }
            guard let index = open.lastIndex(where: { $0.name == name }) else { continue }
            let start = open[index].location
            open.removeSubrange(index...)
            for declaration in pending where declaration.depth > index {
                add(declaration.kind, from: declaration.location, to: location)
            }
            pending.removeAll { $0.depth > index }
            if name == "center" {
                add(.centred, from: start, to: location)
            } else if name == "flushright" {
                add(.trailing, from: start, to: location)
            } else if let list {
                if !list.isInline { add(.list, from: start, to: location) }
            } else if let catalog, catalog.theorem(for: fullName)?.style == .proof {
                // The mark that ends a proof is at the trailing edge, as in print.
                let line = string.lineRange(for: match.range)
                if isBlank(from: line.location, to: location, in: string), isBlank(from: NSMaxRange(match.range), to: NSMaxRange(line), in: string) {
                    found.append(VisualAlignment(range: line, kind: .trailing))
                }
            } else if quotes.contains(name) {
                add(.quoted, from: start, to: location)
            } else if sourceEnvironments.contains(name) {
                add(.source, from: start, to: location)
            }
        }
        for declaration in pending {
            add(declaration.kind, from: declaration.location, to: string.length)
        }
        // The outer first, so what is inside has the last word.
        return found.sorted {
            $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.range.length > $1.range.length
        }
    }
}
