//
//  SnippetDraft.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// Text on its way to becoming a snippet, or a snippet being edited: its parts, each of
/// which is a blank or not. Clicking a part turns it into a blank or back.
nonisolated struct SnippetDraft: Sendable, Equatable {
    nonisolated struct Part: Sendable, Hashable {
        /// Where it is in the source, in UTF-16 offsets.
        var range: NSRange
        var name: String
        var isBlank: Bool
        var link: Int?
        var isOptional = false
    }

    private(set) var source: String
    private(set) var parts: [Part]

    /// The most text that is taken apart; a longer selection is offered as it is.
    static let maximumLength = 20_000
    private static let maximumParts = 500

    // MARK: - Making one

    /// A draft of `selection` with the blanks TexLab proposes. Where the document has other
    /// places like it, what differs between them decides; elsewhere it's what a part is:
    /// a caption, a label's key, the content of an environment.
    init(selection: String, similarIn documents: [[SourceNode]] = [], projectCommands: Set<String> = []) {
        source = SnippetTemplate.normalized(selection)
        parts = []
        guard (source as NSString).length <= Self.maximumLength else { return }
        let nodes = SourceParser.nodes(in: source)
        var finder = PartFinder(projectCommands: projectCommands, nodes: nodes)
        finder.find(in: nodes)
        parts = finder.parts
        if let blanks = Self.evidence(for: nodes, source: source, in: documents) {
            merge(blanks)
        }
        tidy()
        linkSameText()
    }

    /// A draft of a snippet, to edit it.
    init(template: SnippetTemplate) {
        source = template.text(\.example)
        var blanks: [Part] = []
        var location = 0
        for piece in template.pieces {
            switch piece {
            case .text(let text):
                location += (text as NSString).length
            case .blank(let blank):
                let length = (blank.example as NSString).length
                blanks.append(Part(range: NSRange(location: location, length: length), name: blank.name, isBlank: true, link: blank.link, isOptional: blank.isOptional))
                location += length
            }
        }
        parts = []
        if (source as NSString).length <= Self.maximumLength {
            let nodes = SourceParser.nodes(in: source)
            var finder = PartFinder(projectCommands: [], nodes: nodes)
            finder.find(in: nodes)
            parts = finder.parts.map { part in
                var part = part
                part.isBlank = false
                part.link = nil
                return part
            }
        }
        // The snippet's own blanks, and the parts that aren't in them.
        parts = (parts.filter { part in
            !blanks.contains { NSIntersectionRange($0.range, part.range).length > 0 || NSLocationInRange($0.range.location, part.range) }
        } + blanks).sorted { ($0.range.location, $0.range.length) < ($1.range.location, $1.range.length) }
    }

    /// The blanks the other places like this one suggest, or nil if there are none.
    private static func evidence(for nodes: [SourceNode], source: String, in documents: [[SourceNode]]) -> [Part]? {
        let own = nodes.filter { !$0.isSpace && !$0.isComment }
        guard !own.isEmpty, own.count <= 8, own.contains(where: { $0.commandName != nil || $0.environmentName != nil }) else { return nil }
        let heads = own.map(SnippetDetector.signature)
        var seen: Set<String> = [own.map(\.source).joined().filter { !$0.isWhitespace }]
        var others: [[SourceNode]] = []
        func search(_ list: [SourceNode]) {
            let significant = list.filter { !$0.isSpace && !$0.isComment }
            if significant.count >= heads.count {
                let signatures = significant.map(SnippetDetector.signature)
                for start in 0...(significant.count - heads.count) where others.count < 12 && Array(signatures[start..<start + heads.count]) == heads {
                    let match = significant[start..<start + heads.count]
                    if seen.insert(match.map(\.source).joined().filter { !$0.isWhitespace }).inserted { others.append(Array(match)) }
                }
            }
            for node in significant {
                if case .environment(let name, _, let body) = node.kind, !SnippetNames.opaqueEnvironments.contains(name) { search(body) }
            }
        }
        documents.forEach(search)
        guard !others.isEmpty else { return nil }
        let template = SnippetGeneralizer.template(of: [nodes] + others, keepsFirst: true)
        // Only if nothing was lost on the way.
        guard template.text(\.example) == source else { return nil }
        return SnippetDraft(blanksOf: template).parts
    }

    private init(blanksOf template: SnippetTemplate) {
        source = ""
        parts = []
        var location = 0
        for piece in template.pieces {
            switch piece {
            case .text(let text): location += (text as NSString).length
            case .blank(let blank):
                let length = (blank.example as NSString).length
                parts.append(Part(range: NSRange(location: location, length: length), name: blank.name, isBlank: true, isOptional: blank.isOptional))
                location += length
            }
        }
    }

    private mutating func merge(_ blanks: [Part]) {
        let always: Set<String> = [String(localized: "label"), String(localized: "caption"), SnippetNames.content, String(localized: "picture"), String(localized: "title"), String(localized: "heading")]
        var kept: [Part] = []
        for var part in parts {
            if blanks.contains(where: { NSIntersectionRange($0.range, part.range).length > 0 }) { continue }
            // The same everywhere, so it stays, unless it's something nobody writes twice.
            if part.isBlank, !always.contains(part.name) { part.isBlank = false }
            kept.append(part)
        }
        parts = kept + blanks.filter { $0.range.length > 0 }
    }

    /// In order, and never one inside another.
    private mutating func tidy() {
        let length = (source as NSString).length
        var end = 0
        parts = parts.filter { $0.range.length > 0 && NSMaxRange($0.range) <= length }
            .sorted { ($0.range.location, -$0.range.length) < ($1.range.location, -$1.range.length) }
            .filter { part in
                guard part.range.location >= end else { return false }
                end = NSMaxRange(part.range)
                return true
            }
        if parts.count > Self.maximumParts {
            parts = parts.filter(\.isBlank)
        }
    }

    /// A word that is there twice — a picture's name in its label — is one blank.
    private mutating func linkSameText() {
        let string = source as NSString
        var groups: [String: [Int]] = [:]
        for (index, part) in parts.enumerated() {
            let text = string.substring(with: part.range)
            guard text.count(where: \.isLetter) >= 3, !text.contains("\n"), text.count <= 60 else { continue }
            groups[text, default: []].append(index)
        }
        var link = 1
        for (_, indices) in groups.sorted(by: { $0.value[0] < $1.value[0] }) where indices.count > 1 && indices.contains(where: { parts[$0].isBlank }) {
            for index in indices {
                parts[index].link = link
                parts[index].isBlank = true
                parts[index].name = parts[indices[0]].name
            }
            link += 1
        }
    }

    // MARK: - Changing it

    /// Makes a part a blank, or text again, with those filled in together with it.
    mutating func toggle(_ index: Int) {
        guard parts.indices.contains(index) else { return }
        let isBlank = !parts[index].isBlank
        for other in parts.indices where other == index || (parts[index].link != nil && parts[other].link == parts[index].link) {
            parts[other].isBlank = isBlank
        }
    }

    var template: SnippetTemplate {
        var template = SnippetTemplate()
        for fragment in fragments {
            switch fragment {
            case .text(let text): template.append(text)
            case .part(let index, let text):
                let part = parts[index]
                if part.isBlank {
                    template.pieces.append(.blank(SnippetBlank(name: part.name, example: text, link: part.link, isOptional: part.isOptional)))
                } else {
                    template.append(text)
                }
            }
        }
        return template
    }

    nonisolated enum Fragment: Hashable {
        case text(String)
        case part(Int, String)
    }

    /// The source in order: what can be clicked and what can't.
    var fragments: [Fragment] {
        let string = source as NSString
        var result: [Fragment] = []
        var location = 0
        for (index, part) in parts.enumerated() where part.range.location >= location && NSMaxRange(part.range) <= string.length {
            if part.range.location > location {
                result.append(.text(string.substring(with: NSRange(location: location, length: part.range.location - location))))
            }
            result.append(.part(index, string.substring(with: part.range)))
            location = NSMaxRange(part.range)
        }
        if location < string.length {
            result.append(.text(string.substring(from: location)))
        }
        return result
    }
}

