//
//  VisualBlock.swift
//  TexLab
//

import Foundation

/// A theorem-like environment in the source, which the Visual editor sets off with a
/// coloured bar beside it, indented text and a heading.
nonisolated struct VisualBlock: Sendable, Equatable {
    /// What a block says, which decides its colour.
    nonisolated enum Style: Sendable, Equatable {
        /// Theorems, lemmas, corollaries and other results.
        case result
        case definition
        case example
        /// Exercises, problems and solutions.
        case exercise
        /// Remarks, notes and anything else.
        case remark
        case proof
    }

    /// The whole lines the block shows on, without the last line break and without the
    /// line of its `\end` when that is hidden.
    var range: NSRange
    var style: Style
    /// How many blocks this one is inside.
    var depth: Int

    /// The block after an edit that replaced text ending at `oldEnd` with `editedRange`.
    func adjusted(editedRange: NSRange, changeInLength delta: Int) -> VisualBlock {
        let oldEnd = NSMaxRange(editedRange) - delta
        func moved(_ location: Int) -> Int {
            if location >= oldEnd { return location + delta }
            return min(location, editedRange.location)
        }
        var copy = self
        let start = moved(range.location)
        copy.range = NSRange(location: start, length: max(moved(NSMaxRange(range)) - start, 0))
        return copy
    }
}

/// The theorem-like environments of a document: the usual names, their common short forms,
/// and those the document itself defines with `\newtheorem` or `\declaretheorem`.
nonisolated struct TheoremCatalog {
    nonisolated struct Entry: Sendable, Equatable {
        /// What the block is called, such as Definition.
        var title: String
        var style: VisualBlock.Style
    }

    private var entries: [String: Entry]

    private static let standard: [String: Entry] = {
        let results = ["theorem": "Theorem", "lemma": "Lemma", "corollary": "Corollary", "proposition": "Proposition",
                       "conjecture": "Conjecture", "claim": "Claim", "fact": "Fact",
                       "thm": "Theorem", "lem": "Lemma", "cor": "Corollary", "coro": "Corollary", "prop": "Proposition", "conj": "Conjecture"]
        let definitions = ["definition": "Definition", "notation": "Notation", "assumption": "Assumption", "axiom": "Axiom",
                           "defn": "Definition", "defi": "Definition", "dfn": "Definition"]
        let examples = ["example": "Example", "exmp": "Example", "eg": "Example"]
        let exercises = ["exercise": "Exercise", "problem": "Problem", "question": "Question", "solution": "Solution"]
        let remarks = ["remark": "Remark", "note": "Note", "rem": "Remark", "rmk": "Remark"]
        var all: [String: Entry] = ["proof": Entry(title: "Proof", style: .proof)]
        let groups: [([String: String], VisualBlock.Style)] = [
            (results, .result), (definitions, .definition), (examples, .example), (exercises, .exercise), (remarks, .remark),
        ]
        for (names, style) in groups {
            for (name, title) in names {
                all[name] = Entry(title: title, style: style)
            }
        }
        return all
    }()

    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"\\(?:newtheorem|spnewtheorem)\*?\s*\{([^{}\n]+)\}\s*(?:\[[^\]\n]*\]\s*)?\{([^{}\n]+)\}"#
    )
    private static let declarationPattern = try! NSRegularExpression(
        pattern: #"\\declaretheorem\s*(?:\[([^\]]*)\])?\s*\{([^{}\n]+)\}"#
    )
    private static let namePattern = try! NSRegularExpression(pattern: #"(?:^|,)\s*name\s*=\s*\{?([^,{}]+)"#)

    init(_ string: NSString) {
        entries = Self.standard
        let text = string as String
        let whole = NSRange(location: 0, length: string.length)
        for match in Self.definitionPattern.matches(in: text, range: whole) {
            define(string.substring(with: match.range(at: 1)), title: string.substring(with: match.range(at: 2)))
        }
        for match in Self.declarationPattern.matches(in: text, range: whole) {
            let name = string.substring(with: match.range(at: 2))
            var title = name.prefix(1).uppercased() + name.dropFirst()
            if match.range(at: 1).location != NSNotFound {
                let options = string.substring(with: match.range(at: 1)) as NSString
                if let found = Self.namePattern.firstMatch(in: options as String, range: NSRange(location: 0, length: options.length)) {
                    title = options.substring(with: found.range(at: 1))
                }
            }
            define(name, title: title)
        }
    }

    private mutating func define(_ rawName: String, title rawTitle: String) {
        let name = rawName.trimmingCharacters(in: .whitespaces)
        let title = OutlineParser.cleanTitle(rawTitle).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !title.isEmpty else { return }
        // Its colour follows what it's called: "Main Theorem" is a theorem.
        let words = title.lowercased().split(separator: " ").map(String.init)
        let style = words.reversed().compactMap { Self.standard[$0]?.style }.first ?? Self.standard[name]?.style ?? .remark
        entries[name] = Entry(title: title, style: style)
    }

    /// The entry for an environment, starred or not.
    func entry(for environment: String) -> Entry? {
        if let entry = entries[environment] { return entry }
        return environment.hasSuffix("*") ? entries[String(environment.dropLast())] : nil
    }
}

