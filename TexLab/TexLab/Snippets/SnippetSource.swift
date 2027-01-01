//
//  SnippetSource.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A piece of LaTeX as its author thinks of it: an environment with a body, a command with
/// its arguments, a formula, some prose. Joining the sources of the nodes of a text gives
/// the text back exactly, so a snippet never loses anything of what it was made from.
nonisolated struct SourceNode: Sendable {
    nonisolated indirect enum Kind: Sendable {
        case space
        case comment
        /// Prose between two pieces of markup; in math, one letter or one number.
        case text
        /// A single character with a meaning of its own, or an operator in math.
        case symbol
        case verbatim
        /// The name has no backslash, and keeps its star.
        case command(String, [SourceArgument])
        case environment(String, [SourceArgument], [SourceNode])
        case math(open: String, [SourceNode], close: String)
        case group([SourceNode])
    }

    var kind: Kind
    var source: String
    /// Where it is in the text it was read from.
    var range: NSRange

    var isSpace: Bool { if case .space = kind { true } else { false } }
    var isComment: Bool { if case .comment = kind { true } else { false } }
    var hasParagraphBreak: Bool { isSpace && source.count { $0.isNewline } > 1 }
    var hasLineBreak: Bool { isSpace && source.contains { $0.isNewline } }

    var commandName: String? {
        if case .command(let name, _) = kind { name } else { nil }
    }

    var environmentName: String? {
        if case .environment(let name, _, _) = kind { name } else { nil }
    }
}

/// An argument with its brackets or braces.
nonisolated struct SourceArgument: Sendable {
    var isOptional: Bool
    var source: String
    var range: NSRange
    var body: [SourceNode]

    var inner: String { String(source.dropFirst().dropLast()) }
    var innerRange: NSRange { NSRange(location: range.location + 1, length: max(range.length - 2, 0)) }
    /// Whether it lists options such as `width=5cm`.
    var isKeyValue: Bool { isOptional && source.contains("=") }
}

