//
//  FinalCheckSource.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

// External TexLab specialist
/// One source file, read for the final check: what TeX reads of it, and what a reader does.
/// Every version of the text has the same length, so places in one are places in all.
nonisolated struct FinalCheckSource: Sendable {
    /// Stands for math in `prose`.
    static let math: unichar = 0xFFFC
    /// Stands for commands, keys and code in `prose`; words on either side aren't neighbours.
    static let markup: unichar = 0xFFFD

    var file: URL?
    var text: String
    /// The text with comments, code and anything else TeX skips left blank.
    var active: String
    /// The words a reader sees, the rest blank or one of the two marks above.
    private(set) var prose = ""
    /// Each comment, without its %.
    var comments: [(location: Int, text: String)] = []
    /// Where the document's body starts: 0 for a chapter.
    private(set) var bodyStart = 0
    /// Words that occur in math or as names, which no dictionary needs to know.
    private(set) var knownWords: Set<String> = []
    private let lineStarts: [Int]

    init(file: URL?, text: String, verbatimEnvironments: Set<String> = [], mainLanguage: String? = nil) {
        self.file = file
        self.text = text
        lineStarts = [0] + LineIndex.lineBreaks(in: text as NSString, range: NSRange(location: 0, length: (text as NSString).length))
        let read = Self.activeText(of: text, verbatim: verbatimEnvironments)
        active = read.active
        comments = read.comments
        let begin = (active as NSString).range(of: "\\begin{document}")
        bodyStart = begin.location == NSNotFound ? 0 : NSMaxRange(begin)
        makeProse(mainLanguage: mainLanguage)
    }

    // MARK: - Places

    func line(at location: Int) -> Int {
        var low = 0, high = lineStarts.count - 1
        while low < high {
            let middle = (low + high + 1) / 2
            if lineStarts[middle] <= location { low = middle } else { high = middle - 1 }
        }
        return low + 1
    }

    var lineCount: Int { lineStarts.count }

    func lineText(_ line: Int) -> String {
        guard line >= 1, line <= lineStarts.count else { return "" }
        let string = text as NSString
        let end = line < lineStarts.count ? lineStarts[line] : string.length
        return string.substring(with: NSRange(location: lineStarts[line - 1], length: end - lineStarts[line - 1]))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func location(line: Int, match: String? = nil, name: String? = nil) -> FinalCheckFinding.Location {
        FinalCheckFinding.Location(file: file, line: line, lineText: lineText(line), match: match, name: name)
    }

    func location(at offset: Int, match: String? = nil, name: String? = nil) -> FinalCheckFinding.Location {
        location(line: line(at: offset), match: match, name: name)
    }

    // MARK: - What TeX reads

    private static func isLetter(_ c: unichar) -> Bool { (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) }

    /// Blanks comments, verbatim text, `\iffalse … \fi` and everything after the document.
    private static func activeText(of text: String, verbatim extra: Set<String>) -> (active: String, comments: [(Int, String)]) {
        let verbatim = extra.union(LiveChecker.verbatimEnvironmentDefinitions(in: text)).union(LaTeXLanguage.verbatimEnvironments).union([
            "filecontents", "filecontents*", "luacode", "luacode*", "pycode", "pythoncode", "sageblock", "sagesilent", "tcblisting", "alltt",
        ])
        let units = Array(text.utf16)
        var out = units
        var comments: [(Int, String)] = []
        var index = 0
        func blank(_ range: Range<Int>) {
            for position in range where out[position] != Char.newline { out[position] = Char.space }
        }
        func find(_ word: String, from start: Int) -> Int? {
            let pattern = Array(word.utf16)
            guard !pattern.isEmpty, units.count >= pattern.count, start <= units.count - pattern.count else { return nil }
            for position in start...(units.count - pattern.count) where units[position] == pattern[0] {
                if units[position..<(position + pattern.count)].elementsEqual(pattern) { return position }
            }
            return nil
        }
        func group(at position: Int) -> Range<Int>? {
            guard position < units.count, units[position] == Char.openBrace else { return nil }
            var depth = 0, end = position
            while end < units.count {
                if units[end] == Char.backslash { end += 2; continue }
                if units[end] == Char.openBrace { depth += 1 }
                if units[end] == Char.closeBrace { depth -= 1; if depth == 0 { return position..<(end + 1) } }
                end += 1
            }
            return nil
        }
        while index < units.count {
            if units[index] == Char.percent {
                var end = index
                while end < units.count && units[end] != Char.newline { end += 1 }
                comments.append((index, String(decoding: units[(index + 1)..<end], as: UTF16.self)))
                blank(index..<end)
                index = end
                continue
            }
            guard units[index] == Char.backslash else { index += 1; continue }
            var end = index + 1
            while end < units.count && isLetter(units[end]) { end += 1 }
            if end == index + 1 { index += 2; continue }
            let name = String(decoding: units[(index + 1)..<end], as: UTF16.self)
            if end < units.count && units[end] == Char.star { end += 1 }
            switch name {
            case "verb", "lstinline", "mintinline", "Verb":
                if end < units.count, units[end] == Char.openBracket {
                    while end < units.count && units[end] != Char.closeBracket && units[end] != Char.newline { end += 1 }
                    end = min(end + 1, units.count)
                }
                if name == "mintinline", let language = group(at: end) { end = language.upperBound }
                if name != "verb", let code = group(at: end) {
                    end = code.upperBound
                } else if end < units.count {
                    let delimiter = units[end]
                    end += 1
                    while end < units.count && units[end] != delimiter && units[end] != Char.newline { end += 1 }
                    end = min(end + 1, units.count)
                }
                // Code stands between words like a formula does.
                blank(index..<end)
                out[index] = math
            case "iffalse":
                // An argument such as {\iffalse} doesn't start one.
                if end < units.count, units[end] != Char.closeBrace, let close = find("\\fi", from: end) {
                    blank(index..<(close + 3))
                    end = close + 3
                }
            case "begin":
                if let argument = group(at: end) {
                    let environment = String(decoding: units[(argument.lowerBound + 1)..<(argument.upperBound - 1)], as: UTF16.self)
                    end = argument.upperBound
                    if verbatim.contains(environment) {
                        let close = find("\\end{\(environment)}", from: end) ?? units.count
                        blank(end..<close)
                        end = close
                    }
                }
            case "end":
                if let argument = group(at: end), String(decoding: units[argument], as: UTF16.self) == "{document}" {
                    blank(argument.upperBound..<units.count)
                    end = units.count
                }
            default:
                break
            }
            index = end
        }
        return (String(decoding: out, as: UTF16.self), comments)
    }

    // MARK: - What a reader reads

    /// Commands that only change how the words in their argument look.
    private static let styleCommands: Set<String> = [
        "textbf", "textit", "textsl", "textsc", "textrm", "textsf", "textup", "textmd", "textnormal", "emph", "underline", "uline",
        "enquote", "mbox", "hl", "alert", "structure", "uppercase", "MakeUppercase", "nouppercase", "st", "sout", "text", "textquote",
    ]
    /// Commands whose argument is text of its own.
    private static let textCommands: Set<String> = LaTeXLanguage.sectioningCommands.union([
        "caption", "captionof", "footnote", "footnotetext", "title", "subtitle", "marginpar", "marginnote", "sidenote", "framesubtitle", "thanks",
        "subcaption", "parbox", "minipage", "fbox", "framebox", "makebox", "centerline", "blockquote", "only", "onslide", "uncover", "visible", "item",
        "multicolumn", "multirow", "abstract", "dedicatory", "opening", "closing",
    ])
    /// Commands without arguments, often followed by a group that isn't one.
    private static let plainCommands: Set<String> = [
        "tiny", "scriptsize", "footnotesize", "small", "normalsize", "large", "Large", "LARGE", "huge", "Huge", "bfseries", "itshape", "scshape",
        "slshape", "upshape", "ttfamily", "sffamily", "rmfamily", "mdseries", "normalfont", "bf", "it", "em", "sc", "tt", "sf", "rm", "sl",
        "centering", "raggedright", "raggedleft", "noindent", "indent", "par", "medskip", "bigskip", "smallskip", "newpage", "clearpage", "cleardoublepage",
        "quad", "qquad", "hfill", "vfill", "ldots", "dots", "LaTeX", "TeX", "LaTeXe", "maketitle", "tableofcontents", "pause", "relax", "else", "fi",
        "displaystyle", "protect", "linebreak", "newline", "hline", "toprule", "midrule", "bottomrule", "S", "P", "copyright", "textcopyright", "leavevmode",
    ]
    /// Accents and letters made with commands: the word around one can't be read.
    private static let letterCommands: Set<String> = ["c", "v", "u", "H", "k", "r", "d", "b", "t", "ss", "o", "O", "l", "L", "ae", "AE", "oe", "OE", "aa", "AA", "i", "j", "dh", "th", "ng"]
    private static let accentSymbols: Set<unichar> = [0x27, 0x60, 0x5E, 0x22, 0x7E, 0x3D, 0x2E, 0x2D]
    /// Environments with no prose in them, or names and terms only.
    private static let codeEnvironments: Set<String> = [
        "tikzpicture", "tikzcd", "axis", "groupplot", "circuitikz", "forest", "pspicture", "picture", "algorithmic", "algorithm2e", "asy",
        "thebibliography", "IEEEeqnarray", "IEEEeqnarray*", "xalignat", "xalignat*", "empheq", "array", "numcases", "subnumcases", "chemfig", "scheme",
        "knitrout", "prooftree", "feynman", "music",
    ]
    private static let definitionCommands: Set<String> = [
        "newcommand", "renewcommand", "providecommand", "DeclareRobustCommand", "NewDocumentCommand", "RenewDocumentCommand", "newenvironment",
        "renewenvironment", "NewDocumentEnvironment", "DeclareMathOperator", "newtheorem", "pgfplotsset", "tikzset", "lstset", "hypersetup", "setlength",
    ]
    /// Words in another language, which the document's dictionary would all reject.
    private static let otherLanguageCommands: Set<String> = [
        "foreignlanguage", "textlang", "textenglish", "textgerman", "textfrench", "textspanish", "textitalian", "textlatin", "textgreek",
        "textrussian", "textportuguese", "textdutch", "textpolish", "textswedish", "textdanish", "textnorwegian", "textturkish",
    ]
    private static let wordPattern = try! NSRegularExpression(pattern: #"\p{L}{3,}"#)
    private static let commandPattern = try! NSRegularExpression(pattern: #"\\[A-Za-z@]+\*?"#)

    /// Whether an unknown command's argument reads like a sentence rather than a key.
    private static func readsLikeProse(_ argument: String) -> Bool {
        guard !argument.contains("="), !argument.contains("#") else { return false }
        let words = argument.split(whereSeparator: \.isWhitespace).filter { $0.filter(\.isLetter).count >= 2 }
        guard words.count >= 2 else { return false }
        return Double(argument.filter { $0.isLetter || $0.isWhitespace }.count) > Double(argument.count) * 0.75
    }

    private mutating func makeProse(mainLanguage: String?) {
        let string = active as NSString
        let length = string.length
        var source = [unichar](repeating: 0, count: length)
        string.getCharacters(&source, range: NSRange(location: 0, length: length))
        var out = source

        func fill(_ range: Range<Int>, with mark: unichar) {
            guard !range.isEmpty else { return }
            for position in range where out[position] != Char.newline { out[position] = Char.space }
            // At both ends, so the words beside it know it was there.
            if out[range.lowerBound] != Char.newline { out[range.lowerBound] = mark }
            if out[range.upperBound - 1] != Char.newline { out[range.upperBound - 1] = mark }
        }
        func group(at position: Int, open: unichar = Char.openBrace, close: unichar = Char.closeBrace) -> Range<Int>? {
            guard position < length, source[position] == open else { return nil }
            var depth = 0, braces = 0, end = position
            while end < length, end - position < 20_000 {
                let c = source[end]
                if c == Char.backslash { end += 2; continue }
                if open != Char.openBrace {
                    if c == Char.openBrace { braces += 1 } else if c == Char.closeBrace { braces -= 1; if braces < 0 { return nil } }
                }
                if braces == 0 || open == Char.openBrace {
                    if c == open { depth += 1 } else if c == close { depth -= 1; if depth == 0 { return position..<(end + 1) } }
                }
                end += 1
            }
            return nil
        }
        func skipSpaces(_ position: Int) -> Int {
            var position = position
            while position < length && (source[position] == Char.space || source[position] == Char.tab) { position += 1 }
            return position
        }
        func content(_ range: Range<Int>) -> String { String(decoding: source[(range.lowerBound + 1)..<(range.upperBound - 1)], as: UTF16.self) }
        func letter(_ position: Int) -> Bool {
            guard position >= 0, position < length, let scalar = Unicode.Scalar(source[position]) else { return false }
            return scalar.properties.isAlphabetic
        }

        let scan = LaTeXTokenizer.scan(string, range: NSRange(location: 0, length: length))
        var inMath: [Range<Int>] = []
        for region in scan.regions {
            let range = region.range.location..<NSMaxRange(region.range)
            inMath.append(range)
            fill(range, with: Self.math)
            let plain = Self.commandPattern.stringByReplacingMatches(in: string.substring(with: region.range), range: NSRange(location: 0, length: region.range.length), withTemplate: " ")
            for match in Self.wordPattern.matches(in: plain, range: NSRange(location: 0, length: (plain as NSString).length)) {
                knownWords.insert((plain as NSString).substring(with: match.range).lowercased())
            }
        }
        var skipUntil = 0
        var broken: [Int] = []
        for token in scan.tokens {
            let start = token.range.location, end = NSMaxRange(token.range)
            guard start >= skipUntil else { continue }
            switch token.kind {
            case .comment, .verbatim, .math, .reference, .environment:
                fill(start..<end, with: Self.markup)
                continue
            case .special:
                // A tie is a space; the rest separate cells and the like.
                out[start] = source[start] == Char.tilde ? Char.space : Self.markup
                continue
            case .sectionTitle:
                continue
            case .command:
                break
            }
            let name = string.substring(with: token.range).trimmingCharacters(in: CharacterSet(charactersIn: "\\*"))
            guard let first = name.utf16.first, Self.isLetter(first) else {
                if end - start == 2, Self.accentSymbols.contains(source[start + 1]), letter(end) || (end < length && source[end] == Char.openBrace && letter(end + 1)) || source[start + 1] == 0x2D {
                    broken.append(start)
                }
                // \, and "\ " are spaces; \% and \& are characters; \\ ends a line.
                let symbol = end - start == 2 ? source[start + 1] : 0
                fill(start..<end, with: symbol == Char.comma || symbol == Char.space ? Char.space : Self.markup)
                continue
            }
            if Self.letterCommands.contains(name) { broken.append(start) }
            if Self.styleCommands.contains(name) {
                for position in start..<end { out[position] = Char.space }
                continue
            }
            fill(start..<end, with: Self.markup)
            if Self.plainCommands.contains(name) { continue }

            if name == "begin" || name == "end" {
                guard let argument = group(at: skipSpaces(end)) else { continue }
                fill(argument, with: Self.markup)
                let environment = content(argument)
                guard name == "begin" else { continue }
                if Self.codeEnvironments.contains(environment) || (environment == "otherlanguage" || environment == "otherlanguage*") {
                    let close = string.range(of: "\\end{\(environment)}", range: NSRange(location: argument.upperBound, length: length - argument.upperBound))
                    let bodyEnd = close.location == NSNotFound ? length : close.location
                    if environment == "thebibliography" {
                        addKnownWords(in: string.substring(with: NSRange(location: argument.upperBound, length: bodyEnd - argument.upperBound)))
                    }
                    fill(argument.upperBound..<bodyEnd, with: Self.markup)
                    skipUntil = bodyEnd
                    continue
                }
                var next = argument.upperBound
                while let option = group(at: next, open: Char.openBracket, close: Char.closeBracket) ?? group(at: next) {
                    if Self.readsLikeProse(content(option)), !environment.hasPrefix("tab"), !environment.hasPrefix("long") {
                        out[option.lowerBound] = Self.markup
                        out[option.upperBound - 1] = Self.markup
                    } else {
                        fill(option, with: Self.markup)
                        skipUntil = option.upperBound
                    }
                    next = option.upperBound
                }
                continue
            }

            // A command's own arguments.
            var next = skipSpaces(end)
            let isText = Self.textCommands.contains(name)
            if name == "selectlanguage", let argument = group(at: next), let mainLanguage, content(argument) != mainLanguage {
                // Another language, until the document changes back.
                var close = length
                var from = argument.upperBound
                while from < length {
                    let found = string.range(of: "\\selectlanguage{", range: NSRange(location: from, length: length - from))
                    guard found.location != NSNotFound else { break }
                    close = found.location
                    from = NSMaxRange(found)
                    if string.substring(from: from).hasPrefix(mainLanguage + "}") { break }
                    close = length
                }
                fill(argument.upperBound..<close, with: Self.markup)
                skipUntil = close
                continue
            }
            var count = 0
            while count < 9 {
                if let option = group(at: next, open: Char.openBracket, close: Char.closeBracket) {
                    if name == "item", Self.readsLikeProse(content(option)) { break }
                    fill(option, with: Self.markup)
                    skipUntil = max(skipUntil, option.upperBound)
                    next = option.upperBound
                    continue
                }
                if name == "item" { break }
                guard let argument = group(at: next) else { break }
                count += 1
                let inside = content(argument)
                let isLast = isText && ((name != "multicolumn" && name != "multirow" && name != "parbox" && name != "captionof") || count == (name == "parbox" || name == "captionof" ? 2 : 3))
                let isProse = isText ? isLast : (!Self.definitionCommands.contains(name) && !Self.otherLanguageCommands.contains(name) && name != "author"
                    && name != "todo" && name != "texttt" && name != "path" && name != "index" && Self.readsLikeProse(inside))
                if isProse {
                    out[argument.lowerBound] = Self.markup
                    out[argument.upperBound - 1] = Self.markup
                    if isText { break }
                } else {
                    fill(argument, with: Self.markup)
                    skipUntil = max(skipUntil, argument.upperBound)
                    if name == "author" || name == "texttt" { addKnownWords(in: inside) }
                }
                next = skipSpaces(argument.upperBound)
            }
        }

        // A word with an accent, or a hyphen of its own, in the middle.
        for position in broken {
            var start = position, end = position
            while start > 0, letter(start - 1) { start -= 1 }
            while end < length, letter(end) || [Char.backslash, Char.openBrace, Char.closeBrace].contains(source[end]) || (end > 0 && source[end - 1] == Char.backslash) {
                end += 1
            }
            fill(start..<end, with: Self.math)
        }
        for position in 0..<length where out[position] == Char.openBrace || out[position] == Char.closeBrace { out[position] = Char.space }

        // Of the preamble, a reader sees the title and the details a template defines there.
        if bodyStart > 0 {
            for position in 0..<min(bodyStart, length) where out[position] != Char.newline { out[position] = Char.space }
            for detail in Self.preambleTexts(in: string.substring(to: bodyStart)) {
                if detail.isName {
                    addKnownWords(in: detail.text)
                } else if Self.readsLikeProse(detail.text), !detail.text.contains("\\") {
                    for position in detail.location..<(detail.location + (detail.text as NSString).length) { out[position] = source[position] }
                }
            }
        }
        prose = String(decoding: out, as: UTF16.self)
    }

    private mutating func addKnownWords(in text: String) {
        let plain = Self.commandPattern.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: " ") as NSString
        for match in Self.wordPattern.matches(in: plain as String, range: NSRange(location: 0, length: plain.length)) {
            knownWords.insert(plain.substring(with: match.range).lowercased())
        }
    }

    private static let detailPattern = try! NSRegularExpression(
        pattern: #"\\(?:(title|author)\s*(?:\[[^\]]*\])?|(?:re)?newcommand\*?\s*\{?\\([A-Za-z@]+)\}?)\s*\{"#
    )

    /// The title, the author and the plain texts a preamble defines, such as
    /// `\newcommand{\papertitle}{…}`.
    static func preambleTexts(in preamble: String) -> [(name: String, text: String, location: Int, isName: Bool)] {
        let string = preamble as NSString
        return detailPattern.matches(in: preamble, range: NSRange(location: 0, length: string.length)).compactMap { match in
            let name = match.range(at: 1).location != NSNotFound ? string.substring(with: match.range(at: 1)) : "\\" + string.substring(with: match.range(at: 2))
            let start = NSMaxRange(match.range)
            var depth = 1, end = start
            while end < string.length {
                let c = string.character(at: end)
                if c == Char.backslash { end += 2; continue }
                if c == Char.openBrace { depth += 1 } else if c == Char.closeBrace { depth -= 1; if depth == 0 { break } }
                end += 1
            }
            guard end < string.length else { return nil }
            let lowercased = name.lowercased()
            let isName = ["author", "name", "lecturer", "supervisor", "teacher", "affil", "course", "school", "institut", "universit"].contains { lowercased.contains($0) }
            return (name, string.substring(with: NSRange(location: start, length: end - start)), start, isName)
        }
    }
}
