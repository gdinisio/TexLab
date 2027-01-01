//
//  SnippetGeneralizer.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// What commands and environments are to a snippet: which stand on their own, which are
/// part of a sentence, and what goes in their blanks.
nonisolated enum SnippetNames {
    static var content: String { String(localized: "content") }

    /// Commands that are part of the prose around them.
    static let inlineCommands: Set<String> = LaTeXLanguage.labelReferenceCommands.union(LaTeXLanguage.citationCommands).union([
        "emph", "textbf", "textit", "texttt", "textsc", "textsf", "textrm", "textup", "underline", "footnote", "href", "url",
        "ldots", "dots", "LaTeX", "TeX", "textasciitilde", "textbackslash", "verb", "verb*", "small", "large", "bfseries", "itshape",
        "$", "%", "&", "_", "#", "{", "}", ",", ";", ":", "!", " ", "-", "\\", "\n", "par", "quad", "qquad", "S", "i", "item",
    ])

    /// Commands that only make room; a snippet of nothing else would be of little use.
    static let spacingCommands: Set<String> = [
        "medskip", "bigskip", "smallskip", "noindent", "newline", "par", "centering", "newpage", "clearpage", "vfill", "hfill",
        "vspace", "vspace*", "hspace", "hspace*", "pagebreak", "indent", "\\",
    ]

    /// Environments whose inside is a language of its own.
    static let opaqueEnvironments: Set<String> = [
        "tikzpicture", "scope", "axis", "groupplot", "semilogyaxis", "semilogxaxis", "loglogaxis", "tabular", "tabular*", "tabularx",
        "longtable", "array", "tabbing", "picture", "filecontents", "filecontents*", "thebibliography", "titlepage",
    ]

    /// Environments that only hold something: what they hold says what they are.
    static let wrapperEnvironments: Set<String> = [
        "figure", "figure*", "table", "table*", "center", "minipage", "tikzpicture", "flushleft", "flushright", "wrapfigure", "subfigure", "landscape",
    ]

    /// What the blank in a command's argument is called.
    static func blank(of command: String) -> String {
        switch command {
        case "caption", "caption*", "subcaption": String(localized: "caption")
        case "label": String(localized: "label")
        case "includegraphics", "includepdf": String(localized: "picture")
        case "input", "include", "subfile", "lstinputlisting": String(localized: "file")
        case "title", "frametitle": String(localized: "title")
        case "url", "href": String(localized: "link")
        case let name where LaTeXLanguage.labelReferenceCommands.contains(name): String(localized: "reference")
        case let name where LaTeXLanguage.citationCommands.contains(name): String(localized: "source")
        case let name where LaTeXLanguage.sectioningCommands.contains(name.replacingOccurrences(of: "*", with: "")): String(localized: "heading")
        case "frac", "dfrac", "tfrac", "binom": String(localized: "part")
        default: String(localized: "text")
        }
    }
}