/// Reads LaTeX into nodes. Forgiving: whatever isn't properly paired — a brace, a `$`, a
/// `\begin` — is read as the characters it consists of.
nonisolated struct SourceParser {
    /// Environments whose whole body is math.
    static let mathEnvironments = LaTeXLanguage.mathEnvironments.union([
        "aligned", "alignedat", "gathered", "split", "multlined", "cases", "dcases", "rcases",
        "matrix", "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix", "smallmatrix", "array", "subequations",
    ])
    private static let textCommandsInMath: Set<String> = ["text", "textbf", "textit", "textrm", "textup", "mbox", "intertext", "shortintertext", "label", "tag"]
    private static let optionalInMath: Set<String> = ["sqrt", "xrightarrow", "xleftarrow", "\\"]

    private let units: [unichar]
    private let string: NSString
    /// The closing brace of each opening one.
    private var braces: [Int: Int] = [:]
    /// For each matched `\begin`, its name, where the name's brace ends, and its `\end`.
    private var environments: [Int: (name: String, bodyStart: Int, bodyEnd: Int, end: Int)] = [:]
    private static let maximumDepth = 40

    static func nodes(in text: String) -> [SourceNode] {
        let parser = SourceParser(text)
        return parser.parse(0, parser.units.count, inMath: false, depth: 0)
    }

    private init(_ text: String) {
        string = text as NSString
        units = Array(text.utf16)
        pair()
    }

    private func substring(_ start: Int, _ end: Int) -> String {
        string.substring(with: NSRange(location: start, length: end - start))
    }

    private func isLetter(_ c: unichar) -> Bool {
        (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A) || c == Char.at
    }

    private func isDigit(_ c: unichar) -> Bool { c >= 0x30 && c <= 0x39 }

    private func nameEnd(after backslash: Int) -> Int {
        var end = backslash + 1
        while end < units.count, isLetter(units[end]) { end += 1 }
        return end
    }

    /// The name in the braces at `index`, and where they end.
    private func bracedName(at index: Int) -> (name: String, end: Int)? {
        guard index < units.count, units[index] == Char.openBrace else { return nil }
        var end = index + 1
        while end < units.count, units[end] != Char.closeBrace {
            guard units[end] != Char.newline, units[end] != Char.openBrace, end - index < 60 else { return nil }
            end += 1
        }
        guard end < units.count, end > index + 1 else { return nil }
        return (substring(index + 1, end), end + 1)
    }

    /// Finds the partners of braces and environments in one pass.
    private mutating func pair() {
        var openBraces: [Int] = []
        var open: [(name: String, start: Int, bodyStart: Int)] = []
        var i = 0
        let n = units.count
        while i < n {
            switch units[i] {
            case Char.percent:
                while i < n, units[i] != Char.newline { i += 1 }
            case Char.openBrace:
                openBraces.append(i)
                i += 1
            case Char.closeBrace:
                if let start = openBraces.popLast() { braces[start] = i }
                i += 1
            case Char.backslash:
                let end = nameEnd(after: i)
                guard end > i + 1 else {
                    i += 2
                    continue
                }
                let length = end - i - 1
                if length == 5, substring(i + 1, end) == "begin", let (name, after) = bracedName(at: end) {
                    if LaTeXLanguage.verbatimEnvironments.contains(name) {
                        let close = string.range(of: "\\end{\(name)}", options: .literal, range: NSRange(location: after, length: n - after))
                        if close.location != NSNotFound {
                            environments[i] = (name, after, close.location, NSMaxRange(close))
                            i = NSMaxRange(close)
                            continue
                        }
                    }
                    open.append((name, i, after))
                    i = after
                } else if length == 3, substring(i + 1, end) == "end", let (name, after) = bracedName(at: end) {
                    if let index = open.lastIndex(where: { $0.name == name }) {
                        environments[open[index].start] = (name, open[index].bodyStart, i, after)
                        open.removeSubrange(index...)
                    }
                    i = after
                } else if length == 4, end < n, substring(i + 1, end) == "verb" {
                    let delimiter = units[end]
                    i = end + 1
                    while i < n, units[i] != delimiter, units[i] != Char.newline { i += 1 }
                    i += 1
                } else {
                    i = end
                }
            default:
                i += 1
            }
        }
    }

    private func parse(_ start: Int, _ limit: Int, inMath: Bool, depth: Int) -> [SourceNode] {
        var nodes: [SourceNode] = []
        var i = start
        func add(_ kind: SourceNode.Kind, _ from: Int, _ to: Int) {
            nodes.append(SourceNode(kind: kind, source: substring(from, to), range: NSRange(location: from, length: to - from)))
            i = to
        }
        guard depth < Self.maximumDepth else {
            if limit > start { add(.verbatim, start, limit) }
            return nodes
        }
        while i < limit {
            let c = units[i]
            if Char.isWhitespace(c) {
                var end = i + 1
                while end < limit, Char.isWhitespace(units[end]) { end += 1 }
                add(.space, i, end)
                continue
            }
            switch c {
            case Char.percent:
                var end = i + 1
                while end < limit, units[end] != Char.newline { end += 1 }
                add(.comment, i, end)
            case Char.openBrace:
                if let close = braces[i], close < limit {
                    add(.group(parse(i + 1, close, inMath: inMath, depth: depth + 1)), i, close + 1)
                } else {
                    add(.symbol, i, i + 1)
                }
            case Char.dollar:
                let isDisplay = i + 1 < limit && units[i + 1] == Char.dollar
                let width = isDisplay ? 2 : 1
                if !inMath, let close = closingDollar(from: i + width, limit: limit, isDisplay: isDisplay) {
                    let mark = isDisplay ? "$$" : "$"
                    add(.math(open: mark, parse(i + width, close, inMath: true, depth: depth + 1), close: mark), i, close + width)
                } else {
                    add(.symbol, i, i + 1)
                }
            case Char.backslash:
                parseCommand()
            default:
                if inMath {
                    var end = i + 1
                    if isDigit(c) {
                        while end < limit, isDigit(units[end]) || (units[end] == 0x2E && end + 1 < limit && isDigit(units[end + 1])) { end += 1 }
                        add(.text, i, end)
                    } else {
                        // Not half of a character outside the basic plane.
                        end = NSMaxRange(string.rangeOfComposedCharacterSequence(at: i))
                        add(isLetter(c) ? .text : .symbol, i, min(max(end, i + 1), limit))
                    }
                } else if [Char.ampersand, Char.tilde, Char.caret, Char.underscore, Char.hash, Char.closeBrace].contains(c) {
                    add(.symbol, i, i + 1)
                } else {
                    parseProse()
                }
            }
        }
        return nodes

        func parseProse() {
            var end = i
            var last = i
            var lineBreaks = 0
            scan: while end < limit {
                let c = units[end]
                switch c {
                case Char.newline:
                    lineBreaks += 1
                    if lineBreaks > 1 { break scan }
                case Char.space, Char.tab, Char.carriageReturn:
                    break
                case Char.backslash, Char.openBrace, Char.closeBrace, Char.dollar, Char.percent, Char.ampersand,
                     Char.tilde, Char.hash, Char.caret, Char.underscore:
                    break scan
                default:
                    lineBreaks = 0
                    last = end + 1
                }
                end += 1
            }
            add(.text, i, max(last, i + 1))
        }

        func parseCommand() {
            var end = nameEnd(after: i)
            if end == i + 1 {
                guard end < limit else { return add(.symbol, i, limit) }
                let next = units[end]
                if !inMath, next == Char.openParen || next == Char.openBracket {
                    let closer = next == Char.openParen ? "\\)" : "\\]"
                    if let close = find(closer, from: end + 1, limit: limit) {
                        add(.math(open: substring(i, end + 1), parse(end + 1, close, inMath: true, depth: depth + 1), close: closer), i, close + 2)
                        return
                    }
                }
                end = min(NSMaxRange(string.rangeOfComposedCharacterSequence(at: end)), limit)
                let name = substring(i + 1, end)
                let (arguments, after) = name == "\\" ? parseArguments(from: end, name: name) : ([], end)
                add(.command(name, arguments), i, after)
                return
            }
            guard end <= limit else { return add(.symbol, i, limit) }
            var name = substring(i + 1, end)
            if name == "begin", let environment = environments[i], environment.end <= limit {
                let isVerbatim = LaTeXLanguage.verbatimEnvironments.contains(environment.name)
                let (arguments, bodyStart) = parseArguments(from: environment.bodyStart, name: "begin", limit: environment.bodyEnd)
                let isMath = inMath || Self.mathEnvironments.contains(environment.name)
                let body = isVerbatim
                    ? [SourceNode(kind: .verbatim, source: substring(bodyStart, environment.bodyEnd), range: NSRange(location: bodyStart, length: environment.bodyEnd - bodyStart))]
                    : parse(bodyStart, environment.bodyEnd, inMath: isMath, depth: depth + 1)
                add(.environment(environment.name, arguments, body), i, environment.end)
                return
            }
            if name == "verb" || name == "verb*", end < limit {
                let delimiter = units[end]
                var close = end + 1
                while close < limit, units[close] != delimiter, units[close] != Char.newline { close += 1 }
                add(.command(name, []), i, min(close + 1, limit))
                return
            }
            if end < limit, units[end] == Char.star, !inMath || name == "operatorname" {
                name += "*"
                end += 1
            }
            let (arguments, after) = parseArguments(from: end, name: name)
            add(.command(name, arguments), i, after)
        }

        /// The arguments that follow directly: a space ends them, as writers use them.
        func parseArguments(from start: Int, name: String, limit innerLimit: Int? = nil) -> ([SourceArgument], Int) {
            let limit = innerLimit ?? limit
            var arguments: [SourceArgument] = []
            var at = start
            let allowsOptional = !inMath || Self.optionalInMath.contains(name) || name == "begin"
            let argumentIsMath = inMath && !Self.textCommandsInMath.contains(name)
            while at < limit {
                let isOptional = units[at] == Char.openBracket
                let close: Int?
                if units[at] == Char.openBrace {
                    close = braces[at].flatMap { $0 < limit ? $0 : nil }
                } else if isOptional, allowsOptional {
                    close = closingBracket(from: at + 1, limit: limit)
                } else {
                    close = nil
                }
                guard let close else { break }
                arguments.append(SourceArgument(
                    isOptional: isOptional,
                    source: substring(at, close + 1),
                    range: NSRange(location: at, length: close + 1 - at),
                    body: parse(at + 1, close, inMath: argumentIsMath, depth: depth + 1)
                ))
                at = close + 1
            }
            return (arguments, at)
        }
    }

    private func closingDollar(from start: Int, limit: Int, isDisplay: Bool) -> Int? {
        var i = start
        while i < limit {
            switch units[i] {
            case Char.backslash:
                i += 1
            case Char.dollar:
                if !isDisplay { return i > start ? i : nil }
                if i + 1 < limit, units[i + 1] == Char.dollar { return i }
            case Char.openBrace:
                // `\text{for $x$}` has dollars of its own.
                if let close = braces[i], close < limit { i = close }
            case Char.newline:
                // TeX ends math at the end of a paragraph.
                var next = i + 1
                while next < limit, units[next] == Char.space || units[next] == Char.tab { next += 1 }
                if next < limit, units[next] == Char.newline { return nil }
            default:
                break
            }
            i += 1
        }
        return nil
    }

    private func closingBracket(from start: Int, limit: Int) -> Int? {
        var i = start
        while i < limit {
            switch units[i] {
            case Char.backslash:
                i += 1
            case Char.closeBracket:
                return i
            case Char.openBrace:
                guard let close = braces[i], close < limit else { return nil }
                i = close
            case Char.closeBrace:
                return nil
            case Char.percent:
                while i < limit, units[i] != Char.newline { i += 1 }
                continue
            case Char.newline where i + 1 < limit && units[i + 1] == Char.newline:
                return nil
            default:
                break
            }
            i += 1
        }
        return nil
    }

    private func find(_ closer: String, from start: Int, limit: Int) -> Int? {
        let second = Array(closer.utf16)[1]
        var i = start
        while i + 1 < limit {
            if units[i] == Char.backslash {
                if units[i + 1] == second { return i }
                i += 2
            } else {
                i += 1
            }
        }
        return nil
    }
}
