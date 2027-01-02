//
//  ReferenceText.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A piece of LaTeX text made ready to read outside the editor: words with their style, and
/// the formulas and drawings between them.
nonisolated enum ReferencePiece: Sendable, Equatable {
    nonisolated struct Style: OptionSet, Sendable, Hashable {
        let rawValue: Int
        static let bold = Style(rawValue: 1)
        static let italic = Style(rawValue: 2)
        /// Verbatim text and `\texttt`.
        static let code = Style(rawValue: 4)
    }

    case text(String, Style)
    /// Typeset with the document's macros, like the editor's formulas.
    case math(MathRegion)
    case paragraph
}

// External TexLab specialist
/// Reads a part of a document the way it will be read, for a preview of a few lines: the
/// commands for layout go, those for words and styles are followed, and a command it doesn't
/// know leaves its argument.
nonisolated struct ReferenceText {
    private let string: NSString
    private let end: Int
    private let regions: [MathRegion]
    private let catalog: VisualCatalog
    private let showsBlocks: Bool
    private var index: Int
    private var budget: Int

    private var pieces: [ReferencePiece] = []
    private var run = ""
    private var style: ReferencePiece.Style = []
    /// The style given to the next braced argument, after `\textbf`.
    private var nextStyle: ReferencePiece.Style?
    /// The style to go back to at each open brace's end.
    private var groups: [ReferencePiece.Style] = []
    /// The numbered or plain lists open, with the number of the last item.
    private var lists: [(isNumbered: Bool, count: Int)] = []

    /// The text of `range`. `regions` are the formulas and drawings of the whole string, in
    /// source order; `budget` is about how many characters are wanted, after which the text
    /// ends with an ellipsis.
    static func pieces(
        in range: NSRange, of string: NSString, regions: [MathRegion], catalog: VisualCatalog, budget: Int, showsBlocks: Bool = false
    ) -> [ReferencePiece] {
        let inside = regions.filter { $0.range.location >= range.location && NSMaxRange($0.range) <= NSMaxRange(range) }
        var reader = ReferenceText(string: string, end: min(NSMaxRange(range), string.length), regions: inside, catalog: catalog,
                                   showsBlocks: showsBlocks, index: range.location, budget: budget)
        reader.read()
        return reader.pieces
    }

    /// The text of a value on its own, such as a bibliography field's.
    static func pieces(of value: String) -> [ReferencePiece] {
        let string = value as NSString
        return pieces(in: NSRange(location: 0, length: string.length), of: string, regions: MathScanner.scan(value), catalog: VisualCatalog(""), budget: 600)
    }

    private init(string: NSString, end: Int, regions: [MathRegion], catalog: VisualCatalog, showsBlocks: Bool, index: Int, budget: Int) {
        self.string = string
        self.end = end
        self.regions = regions
        self.catalog = catalog
        self.showsBlocks = showsBlocks
        self.index = index
        self.budget = budget
    }

    // MARK: - Reading

    private mutating func read() {
        var next = 0
        while index < end {
            while next < regions.count, regions[next].range.location < index { next += 1 }
            if next < regions.count, regions[next].range.location == index {
                let region = regions[next]
                add(region)
                index = NSMaxRange(region.range)
            } else {
                readCharacter()
            }
            if budget <= 0, skippingSpace(from: index) < end {
                trimEnd()
                run += "…"
                break
            }
        }
        trimEnd()
        flush()
        while pieces.last == .paragraph { pieces.removeLast() }
    }

    private mutating func readCharacter() {
        let character = string.character(at: index)
        switch character {
        case Char.percent:
            // TeX skips the line break after a comment, and the spaces that start the next line.
            while index < end, string.character(at: index) != Char.newline { index += 1 }
            index += 1
            while index < end, [Char.space, Char.tab].contains(string.character(at: index)) { index += 1 }
            if index < end, string.character(at: index) == Char.newline { addParagraph() }
        case Char.newline, Char.space, Char.tab, Char.carriageReturn:
            var breaks = 0
            while index < end, Char.isWhitespace(string.character(at: index)) {
                if string.character(at: index) == Char.newline { breaks += 1 }
                index += 1
            }
            if breaks > 1 { addParagraph() } else { addSpace() }
        case Char.backslash:
            readCommand()
        case Char.openBrace:
            groups.append(style)
            set(nextStyle ?? style)
            nextStyle = nil
            index += 1
        case Char.closeBrace:
            set(groups.popLast() ?? style)
            index += 1
        case Char.tilde:
            add("\u{A0}")
            index += 1
        case Char.ampersand:
            addSpace()
            index += 1
        case Char.dollar:
            index += 1
        case 0x2D: // -
            var count = 0
            while index < end, string.character(at: index) == 0x2D { count += 1; index += 1 }
            add(count == 3 ? "—" : count == 2 ? "–" : String(repeating: "-", count: count))
        case 0x60: // `
            readQuote("‘", "“", character)
        case 0x27: // '
            readQuote("’", "”", character)
        default:
            let character = string.rangeOfComposedCharacterSequence(at: index)
            add(string.substring(with: character))
            index = max(NSMaxRange(character), index + 1)
        }
    }

    private mutating func readQuote(_ single: String, _ double: String, _ character: unichar) {
        if index + 1 < end, string.character(at: index + 1) == character {
            add(double)
            index += 2
        } else {
            add(single)
            index += 1
        }
    }

    /// Commands for layout and bookkeeping, which go with their arguments.
    private static let dropped: Set<String> = [
        "label", "index", "vspace", "hspace", "vskip", "footnote", "footnotemark", "footnotetext", "marginpar", "todo", "includegraphics",
        "input", "include", "setlength", "addtolength", "setcounter", "addtocounter", "pagestyle", "thispagestyle", "color", "hypertarget",
        "phantomsection", "addcontentsline", "pdfbookmark", "fontsize", "glsadd", "bibliography", "bibliographystyle", "printbibliography", "renewcommand", "newcommand", "captionsetup",
    ]
    private static let spaces: Set<String> = ["quad", "qquad", "hfill", "enspace", "space", "thinspace"]
    private static let breaks: Set<String> = ["par", "newline", "linebreak", "smallskip", "medskip", "bigskip", "newpage", "clearpage"]
    private static let styles: [String: ReferencePiece.Style] = [
        "textbf": .bold, "emph": .italic, "textit": .italic, "textsl": .italic, "texttt": .code,
    ]
    private static let declarations: [String: ReferencePiece.Style] = [
        "bfseries": .bold, "bf": .bold, "itshape": .italic, "it": .italic, "em": .italic, "slshape": .italic, "ttfamily": .code, "tt": .code,
    ]
    private static let words: [String: String] = [
        "ldots": "…", "dots": "…", "textellipsis": "…", "LaTeX": "LaTeX", "TeX": "TeX", "BibTeX": "BibTeX", "LaTeXe": "LaTeX2ε", "ss": "ß",
        "o": "ø", "O": "Ø", "ae": "æ", "AE": "Æ", "oe": "œ", "OE": "Œ", "aa": "å", "AA": "Å", "l": "ł", "L": "Ł", "i": "ı", "j": "ȷ",
        "textbackslash": "\\", "textasciitilde": "~", "textasciicircum": "^", "textendash": "–", "textemdash": "—", "S": "§", "P": "¶",
        "textquoteleft": "‘", "textquoteright": "’", "textquotedblleft": "“", "textquotedblright": "”", "textbullet": "•", "copyright": "©",
        "pounds": "£", "texteuro": "€", "euro": "€", "textdegree": "°", "dag": "†", "qed": "∎", "textless": "<", "textgreater": ">",
    ]
    private static let accents: [String: String] = [
        "'": "\u{301}", "`": "\u{300}", "^": "\u{302}", "\"": "\u{308}", "~": "\u{303}", "=": "\u{304}", ".": "\u{307}",
        "c": "\u{327}", "v": "\u{30C}", "u": "\u{306}", "H": "\u{30B}", "k": "\u{328}", "r": "\u{30A}", "d": "\u{323}", "b": "\u{331}",
    ]

    private mutating func readCommand() {
        var stop = index + 1
        while stop < end, Self.isLetter(string.character(at: stop)) { stop += 1 }
        guard stop > index + 1 else {
            readSymbol()
            return
        }
        let name = string.substring(with: NSRange(location: index + 1, length: stop - index - 1))
        index = stop
        if index < end, string.character(at: index) == Char.star { index += 1 }
        switch name {
        case "begin", "end":
            readEnvironment(isBegin: name == "begin")
        case "item":
            readItem()
        case "verb", "lstinline":
            readVerbatim()
        case "href", "textcolor", "hyperref":
            // The address, colour or label, and then the words.
            skipOptional()
            if name != "hyperref" { _ = readArgument() }
        case "url", "nolinkurl", "path":
            if let address = readArgument() { add(address) }
        case "caption":
            skipOptional()
        case _ where LaTeXLanguage.citationCommands.contains(name):
            skipOptional()
            skipOptional()
            if let keys = readArgument() { add("[\(Self.list(keys))]") }
        case _ where LaTeXLanguage.labelReferenceCommands.contains(name):
            skipOptional()
            if let keys = readArgument() { add("(\(Self.list(keys)))") }
        case _ where Self.accents[name] != nil && isAccented:
            readAccent(Self.accents[name] ?? "")
        case _ where Self.dropped.contains(name):
            skipArguments()
        case _ where Self.spaces.contains(name):
            skipSpaces()
            addSpace()
        case _ where Self.breaks.contains(name):
            skipOptional()
            skipSpaces()
            addParagraph()
        default:
            if let added = Self.styles[name] {
                skipSpaces()
                nextStyle = style.union(added)
                if index < end, string.character(at: index) != Char.openBrace { nextStyle = nil }
            } else if let added = Self.declarations[name] {
                skipSpaces()
                set(style.union(added))
            } else if let word = Self.words[name] ?? catalog.commands.plainText(of: name) {
                add(word)
                skipEmptyGroupOrSpaces()
            } else {
                // Its name goes, with the spaces that end it, and its argument stays.
                skipOptional()
                skipEmptyGroupOrSpaces()
            }
        }
    }

    private mutating func readSymbol() {
        guard index + 1 < end else {
            index = end
            return
        }
        let character = string.character(at: index + 1)
        let symbol = string.substring(with: NSRange(location: index + 1, length: 1))
        index += 2
        switch character {
        case Char.backslash:
            if index < end, string.character(at: index) == Char.star { index += 1 }
            skipOptional()
            addParagraph()
        case Char.percent, Char.ampersand, Char.dollar, Char.hash, Char.underscore, Char.openBrace, Char.closeBrace:
            add(symbol)
        case Char.space, Char.newline, Char.tab, Char.comma, 0x3A, 0x3B:
            addSpace()
        default:
            if let accent = Self.accents[symbol] { readAccent(accent) }
        }
    }

    /// Whether what follows is a letter to put an accent on: `\c{c}` or `\c c`.
    private var isAccented: Bool {
        index < end && (string.character(at: index) == Char.openBrace || Char.isWhitespace(string.character(at: index)))
    }

    private mutating func readAccent(_ accent: String) {
        skipSpaces()
        let isBraced = index < end && string.character(at: index) == Char.openBrace
        if isBraced { index += 1 }
        guard index < end else { return }
        var letter = ""
        if string.character(at: index) == Char.backslash, index + 1 < end {
            // \'{\i}
            letter = string.substring(with: NSRange(location: index + 1, length: 1))
            index += 2
        } else if string.character(at: index) != Char.closeBrace {
            let range = string.rangeOfComposedCharacterSequence(at: index)
            letter = string.substring(with: range)
            index = NSMaxRange(range)
        }
        if isBraced, index < end, string.character(at: index) == Char.closeBrace { index += 1 }
        add((letter + accent).precomposedStringWithCanonicalMapping)
    }

    private mutating func readEnvironment(isBegin: Bool) {
        guard let name = readArgument()?.trimmingCharacters(in: .whitespaces) else { return }
        if isBegin, LaTeXLanguage.verbatimEnvironments.contains(name) {
            skipOptional()
            let close = string.range(of: "\\end{\(name)}", range: NSRange(location: index, length: end - index))
            let stop = close.location == NSNotFound ? end : close.location
            addCode(string.substring(with: NSRange(location: index, length: stop - index)))
            index = close.location == NSNotFound ? end : NSMaxRange(close)
            return
        }
        addParagraph()
        if let list = catalog.list(for: name) {
            if isBegin {
                lists.append((list.kind == .enumerate, 0))
                skipOptional()
            } else {
                _ = lists.popLast()
            }
        } else if isBegin, let theorem = catalog.theorem(for: name) {
            let heading = catalog.heading(of: theorem, at: index, in: string)
            index = min(max(heading.end, index), end)
            let old = style
            set(.bold)
            add([heading.text, heading.title.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ") + ".")
            set(old)
            addSpace()
        } else if isBegin {
            skipArguments()
        }
        skipSpaces()
    }

    private mutating func readItem() {
        addParagraph()
        if !lists.isEmpty { lists[lists.count - 1].count += 1 }
        skipSpaces()
        if let (values, stop) = LayoutScanner.read("o", from: index, in: string, end: end), let label = values[0] {
            index = stop
            let text = ListFormat.plainText(label)
            if !text.isEmpty { add(text + "\u{2002}") }
        } else if let list = lists.last, list.isNumbered {
            add("\(list.count).\u{2002}")
        } else if !lists.isEmpty {
            add("•\u{2002}")
        }
        skipSpaces()
    }

    private mutating func readVerbatim() {
        guard index < end else { return }
        var delimiter = string.character(at: index)
        if delimiter == Char.openBrace { delimiter = Char.closeBrace }
        var stop = index + 1
        while stop < end, string.character(at: stop) != delimiter, string.character(at: stop) != Char.newline { stop += 1 }
        let old = style
        set(.code)
        add(string.substring(with: NSRange(location: index + 1, length: stop - index - 1)))
        set(old)
        index = min(stop + 1, end)
    }

    // MARK: - Arguments

    private static func isLetter(_ character: unichar) -> Bool {
        Char.isCommandLetter(character) && character != Char.at
    }

    private static func list(_ keys: String) -> String {
        keys.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: ", ")
    }

    private func skippingSpace(from location: Int) -> Int {
        var location = location
        while location < end, Char.isWhitespace(string.character(at: location)) { location += 1 }
        return location
    }

    /// Passes spaces and one line break, but not a blank line, which ends a paragraph.
    private mutating func skipSpaces() {
        let next = skippingSpace(from: index)
        let skipped = string.substring(with: NSRange(location: index, length: next - index))
        if skipped.filter({ $0 == "\n" || $0 == "\r\n" }).count < 2 { index = next }
    }

    private mutating func skipEmptyGroupOrSpaces() {
        if index + 1 < end, string.character(at: index) == Char.openBrace, string.character(at: index + 1) == Char.closeBrace {
            index += 2
        } else {
            skipSpaces()
        }
    }

    private mutating func skipOptional() {
        guard index < end, string.character(at: index) == Char.openBracket,
              let (values, stop) = LayoutScanner.read("o", from: index, in: string, end: end), values[0] != nil else { return }
        index = stop
    }

    private mutating func readArgument() -> String? {
        let start = skippingSpace(from: index)
        guard start < end, string.character(at: start) == Char.openBrace,
              let close = LayoutScanner.closingBrace(from: start + 1, in: string, limit: end) else { return nil }
        index = close + 1
        return string.substring(with: NSRange(location: start + 1, length: close - start - 1))
    }

    /// Passes the arguments that follow directly.
    private mutating func skipArguments() {
        while index < end {
            let start = index
            skipOptional()
            if index < end, string.character(at: index) == Char.openBrace { _ = readArgument() }
            if index == start { return }
        }
    }

    // MARK: - Writing

    private mutating func set(_ new: ReferencePiece.Style) {
        guard new != style else { return }
        flush()
        style = new
    }

    private mutating func flush() {
        guard !run.isEmpty else { return }
        pieces.append(.text(run, style))
        run = ""
    }

    private var endsWithSpace: Bool {
        if let last = run.last { return last == " " || last == "\u{2002}" }
        switch pieces.last {
        case .text(let text, _)?: return text.last == " "
        case .math?: return false
        default: return true
        }
    }

    private mutating func add(_ text: String) {
        run += text
        budget -= text.count
    }

    private mutating func addSpace() {
        if !endsWithSpace { run += " " }
    }

    private mutating func addParagraph() {
        trimEnd()
        flush()
        if let last = pieces.last, last != .paragraph { pieces.append(.paragraph) }
    }

    private mutating func addCode(_ code: String) {
        addParagraph()
        let lines = code.trimmingCharacters(in: .newlines).components(separatedBy: "\n")
        pieces.append(.text(lines.joined(separator: "\u{2028}"), .code))
        pieces.append(.paragraph)
        budget -= code.count
    }

    private mutating func add(_ region: MathRegion) {
        if region.isBlock {
            guard showsBlocks, !region.isFloat else { return }
            budget -= 60
        } else {
            budget -= min(region.snippet.count / 3 + 1, 60)
        }
        flush()
        pieces.append(.math(region))
    }

    private mutating func trimEnd() {
        while run.last == " " { run.removeLast() }
        if run.isEmpty, case .text(var text, let style)? = pieces.last, text.last == " " {
            while text.last == " " { text.removeLast() }
            pieces[pieces.count - 1] = .text(text, style)
        }
    }
}