/// Finds the parts of a selection a writer may want to fill in, and which to propose.
private nonisolated struct PartFinder {
    var projectCommands: Set<String>
    var parts: [SnippetDraft.Part] = []
    /// Nothing but words: a phrase, kept as it is.
    private let isPhrase: Bool
    /// Nothing but math, which is taken apart instead of being one blank.
    private let isFormula: Bool

    private static let formatting: Set<String> = ["textbf", "textit", "emph", "texttt", "textsc", "textsf", "textrm", "textup", "underline"]
    /// Commands whose arguments say how something looks, which rarely changes.
    private static let settings: Set<String> = [
        "rule", "vspace", "vspace*", "hspace", "hspace*", "setlength", "renewcommand", "newcommand", "usepackage", "addtolength", "setcounter",
        "definecolor", "color", "textcolor", "documentclass", "pgfplotsset", "tikzset",
    ]
    private static let leafMath: Set<String> = ["frac", "dfrac", "tfrac", "sqrt", "binom", "text", "pmod", "overline", "underline", "vec", "hat", "bar"]

    init(projectCommands: Set<String>, nodes: [SourceNode]) {
        self.projectCommands = projectCommands
        let significant = nodes.filter { !$0.isSpace && !$0.isComment }
        isFormula = significant.allSatisfy { node in
            if case .math = node.kind { return true }
            return node.environmentName.map(SourceParser.mathEnvironments.contains) ?? false
        }
        isPhrase = !isFormula && significant.allSatisfy { node in
            switch node.kind {
            case .text, .symbol, .math("$", _, _): true
            case .command(let name, _): SnippetNames.inlineCommands.contains(name) && name != "item" && !LaTeXLanguage.referenceCommands.contains(name)
            default: false
            }
        }
    }

    private mutating func add(_ range: NSRange, _ name: String, _ isBlank: Bool, isOptional: Bool = false) {
        guard range.length > 0 else { return }
        parts.append(.init(range: range, name: name, isBlank: isBlank, isOptional: isOptional))
    }

    /// The nodes' text, without the spaces around it.
    private mutating func addAll(_ nodes: [SourceNode], _ name: String, _ isBlank: Bool, isOptional: Bool = false) {
        guard let first = nodes.first(where: { !$0.isSpace }), let last = nodes.last(where: { !$0.isSpace }) else { return }
        add(NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location), name, isBlank, isOptional: isOptional)
    }

    private mutating func addWords(_ node: SourceNode, blankNumbers: Bool) {
        let string = node.source as NSString
        var index = 0
        while index < string.length {
            func isWord(_ i: Int) -> Bool {
                Unicode.Scalar(string.character(at: i)).map(CharacterSet.alphanumerics.contains) ?? true
            }
            guard isWord(index) else { index += 1; continue }
            var end = index + 1
            while end < string.length, isWord(end) { end += 1 }
            let isNumber = string.substring(with: NSRange(location: index, length: end - index)).allSatisfy(\.isNumber)
            add(NSRange(location: node.range.location + index, length: end - index), isNumber ? String(localized: "number") : String(localized: "text"), isNumber && blankNumbers)
            index = end
        }
    }

    mutating func find(in nodes: [SourceNode]) {
        if isPhrase {
            for node in nodes {
                switch node.kind {
                case .text: addWords(node, blankNumbers: false)
                case .math(_, let body, _): addAll(body, String(localized: "math"), true)
                case .command(let name, let arguments): addArguments(arguments, of: name)
                default: break
                }
            }
            return
        }
        // Prose in a run is one part; markup in it is looked into.
        var prose: [SourceNode] = []
        func flush(_ finder: inout PartFinder) {
            while prose.last?.isSpace == true { prose.removeLast() }
            if prose.contains(where: { $0.source.contains { $0.isLetter || $0.isNumber } }) {
                finder.addAll(prose, SnippetNames.content, true)
            }
            prose = []
        }
        for (index, node) in nodes.enumerated() {
            if node.isComment {
                flush(&self)
                continue
            }
            if node.isSpace {
                if !prose.isEmpty { prose.append(node) }
                continue
            }
            switch node.kind {
            case .environment(let name, let arguments, let body):
                flush(&self)
                addEnvironment(name, arguments, body)
            case .math(_, let body, _):
                if isFormula {
                    findMath(in: body)
                } else if SnippetGeneralizer.isBlock(node, at: index, in: nodes) || prose.isEmpty && !continuesProse(after: index, in: nodes) {
                    flush(&self)
                    addAll(body, String(localized: "math"), true)
                } else {
                    prose.append(node)
                }
            case .command(let name, let arguments):
                let startsSentence = prose.isEmpty && SnippetGeneralizer.startsLine(index, in: nodes) && Self.formatting.contains(name) && !continuesProse(after: index, in: nodes)
                let isOwn = prose.isEmpty && !arguments.isEmpty && !SnippetNames.inlineCommands.contains(name)
                if startsSentence || isOwn || SnippetGeneralizer.isBlock(node, at: index, in: nodes) || LaTeXLanguage.referenceCommands.contains(name) && prose.isEmpty {
                    flush(&self)
                    addArguments(arguments, of: name)
                } else {
                    prose.append(node)
                }
            case .group(let body) where prose.isEmpty:
                find(in: body)
            default:
                prose.append(node)
            }
        }
        flush(&self)
    }

    /// Whether words follow on the same line, so that the node is part of a sentence.
    private func continuesProse(after index: Int, in nodes: [SourceNode]) -> Bool {
        var next = index + 1
        while next < nodes.count, nodes[next].isSpace, !nodes[next].hasLineBreak { next += 1 }
        guard next < nodes.count, case .text = nodes[next].kind else { return false }
        return nodes[next].source.contains(where: \.isLetter)
    }

    private mutating func addEnvironment(_ name: String, _ arguments: [SourceArgument], _ body: [SourceNode]) {
        for argument in arguments {
            if argument.isKeyValue {
                addOptions(argument)
            } else if argument.isOptional {
                let isPlacement = argument.inner.allSatisfy { "htbpH!".contains($0) }
                add(argument.innerRange, isPlacement ? String(localized: "position") : String(localized: "title"), !isPlacement, isOptional: !isPlacement)
            } else {
                add(argument.innerRange, name == "frame" ? String(localized: "title") : String(localized: "setting"), name == "frame" || projectCommands.contains(name))
            }
        }
        if LaTeXLanguage.verbatimEnvironments.contains(name) {
            let source = body.map(\.source).joined() as NSString
            let content = source.range(of: source.trimmingCharacters(in: .whitespacesAndNewlines))
            if content.location != NSNotFound, let start = body.first?.range.location {
                add(NSRange(location: start + content.location, length: content.length), String(localized: "code"), true)
            }
        } else if SnippetNames.opaqueEnvironments.contains(name) {
            addAll(body, SnippetNames.content, true)
        } else if SourceParser.mathEnvironments.contains(name), !isFormula {
            addAll(body, String(localized: "math"), true)
        } else if isFormula {
            findMath(in: body)
        } else {
            find(in: body)
        }
    }

    /// The value of each option.
    private mutating func addOptions(_ argument: SourceArgument) {
        let string = argument.inner as NSString
        var depth = 0, equals: Int?, start = 0
        for index in 0...string.length {
            let c = index < string.length ? string.character(at: index) : Char.comma
            if c == Char.openBrace || c == Char.openBracket { depth += 1 }
            if c == Char.closeBrace || c == Char.closeBracket { depth -= 1 }
            if c == 0x3D, depth == 0, equals == nil { equals = index }
            guard c == Char.comma, depth == 0 || index == string.length else { continue }
            if let equals {
                let key = string.substring(with: NSRange(location: start, length: equals - start)).trimmingCharacters(in: .whitespacesAndNewlines)
                let raw = string.substring(with: NSRange(location: equals + 1, length: index - equals - 1)) as NSString
                let value = raw.range(of: raw.trimmingCharacters(in: .whitespacesAndNewlines))
                if value.location != NSNotFound {
                    add(NSRange(location: argument.innerRange.location + equals + 1 + value.location, length: value.length), key, false)
                }
            }
            equals = nil
            start = index + 1
        }
    }

    private mutating func addArguments(_ arguments: [SourceArgument], of name: String) {
        let isOwn = projectCommands.contains(name)
        for argument in arguments {
            if argument.isKeyValue {
                addOptions(argument)
            } else if name == "label" {
                let string = argument.inner as NSString
                let colon = string.range(of: ":", options: .backwards)
                let skipped = colon.location == NSNotFound ? 0 : NSMaxRange(colon)
                add(NSRange(location: argument.innerRange.location + skipped, length: string.length - skipped), String(localized: "label"), true)
            } else if name == "\\" || Self.settings.contains(name) || argument.isOptional && !isOwn {
                add(argument.innerRange, String(localized: "setting"), false)
            } else if Self.formatting.contains(name), !isPhrase, argument.body.count == 1, case .text = argument.body[0].kind,
                      argument.inner.contains(where: \.isNumber), argument.inner.contains(where: \.isLetter) {
                // “Case 3:” is fixed but for its number.
                addWords(argument.body[0], blankNumbers: true)
            } else {
                add(argument.innerRange, isOwn ? String(localized: "argument") : SnippetNames.blank(of: name), !(isPhrase && Self.formatting.contains(name)))
            }
        }
    }

    private mutating func findMath(in nodes: [SourceNode]) {
        var isScript = false
        for node in nodes {
            defer {
                if !node.isSpace { isScript = node.source == "^" || node.source == "_" }
            }
            switch node.kind {
            case .text:
                let isNumber = node.source.first?.isNumber == true
                add(node.range, isNumber ? String(localized: "number") : String(localized: "symbol"), isNumber && !isScript)
            case .command(let name, let arguments):
                for argument in arguments {
                    let isLeaf = !argument.body.contains { if case .command(_, let inner) = $0.kind { !inner.isEmpty } else { false } }
                    if isLeaf {
                        add(argument.innerRange, SnippetNames.blank(of: name), Self.leafMath.contains(name) || projectCommands.contains(name))
                    } else {
                        findMath(in: argument.body)
                    }
                }
            case .group(let body):
                if isScript {
                    addAll(body, String(localized: "math"), false)
                } else {
                    findMath(in: body)
                }
            case .environment(_, _, let body):
                findMath(in: body)
            default:
                break
            }
        }
    }
}