/// Finds the theorem-like blocks of a document, for the layout of the Visual editor.
nonisolated enum VisualBlockScanner {
    private static let pattern = try! NSRegularExpression(pattern: #"\\(begin|end)\s*\{([^{}\n]+)\}"#)

    /// The blocks in `string`, by where they start; a block inside another comes after it.
    static func scan(_ string: NSString) -> [VisualBlock] {
        let catalog = TheoremCatalog(string)
        let bodyStart = VisualScanner.bodyStart(in: string)
        let body = NSRange(location: bodyStart, length: string.length - bodyStart)
        var open: [(name: String, entry: TheoremCatalog.Entry, location: Int)] = []
        var verbatim: String?
        var blocks: [VisualBlock] = []

        for match in pattern.matches(in: string as String, range: body) {
            let isBegin = match.range(at: 1).length == 5
            let name = string.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            if let environment = verbatim {
                if !isBegin && name == environment { verbatim = nil }
                continue
            }
            let isVerbatim = LaTeXLanguage.verbatimEnvironments.contains(name)
            let entry = catalog.entry(for: name)
            guard isVerbatim || entry != nil, !isCommentedOut(match.range.location, in: string) else { continue }
            if isVerbatim {
                if isBegin { verbatim = name }
                continue
            }
            guard let entry else { continue }
            if isBegin {
                open.append((name, entry, match.range.location))
                continue
            }
            guard let index = open.lastIndex(where: { $0.name == name }) else { continue }
            let start = open[index]
            open.removeSubrange(index...)

            let firstLine = string.lineRange(for: NSRange(location: start.location, length: 0))
            let lastLine = string.lineRange(for: NSRange(location: match.range.location, length: 0))
            // A block on a single line has nothing to set off.
            guard lastLine.location > firstLine.location else { continue }
            var end = lineEnd(of: lastLine, in: string)
            if entry.style != .proof, isAlone(match.range, onLine: lastLine, in: string) {
                // The line of \end is hidden, together with its line break.
                end = lineEnd(of: string.lineRange(for: NSRange(location: lastLine.location - 1, length: 0)), in: string)
            }
            guard end > firstLine.location else { continue }
            blocks.append(VisualBlock(
                range: NSRange(location: firstLine.location, length: end - firstLine.location),
                style: entry.style,
                depth: open.count
            ))
        }
        return blocks.sorted {
            $0.range.location != $1.range.location ? $0.range.location < $1.range.location : $0.depth < $1.depth
        }
    }

    private static func lineEnd(of line: NSRange, in string: NSString) -> Int {
        var end = NSMaxRange(line)
        while end > line.location, string.character(at: end - 1) == Char.newline || string.character(at: end - 1) == Char.carriageReturn {
            end -= 1
        }
        return end
    }

    private static func isAlone(_ command: NSRange, onLine line: NSRange, in string: NSString) -> Bool {
        let before = NSRange(location: line.location, length: command.location - line.location)
        let after = NSRange(location: NSMaxRange(command), length: NSMaxRange(line) - NSMaxRange(command))
        return string.substring(with: before).trimmingCharacters(in: .whitespaces).isEmpty
            && string.substring(with: after).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func isCommentedOut(_ location: Int, in string: NSString) -> Bool {
        let start = string.lineRange(for: NSRange(location: location, length: 0)).location
        guard location > start else { return false }
        let prefix = string.substring(with: NSRange(location: start, length: location - start))
        return LaTeXText.stripComment(prefix) != prefix
    }
}