/// Finds what several pieces of LaTeX have in common: the same markup stays, and what
/// differs becomes a blank. The first of them gives the spacing.
nonisolated struct SnippetGeneralizer {
    /// Whether everything in the first is kept, comments and options the others don't have
    /// included, because it's what the writer selected.
    var keepsFirst = false
    private(set) var template = SnippetTemplate()

    static func template(of instances: [[SourceNode]], keepsFirst: Bool = false) -> SnippetTemplate {
        var generalizer = SnippetGeneralizer(keepsFirst: keepsFirst)
        generalizer.addSequence(instances)
        return generalizer.template
    }

    /// What has to agree for two nodes to be the same structure.
    static func head(_ node: SourceNode) -> String {
        func shape(_ arguments: [SourceArgument]) -> String {
            arguments.map { $0.isOptional ? "o" : "m" }.joined()
        }
        switch node.kind {
        case .command(let name, let arguments): return "\\\(name):\(shape(arguments))"
        case .environment(let name, let arguments, _): return "{\(name):\(shape(arguments))"
        case .math(let open, _, _): return open
        case .group: return "{}"
        default: return node.source
        }
    }

    /// One after the other, node by node, without looking for what they have in common.
    private mutating func addSequence(_ lists: [[SourceNode]]) {
        let significant = lists.map { Self.significant($0, keepingComments: keepsFirst) }
        guard let first = lists.first, let count = significant.first?.count, significant.allSatisfy({ $0.count == count }) else {
            return addBody(lists, name: SnippetNames.content)
        }
        var index = 0
        for node in first {
            if node.isSpace || (node.isComment && keepsFirst) {
                template.append(node.source)
            } else if !node.isComment {
                addNode(significant.map { $0[index] })
                index += 1
            }
        }
    }

    private static func significant(_ nodes: [SourceNode], keepingComments: Bool) -> [SourceNode] {
        nodes.filter { !$0.isSpace && !$0.isComment }
    }

    private func source(_ nodes: [SourceNode]) -> String {
        nodes.map(\.source).joined()
    }

    private mutating func addNode(_ nodes: [SourceNode]) {
        guard let first = nodes.first else { return }
        if nodes.allSatisfy({ $0.source == first.source }) {
            template.append(first.source)
            return
        }
        let head = Self.head(first)
        guard nodes.allSatisfy({ Self.head($0) == head }) else {
            template.append(SnippetBlank(name: SnippetNames.content, example: first.source))
            return
        }
        switch first.kind {
        case .command(let name, _):
            template.append("\\" + name)
            let arguments = nodes.map { node -> [SourceArgument] in
                if case .command(_, let arguments) = node.kind { arguments } else { [] }
            }
            addArguments(arguments, name: SnippetNames.blank(of: name), isKey: name == "label")
        case .environment(let name, _, _):
            template.append("\\begin{\(name)}")
            var arguments: [[SourceArgument]] = []
            var bodies: [[SourceNode]] = []
            for node in nodes {
                if case .environment(_, let itsArguments, let body) = node.kind {
                    arguments.append(itsArguments)
                    bodies.append(body)
                }
            }
            addArguments(arguments, name: name.hasPrefix("tab") ? String(localized: "columns") : String(localized: "title"), isKey: false, isOptionalTitle: true)
            if LaTeXLanguage.listEnvironments.contains(name) {
                addItems(bodies)
            } else if SnippetNames.wrapperEnvironments.contains(name) {
                addBody(bodies, name: SnippetNames.content)
            } else if bodies.allSatisfy({ source($0) == source(bodies[0]) }) {
                template.append(source(bodies[0]))
            } else {
                addWhole(source(bodies[0]), name: SourceParser.mathEnvironments.contains(name) ? String(localized: "math") : SnippetNames.content)
            }
            template.append("\\end{\(name)}")
        case .math(let open, let body, let close):
            template.append(open)
            addWhole(source(body), name: String(localized: "math"))
            template.append(close)
        case .group:
            template.append("{")
            addWhole(String(first.source.dropFirst().dropLast()), name: SnippetNames.content)
            template.append("}")
        default:
            template.append(SnippetBlank(name: String(localized: "text"), example: first.source))
        }
    }

    /// A list starts with its first item; how many follow differs.
    private mutating func addItems(_ bodies: [[SourceNode]]) {
        let first = bodies[0]
        guard let item = first.firstIndex(where: { !$0.isSpace && !$0.isComment }), first[item].source == "\\item" else {
            return addWhole(source(first), name: SnippetNames.content)
        }
        template.append(source(Array(first[...item])))
        addWhole(source(Array(first[(item + 1)...])), name: String(localized: "item"))
    }

    private mutating func addArguments(_ lists: [[SourceArgument]], name: String, isKey: Bool, isOptionalTitle: Bool = false) {
        guard let first = lists.first, lists.allSatisfy({ $0.count == first.count }) else { return }
        for index in first.indices {
            let arguments = lists.map { $0[index] }
            let isOptional = first[index].isOptional
            let inner = arguments.map(\.inner)
            template.append(isOptional ? "[" : "{")
            if inner.allSatisfy({ $0 == inner[0] }) {
                template.append(inner[0])
            } else if arguments.contains(where: \.isKeyValue) {
                addOptions(inner)
            } else {
                addText(inner, name: name, isKey: isKey, isOptional: isOptional && isOptionalTitle)
            }
            template.append(isOptional ? "]" : "}")
        }
    }

    /// Short text that differs: “Case 1:” and “Case 2:” have all but the number in common.
    private mutating func addText(_ texts: [String], name: String, isKey: Bool, isOptional: Bool) {
        let first = Array(texts[0])
        let others = texts.dropFirst().map(Array.init)
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        var prefix = 0
        while prefix < first.count, others.allSatisfy({ prefix < $0.count && $0[prefix] == first[prefix] }) { prefix += 1 }
        var suffix = 0
        while suffix < first.count - prefix, others.allSatisfy({ suffix < $0.count - prefix && $0[$0.count - 1 - suffix] == first[first.count - 1 - suffix] }) {
            suffix += 1
        }
        if isKey {
            // The part up to the colon says what kind of label it is.
            prefix = first[..<prefix].lastIndex(of: ":").map { $0 + 1 } ?? 0
            suffix = 0
        } else {
            // Not in the middle of a word or a number, or of markup.
            while prefix > 0, isWord(first[prefix - 1]), ([first] + others).contains(where: { prefix < $0.count && isWord($0[prefix]) }) { prefix -= 1 }
            while suffix > 0, isWord(first[first.count - suffix]), ([first] + others).contains(where: { $0.count - suffix > 0 && isWord($0[$0.count - suffix - 1]) }) { suffix -= 1 }
            let fixed = String(first[..<prefix]) + String(first[(first.count - suffix)...])
            if fixed.count(where: isWord) < 3 || fixed.contains(where: { "\\{}$".contains($0) }) {
                prefix = 0
                suffix = 0
            }
        }
        let middle = ([first] + others).map { String($0[prefix..<($0.count - suffix)]) }
        let isNumber = middle.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
        template.append(String(first[..<prefix]))
        template.append(SnippetBlank(name: isNumber ? String(localized: "number") : name, example: middle[0], isOptional: isOptional))
        template.append(String(first[(first.count - suffix)...]))
    }

    private mutating func addWhole(_ text: String, name: String) {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, let range = text.range(of: content) else {
            return template.append(SnippetBlank(name: name, example: text))
        }
        template.append(String(text[..<range.lowerBound]))
        template.append(SnippetBlank(name: name, example: content))
        template.append(String(text[range.upperBound...]))
    }

    // MARK: - Options

    /// Options one by one: those with the same value everywhere stay, a value that differs
    /// is a blank, and an option only some have goes.
    private mutating func addOptions(_ lists: [String]) {
        let first = Self.options(in: lists[0])
        let others = lists.dropFirst().map { list in
            Dictionary(Self.options(in: list).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        }
        var isFirst = true
        for option in first {
            let matches = others.compactMap { $0[option.key] }
            guard keepsFirst || (matches.count == others.count && !option.key.isEmpty) else { continue }
            if !isFirst { template.append(",") }
            isFirst = false
            if matches.allSatisfy({ $0.value.trimmed == option.value.trimmed }) || option.value.trimmed.isEmpty {
                template.append(option.source)
            } else if let equals = option.source.firstIndex(of: "=") {
                template.append(String(option.source[...equals]))
                addWhole(option.value, name: option.key.split(separator: "/").first.map(String.init) ?? option.key)
            }
        }
        // The line break before a closing bracket on a line of its own.
        if let last = first.last, last.key.isEmpty, !keepsFirst {
            template.append("," + last.source)
        }
    }

    private struct Option {
        var source: String
        var key: String
        var value: String
    }

    private static func options(in list: String) -> [Option] {
        var parts: [String] = []
        var depth = 0
        var current = ""
        for character in list {
            if character == "{" || character == "[" { depth += 1 }
            if character == "}" || character == "]" { depth -= 1 }
            if character == ",", depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current)
        return parts.map { part in
            guard let equals = part.firstIndex(of: "=") else { return Option(source: part, key: part.trimmed, value: "") }
            return Option(source: part, key: String(part[..<equals]).trimmed, value: String(part[part.index(after: equals)...]))
        }
    }

    // MARK: - Bodies

    /// A stretch of prose, or markup that stands on its own.
    private struct Element {
        var nodes: [SourceNode]
        var isProse: Bool
        var source: String { nodes.map(\.source).joined() }
        var head: String { isProse ? "prose" : SnippetGeneralizer.head(nodes[0]) }
    }

    /// The elements of a body, and the space around them: one more than there are elements.
    private static func elements(of nodes: [SourceNode], keepingComments: Bool) -> (elements: [Element], spaces: [String]) {
        var elements: [Element] = []
        var spaces = [""]
        for (index, node) in nodes.enumerated() {
            if node.isSpace || node.isComment {
                spaces[spaces.count - 1] += node.isComment && !keepingComments ? "" : node.source
                continue
            }
            let isProse = !isBlock(node, at: index, in: nodes)
            if isProse, let last = elements.last, last.isProse {
                elements[elements.count - 1].nodes += (spaces.removeLast().isEmpty ? [] : between(last, and: index, in: nodes)) + [node]
                spaces.append("")
            } else {
                elements.append(Element(nodes: [node], isProse: isProse))
                spaces.append("")
            }
        }
        return (elements, spaces)
    }

    private static func between(_ element: Element, and index: Int, in nodes: [SourceNode]) -> [SourceNode] {
        guard let end = element.nodes.last.map({ NSMaxRange($0.range) }) else { return [] }
        return nodes[..<index].filter { $0.range.location >= end }
    }

    /// Whether a node stands on its own rather than in a sentence.
    static func isBlock(_ node: SourceNode, at index: Int, in nodes: [SourceNode]) -> Bool {
        switch node.kind {
        case .environment: return true
        case .math(let open, _, _): return open != "$" && open != "\\("
        case .command(let name, _):
            if name == "item" || name == "label" || SnippetNames.spacingCommands.contains(name) && name != "\\" && name != "par" { return true }
            return !SnippetNames.inlineCommands.contains(name) && startsLine(index, in: nodes)
        default: return false
        }
    }

    static func startsLine(_ index: Int, in nodes: [SourceNode]) -> Bool {
        guard index > 0 else { return true }
        let previous = nodes[index - 1]
        if previous.isSpace { return previous.hasLineBreak || index == 1 }
        // `\noindent\rule…`
        if let name = previous.commandName { return name != "item" && SnippetNames.spacingCommands.contains(name) && startsLine(index - 1, in: nodes) }
        return false
    }

    /// Bodies share how they begin and how they end; what is between is a blank.
    private mutating func addBody(_ lists: [[SourceNode]], name: String) {
        guard let first = lists.first else { return }
        let whole = source(first)
        if lists.allSatisfy({ source($0) == whole }) {
            template.append(whole)
            return
        }
        let bodies = lists.map { Self.elements(of: $0, keepingComments: keepsFirst) }
        let heads = bodies.map { $0.elements.map(\.head) }
        let (elements, spaces) = bodies[0]
        let shortest = heads.map(\.count).min() ?? 0
        var prefix = 0
        while prefix < shortest, heads.allSatisfy({ $0[prefix] == heads[0][prefix] }), heads[0][prefix] != "prose" { prefix += 1 }
        // Prose that's the same length of the way in lines up too, if there's markup after it.
        var suffix = 0
        while suffix < shortest - prefix, heads.allSatisfy({ $0[$0.count - 1 - suffix] == heads[0][elements.count - 1 - suffix] }) { suffix += 1 }
        func addElement(_ index: Int, fromEnd: Bool) {
            let matching = bodies.map { body in body.elements[fromEnd ? body.elements.count - (elements.count - index) : index] }
            if matching[0].isProse {
                let source = matching[0].source
                if matching.allSatisfy({ $0.source == source }) {
                    template.append(source)
                } else {
                    template.append(SnippetBlank(name: name, example: source))
                }
            } else {
                addNode(matching.map { $0.nodes[0] })
            }
        }
        for index in 0..<prefix {
            template.append(spaces[index])
            addElement(index, fromEnd: false)
        }
        let middleEnd = elements.count - suffix
        // What the first doesn't have isn't asked for.
        let having = bodies.count { $0.elements.count > prefix + suffix }
        let hasMiddle = elements.count > prefix + suffix && (keepsFirst || having * 2 > bodies.count)
        template.append(spaces[prefix])
        if hasMiddle {
            var example = ""
            for index in prefix..<max(middleEnd, prefix) {
                example += (index > prefix ? spaces[index] : "") + elements[index].source
            }
            template.append(SnippetBlank(name: name, example: example))
            if middleEnd > prefix { template.append(spaces[middleEnd]) }
        }
        for index in middleEnd..<elements.count {
            addElement(index, fromEnd: true)
            template.append(spaces[index + 1])
        }
    }
}

private extension String {
    nonisolated var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