// MARK: - Names and triggers

/// Proposes what to call a snippet and what to type for it.
nonisolated enum SnippetNamer {
    private static func environmentName(_ name: String, _ arguments: [SourceArgument]) -> String {
        let options = arguments.first { $0.isOptional }?.source ?? ""
        switch name {
        case "enumerate":
            if options.contains("\\alph") || options.contains("\\Alph") || options.contains("(a)") { return String(localized: "Lettered List") }
            if options.contains("\\roman") || options.contains("\\Roman") || options.contains("(i)") { return String(localized: "Roman Numeral List") }
            return String(localized: "Numbered List")
        case "itemize": return String(localized: "Bulleted List")
        case "description": return String(localized: "Description List")
        case "center": return String(localized: "Centred")
        case "tabular", "tabularx", "tabular*", "table", "longtable": return String(localized: "Table")
        case "tikzpicture": return String(localized: "Drawing")
        case "groupplot": return String(localized: "Plots")
        case "axis": return String(localized: "Plot")
        case "equation", "equation*": return String(localized: "Equation")
        case "align", "align*", "aligned": return String(localized: "Aligned Equations")
        default: return words(name)
        }
    }

    /// “myTheorem” or “my-theorem” as a title.
    static func words(_ name: String) -> String {
        var result = ""
        for character in name where character != "*" {
            if character == "-" || character == "_" || character == "@" {
                result += " "
            } else {
                if character.isUppercase, result.last?.isLowercase == true { result += " " }
                result.append(character)
            }
        }
        return result.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// What makes an environment special: the drawing in a figure.
    private static func inside(_ nodes: [SourceNode], depth: Int = 0) -> String? {
        for node in nodes {
            if case .environment(let name, let arguments, let body) = node.kind {
                return (depth < 2 && name == "tikzpicture" ? inside(body, depth: depth + 1) : nil) ?? environmentName(name, arguments)
            }
            if node.commandName == "includegraphics" { return String(localized: "Picture") }
        }
        return nil
    }

    static func name(of nodes: [SourceNode]) -> String {
        var names: [String] = []
        func add(_ name: String) { if !name.isEmpty, !names.contains(name) { names.append(name) } }
        for node in nodes {
            switch node.kind {
            case .environment(let name, let arguments, let body):
                let own = environmentName(name, arguments)
                if name == "center", let inner = inside(body) {
                    add(String(localized: "Centred \(inner)"))
                } else if ["figure", "figure*", "table", "table*"].contains(name), let inner = inside(body), inner != own, name.hasPrefix("table") || inner != String(localized: "Picture") {
                    add(String(localized: "\(own) with \(inner)"))
                } else {
                    add(own)
                }
            case .command(let name, let arguments):
                if name == "rule" || name == "hrule" {
                    add(String(localized: "Line"))
                } else if ["textbf", "emph", "textit", "underline"].contains(name), let text = arguments.last?.inner {
                    add(text.split { !$0.isLetter }.prefix(3).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "))
                } else if name == "input" || name == "include" {
                    add(String(localized: "File"))
                } else if name == "includegraphics" {
                    add(String(localized: "Picture"))
                } else if !SnippetNames.spacingCommands.contains(name), name.first?.isLetter == true, name != "item", name != "label" {
                    add(words(name))
                }
            default: break
            }
        }
        if names.isEmpty {
            if case .math(_, let body, _)? = nodes.first(where: { !$0.isSpace })?.kind { return mathName(of: body) }
            let prose = nodes.map(\.source).joined(separator: " ").split { !$0.isLetter }.prefix(4)
            return prose.isEmpty ? String(localized: "Snippet") : prose.joined(separator: " ")
        }
        if names.count > 2 { names = Array(names.prefix(2)) }
        return names.formatted(.list(type: .and))
    }

    private static let glyphs: [String: String] = Dictionary(
        SymbolCatalog.categories.flatMap(\.symbols).map { ($0.command, $0.glyph) },
        uniquingKeysWith: { first, _ in first }
    )

    /// A formula as it looks, as far as characters can: “≡ … (mod …)”.
    static func mathName(of nodes: [SourceNode]) -> String {
        var result = ""
        for node in nodes {
            switch node.kind {
            case .space, .comment: if result.last != " " { result += " " }
            case .command("pmod", let arguments): result += "(mod " + (arguments.first?.inner ?? "") + ")"
            case .command(let name, let arguments):
                if arguments.isEmpty {
                    result += glyphs["\\" + name] ?? ([",", ";", "!", ":", " ", "quad", "qquad", "left", "right", "big", "Big", "bigl", "bigr"].contains(name) ? "" : name)
                } else {
                    result += arguments.map(\.inner).joined(separator: " ")
                }
            default: result += node.source
            }
        }
        let clean = result.filter { !"{}\\$".contains($0) }.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return clean.isEmpty ? String(localized: "Formula") : String(clean.prefix(32))
    }

    /// Something short to type that isn't a LaTeX command or taken: `lemp` for “Lemma and
    /// Proof”.
    static func trigger(for name: String, avoiding taken: Set<String>) -> String {
        let skipped: Set<String> = ["and", "with", "the", "of", "a"]
        let words = name.folding(options: .diacriticInsensitive, locale: nil).lowercased()
            .split { !($0.isASCII && $0.isLetter) }.map(String.init).filter { !skipped.contains($0) }
        var base = ""
        if words.count == 1 {
            base = String(words[0].prefix(4))
        } else if let first = words.first {
            base = String(first.prefix(3)) + words.dropFirst().prefix(3).compactMap(\.first).map(String.init).joined()
        }
        while base.count < 3 { base += "x" }
        // Longer, letter by letter, then with a letter at the end.
        var candidates = [base]
        if words.count == 1 { candidates += (5...9).map { String(words[0].prefix($0)) } }
        candidates += "xyzabcdefghijklmnopqrstuvw".map { base + String($0) }
        return candidates.first { !taken.contains($0) } ?? base + "xx"
    }

    /// Triggers are letters, so that they can follow a backslash.
    static func cleaned(_ trigger: String) -> String {
        String(trigger.filter { $0.isASCII && $0.isLetter }.prefix(20))
    }
}
