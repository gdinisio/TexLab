//
//  ReferenceWording.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A reference or citation in the source.
nonisolated struct VisualReference: Sendable, Equatable {
    /// The command without its star, such as `cref`.
    var command: String
    /// The optional arguments: a page, or a note before and one after.
    var notes: [String] = []
    var keys: [String]

    private static let notePattern = try! NSRegularExpression(pattern: #"\[([^\]\n]*)\]"#)

    /// From the command as far as its opening brace, and the keys in it.
    init(command: String, opening: String, keys: [String]) {
        self.command = command
        self.keys = keys
        let string = opening as NSString
        notes = Self.notePattern.matches(in: opening, range: NSRange(location: 0, length: string.length)).map { string.substring(with: $0.range(at: 1)) }
    }

    var isCitation: Bool { command.contains("cite") }
}

// External TexLab specialist
/// How a document words its references: as the packages and options in its preamble say. It
/// proposes what may have been printed, likeliest first; what was is found in the PDF.
nonisolated struct ReferenceWording: Sendable {
    private var packages: [String: String] = [:]
    /// Names set with `\crefname` and `\Crefname`: one, and more than one.
    private var names: [String: (one: String, more: String)] = [:]
    private var capitalNames: [String: (one: String, more: String)] = [:]
    private var autorefNames: [String: String] = [:]
    private var isEnglish = true
    private var bibliographyStyle = ""
    private var usesAuthorYear = false

    private static let packagePattern = try! NSRegularExpression(pattern: #"\\(?:usepackage|RequirePackage)\s*(?:\[([^\]]*)\])?\s*\{([^{}]+)\}"#)
    private static let namePattern = try! NSRegularExpression(pattern: #"\\([cC])refname\s*\{([^{}]+)\}\s*\{([^{}]*)\}\s*\{([^{}]*)\}"#)
    private static let autorefPattern = try! NSRegularExpression(
        pattern: #"\\(?:(?:re)?newcommand|providecommand|def)\*?\s*\{?\s*\\([A-Za-z]+)autorefname\s*\}?\s*\{([^{}]*)\}"#
    )

    init(preamble: String, printed: PrintedNumbers) {
        let source = preamble.components(separatedBy: "\n").map(LaTeXText.stripComment).joined(separator: "\n")
        let string = source as NSString
        let whole = NSRange(location: 0, length: string.length)
        func group(_ match: NSTextCheckingResult, _ index: Int) -> String {
            match.range(at: index).location == NSNotFound ? "" : string.substring(with: match.range(at: index))
        }
        for match in Self.packagePattern.matches(in: source, range: whole) {
            for name in group(match, 2).split(separator: ",") {
                packages[name.trimmingCharacters(in: .whitespacesAndNewlines)] = group(match, 1)
            }
        }
        for match in Self.namePattern.matches(in: source, range: whole) {
            let name = (one: group(match, 3), more: group(match, 4))
            if group(match, 1) == "C" { capitalNames[group(match, 2)] = name } else { names[group(match, 2)] = name }
        }
        for match in Self.autorefPattern.matches(in: source, range: whole) { autorefNames[group(match, 1)] = group(match, 2) }
        if let languages = packages["babel"] {
            let main = languages.split(separator: ",").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            isEnglish = main.isEmpty || main.contains("=") || ["english", "british", "american", "UKenglish", "USenglish", "australian", "canadian"].contains(main)
        } else if packages["polyglossia"] != nil {
            isEnglish = !source.contains("\\setdefaultlanguage") || source.contains("\\setdefaultlanguage{english}")
        }
        bibliographyStyle = printed.bibliographyStyle
        let options = packages["biblatex"] ?? packages["natbib"] ?? ""
        usesAuthorYear = packages["biblatex"] != nil
            ? options.contains("authoryear") || options.contains("apa") || options.contains("chicago")
            : packages["natbib"] != nil && !Self.flags(options).contains("numbers") && !Self.flags(options).contains("super")
                && printed.citations.values.contains { $0.year != nil && $0.authors != nil }
    }

    private static func flags(_ options: String) -> Set<String> {
        Set(options.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
    }

    // MARK: - References

    /// What cleveref calls things: shortened, and in full.
    private static let cleverNames: [String: (one: String, more: String, short: String?, shorts: String?)] = {
        var all: [String: (one: String, more: String, short: String?, shorts: String?)] = [
            "equation": ("equation", "equations", "eq.", "eqs."), "figure": ("figure", "figures", "fig.", "figs."),
            "subfigure": ("figure", "figures", "fig.", "figs."), "corollary": ("corollary", "corollaries", nil, nil),
            "appendix": ("appendix", "appendices", nil, nil), "subtable": ("table", "tables", nil, nil),
        ]
        for name in ["table", "part", "chapter", "section", "theorem", "lemma", "proposition", "definition", "result", "example", "remark", "note", "algorithm", "listing", "line", "footnote", "page"] {
            all[name] = (name, name + "s", nil, nil)
        }
        for name in ["subsection", "subsubsection", "subsubsubsection"] { all[name] = ("section", "sections", nil, nil) }
        for name in ["subappendix", "subsubappendix"] { all[name] = ("appendix", "appendices", nil, nil) }
        for name in ["enumi", "enumii", "enumiii", "enumiv"] { all[name] = ("item", "items", nil, nil) }
        return all
    }()

    /// What hyperref calls things.
    private static let autorefStandards: [String: String] = [
        "equation": "Equation", "Item": "item", "figure": "Figure", "table": "Table", "part": "Part", "appendix": "Appendix", "chapter": "chapter",
        "section": "section", "subsection": "subsection", "subsubsection": "subsubsection", "paragraph": "paragraph", "theorem": "Theorem",
        "Hfootnote": "footnote", "page": "page",
    ]

    /// What `reference` may print, likeliest first. `isSure` marks one that needs no looking
    /// up: the number alone, as TeX saved it.
    func candidates(for reference: VisualReference, labels: [PrintedNumbers.Label]) -> [(text: String, isSure: Bool)] {
        guard let first = labels.first else { return [] }
        switch reference.command {
        case "ref": return first.number.isEmpty ? [] : [(first.number, true)]
        case "eqref": return first.number.isEmpty ? [] : [("(\(first.number))", true)]
        case "pageref": return first.page.isEmpty ? [] : [(first.page, true)]
        case "nameref": return first.title.isEmpty ? [] : [(first.title, false)]
        case "autoref":
            guard !first.number.isEmpty else { return [] }
            let name = autorefNames[first.anchor] ?? (isEnglish ? Self.autorefStandards[first.anchor] : nil)
            return (name.map { [("\($0)\u{A0}\(first.number)", false)] } ?? []) + [(first.number, true)]
        default:
            guard labels.allSatisfy({ !$0.number.isEmpty }) else { return [] }
            return cleverCandidates(labels, isCapital: reference.command == "Cref")
        }
    }

    private func cleverCandidates(_ labels: [PrintedNumbers.Label], isCapital: Bool) -> [(text: String, isSure: Bool)] {
        // By what they are, in the order they come.
        var kinds: [String] = []
        var groups: [String: [String]] = [:]
        for label in labels {
            let type = label.type ?? label.anchor
            let kind = Self.cleverNames[type]?.one ?? type
            if groups[kind] == nil { kinds.append(type) }
            groups[kind, default: []].append(label.number)
        }
        func list(_ type: String) -> (text: String, count: Int) {
            let numbers = (groups[Self.cleverNames[type]?.one ?? type] ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let shown = numbers.map { type == "equation" ? "(\($0))" : $0 }
            return (Self.join(Self.ranges(numbers, shown: shown, word: " to ")), numbers.count)
        }
        func word(_ type: String, _ count: Int, capital: Bool, short: Bool) -> String? {
            let own = capital ? capitalNames[type] ?? names[type].map { ($0.one.capitalizedFirst, $0.more.capitalizedFirst) }
                : names[type] ?? capitalNames[type].map { ($0.one.lowercasedFirst, $0.more.lowercasedFirst) }
            if let own { return count > 1 ? own.more : own.one }
            guard isEnglish, let standard = Self.cleverNames[type] else { return nil }
            let word = count > 1 ? (short ? standard.shorts : nil) ?? standard.more : (short ? standard.short : nil) ?? standard.one
            return capital ? word.capitalizedFirst : word
        }
        let options = Self.flags(packages["cleveref"] ?? "")
        let capitalises = isCapital || options.contains("capitalise") || options.contains("capitalize")
        let isShort = !isCapital && !options.contains("noabbrev")
        var texts: [String] = []
        for short in [isShort, !isShort] {
            for capital in [capitalises, !capitalises] {
                var parts: [String] = []
                for (index, type) in kinds.enumerated() {
                    let (numbers, count) = list(type)
                    guard let word = word(type, count, capital: capital && (index == 0 || !isCapital), short: short) else { break }
                    parts.append(word + "\u{A0}" + numbers)
                }
                guard parts.count == kinds.count else { continue }
                texts.append(Self.join(parts))
                if parts.count > 2 { texts.append(Self.join(parts, last: ", and ")) }
            }
        }
        let numbers = Self.join(kinds.map { list($0).text })
        return texts.map { ($0, false) } + [(numbers, true)]
    }

    private static func join(_ parts: [String], last: String = " and ") -> String {
        guard let final = parts.last, parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + last + final
    }

    /// Three or more that follow one another, as the first and the last.
    private static func ranges(_ numbers: [String], shown: [String], word: String) -> [String] {
        func split(_ number: String) -> (String, Int)? {
            let digits = number.reversed().prefix { $0.isASCII && $0.isNumber }.reversed()
            return Int(String(digits)).map { (String(number.dropLast(digits.count)), $0) }
        }
        var result: [String] = []
        var start = 0
        while start < numbers.count {
            var end = start
            while end + 1 < numbers.count, let current = split(numbers[end]), let next = split(numbers[end + 1]), next == (current.0, current.1 + 1) { end += 1 }
            if end - start >= 2 {
                result.append(shown[start] + word + shown[end])
            } else {
                result += shown[start...end]
            }
            start = end + 1
        }
        return result
    }

    // MARK: - Citations

    func candidates(for reference: VisualReference, citations: [PrintedNumbers.Citation]) -> [String] {
        let isBiblatex = packages["biblatex"] != nil
        let after = reference.notes.last.map(Self.note) ?? ""
        let before = reference.notes.count > 1 ? Self.note(reference.notes[0]) : ""
        let note = after.isEmpty ? [""] : isBiblatex && after.allSatisfy({ $0.isNumber || "-–, ".contains($0) })
            ? [", " + (after.allSatisfy(\.isNumber) ? "p." : "pp.") + "\u{A0}" + after, ", " + after] : [", " + after]
        let lead = before.isEmpty ? "" : before + " "
        let authors = citations.compactMap(\.authors)
        let years = citations.compactMap(\.year)
        let hasNames = authors.count == citations.count && years.count == citations.count
        let brackets = [("[", "]"), ("(", ")")]
        var texts: [String] = []

        switch reference.command {
        case "citeauthor": return hasNames ? [authors.joined(separator: ", "), authors.joined(separator: " and ")] : []
        case "citeyear": return hasNames ? [years.joined(separator: ", ")] : []
        case "footcite": return []
        default: break
        }
        let isTextual = reference.command == "citet" || reference.command == "textcite" || (reference.command == "cite" && !isBiblatex && usesAuthorYear)
        if isTextual {
            guard hasNames, authors.count == citations.count else { return [] }
            for bracket in brackets {
                for tail in note {
                    let numbers = citations.map { usesAuthorYear ? $0.year : $0.number }.compactMap { $0 }
                    guard numbers.count == citations.count else { continue }
                    let parts = zip(authors, numbers).enumerated().map { index, pair in
                        "\(pair.0) \(bracket.0)\(index == 0 ? lead : "")\(pair.1)\(index == citations.count - 1 ? tail : "")\(bracket.1)"
                    }
                    texts += [parts.joined(separator: ", "), parts.joined(separator: "; "), parts.joined(separator: " and ")]
                }
            }
            return texts
        }
        if usesAuthorYear {
            guard hasNames else { return [] }
            let comma = isBiblatex ? " " : ", "
            // The same authors are named once: Knuth, 1984a,b.
            var merged: [String] = []
            for (index, author) in authors.enumerated() {
                if index > 0, authors[index - 1] == author, let last = merged.indices.last {
                    let same = years[index].prefix(4) == years[index - 1].prefix(4) && years[index].count > 4
                    merged[last] += same ? "," + years[index].dropFirst(4) : ", " + years[index]
                } else {
                    merged.append(author + comma + years[index])
                }
            }
            let plain = zip(authors, years).map { $0 + comma + $1 }
            let wraps = reference.command == "cite" && isBiblatex ? [("", "")] : brackets
            for parts in [merged, plain] {
                for separator in ["; ", ", "] {
                    for (open, close) in wraps { for tail in note { texts.append(open + lead + parts.joined(separator: separator) + tail + close) } }
                }
            }
            return texts
        }
        let numbers = citations.compactMap(\.number)
        guard numbers.count == citations.count else { return [] }
        let sorted = numbers.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        for parts in [numbers, sorted] {
            for separator in [", ", "; "] {
                for (open, close) in brackets { for tail in note { texts.append(open + lead + parts.joined(separator: separator) + tail + close) } }
            }
        }
        for tail in note { texts.append("[" + lead + Self.ranges(sorted, shown: sorted, word: "–").joined(separator: ", ") + tail + "]") }
        return texts
    }

    private static func note(_ source: String) -> String {
        source.replacingOccurrences(of: "~", with: "\u{A0}").replacingOccurrences(of: "--", with: "–")
            .replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "").replacingOccurrences(of: "\\ ", with: " ")
    }
}

nonisolated private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}
