//
//  SnippetDetector.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A structure the writer has typed several times.
nonisolated struct RepeatedStructure: Identifiable, Hashable, Sendable {
    /// What its places have in common, which stays the same as more are written.
    var id: String
    var snippet: PersonalSnippet
    var count: Int
    /// Where it is in the file on screen.
    var ranges: [NSRange]
}

/// What the project has to offer as snippets.
nonisolated struct ProjectSnippets: Sendable {
    /// From the commands and environments the project defines.
    var automatic: [PersonalSnippet] = []
    /// What's typed again and again, the most worthwhile first.
    var repeated: [RepeatedStructure] = []
    /// The commands and environments the project defines.
    var ownNames: Set<String> = []
    /// The project's files, read, to compare a selection with.
    var documents: [[SourceNode]] = []
}

/// Reads a project's sources for what would make a good snippet. Runs off the main thread.
nonisolated enum SnippetDetector {
    /// How often a structure is typed before it's worth mentioning.
    static let minimumCount = 3
    private static let maximumLength = 1_500_000
    private static let maximumSuggestions = 6

    /// `current` is the file on screen, `others` the rest of the document, and `definitions`
    /// packages and other files that only define things.
    static func snippets(current: String, others: [String], definitions: [String]) -> ProjectSnippets {
        var result = ProjectSnippets()
        let texts = [current] + others
        let defined = (texts + definitions).flatMap(Self.definitions)
        result.ownNames = Set(defined.map(\.name))
        guard texts.reduce(0, { $0 + $1.utf16.count }) < maximumLength else {
            result.automatic = automatic(defined, in: [])
            return result
        }
        result.documents = texts.map { body(of: SourceParser.nodes(in: $0)) }
        result.automatic = automatic(defined, in: result.documents)
        result.repeated = repeated(in: result.documents, ownNames: result.ownNames, automatic: result.automatic)
        return result
    }

    /// What a document says, without its preamble.
    private static func body(of nodes: [SourceNode]) -> [SourceNode] {
        for node in nodes {
            if case .environment("document", _, let body) = node.kind { return body }
        }
        return nodes
    }

    // MARK: - What the project defines

    nonisolated struct Definition: Sendable {
        var name: String
        var isEnvironment: Bool
        /// Whether each argument is optional.
        var arguments: [Bool]
    }

    private static let definitionPattern = try! NSRegularExpression(
        pattern: #"\\(newcommand|providecommand|DeclareRobustCommand|DeclareMathOperator|(?:New|Provide|Declare)DocumentCommand|newenvironment|(?:New|Provide|Declare)DocumentEnvironment|newtheorem|declaretheorem|newtcolorbox)\*?(?![A-Za-z])\s*"#
    )

    /// The commands and environments `text` defines, with their arguments.
    static func definitions(in text: String) -> [Definition] {
        let string = text as NSString
        var results: [Definition] = []
        for match in definitionPattern.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            guard !DefinitionFinder.isInComment(match.range.location, in: string) else { continue }
            let kind = string.substring(with: match.range(at: 1))
            var at = NSMaxRange(match.range)
            func group(_ open: unichar, _ close: unichar) -> String? {
                var i = at
                while i < string.length, Char.isWhitespace(string.character(at: i)) { i += 1 }
                guard i < string.length, string.character(at: i) == open else { return nil }
                var depth = 0
                let start = i + 1
                while i < string.length, i - start < 2_000 {
                    let c = string.character(at: i)
                    if c == Char.backslash { i += 2; continue }
                    if c == open { depth += 1 }
                    if c == close {
                        depth -= 1
                        if depth == 0 {
                            at = i + 1
                            return string.substring(with: NSRange(location: start, length: i - start))
                        }
                    }
                    i += 1
                }
                return nil
            }
            func braces() -> String? { group(Char.openBrace, Char.closeBrace) }
            func brackets() -> String? { group(Char.openBracket, Char.closeBracket) }
            let isTheorem = kind == "newtheorem" || kind == "declaretheorem"
            if kind == "declaretheorem" || kind == "newtcolorbox" { _ = brackets() }
            var name = braces()
            if name == nil, at < string.length, string.character(at: at) == Char.backslash {
                // \newcommand\name…
                var end = at + 1
                while end < string.length, Char.isCommandLetter(string.character(at: end)) { end += 1 }
                name = string.substring(with: NSRange(location: at, length: end - at))
                at = end
            }
            guard var name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { continue }
            let isEnvironment = !name.hasPrefix("\\")
            if !isEnvironment { name.removeFirst() }
            guard !name.isEmpty, !name.contains("@"), name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "*" || $0 == "-" }),
                  isEnvironment == (isTheorem || kind == "newtcolorbox" || kind.hasSuffix("nvironment")) else { continue }
            var arguments: [Bool] = []
            if isTheorem {
                arguments = [true]
            } else if kind.contains("Document") {
                arguments = signature(braces() ?? "")
            } else if kind != "DeclareMathOperator" {
                let count = min(brackets().flatMap { Int($0.trimmingCharacters(in: .whitespaces)) } ?? 0, 9)
                let hasDefault = count > 0 && brackets() != nil
                arguments = (0..<max(count, 0)).map { $0 == 0 && hasDefault }
            }
            results.removeAll { $0.name == name && $0.isEnvironment == isEnvironment }
            results.append(Definition(name: name, isEnvironment: isEnvironment, arguments: arguments))
        }
        return results
    }

    /// `O{} m` as written for `\NewDocumentCommand`. Anything unusual ends it.
    private static func signature(_ specification: String) -> [Bool] {
        var result: [Bool] = []
        var depth = 0
        for character in specification {
            if character == "{" { depth += 1 } else if character == "}" { depth -= 1 } else if depth == 0 {
                switch character {
                case "m": result.append(false)
                case "o", "O": result.append(true)
                case "s", "b", "+", " ", "!": continue
                default: return result
                }
            }
        }
        return result
    }

    /// Every environment in `documents`, with what follows it.
    private static func forEachList(in documents: [[SourceNode]], _ body: ([SourceNode], Int) -> Void) {
        func visit(_ nodes: [SourceNode], _ document: Int) {
            body(nodes, document)
            for node in nodes {
                if case .environment(let name, _, let inner) = node.kind, !SnippetNames.opaqueEnvironments.contains(name),
                   !SourceParser.mathEnvironments.contains(name) {
                    visit(inner, document)
                }
            }
        }
        for (index, document) in documents.enumerated() { visit(document, index) }
    }

    /// A snippet for each environment and each command with arguments the project defines,
    /// written the way the document writes them: with the optional title if it's usually
    /// there, and with the proof if one usually follows.
    private static func automatic(_ definitions: [Definition], in documents: [[SourceNode]]) -> [PersonalSnippet] {
        struct Use { var count = 0, titled = 0; var followers: [String: Int] = [:] }
        var uses: [String: Use] = [:]
        forEachList(in: documents) { nodes, _ in
            let significant = nodes.filter { !$0.isSpace && !$0.isComment }
            for (index, node) in significant.enumerated() {
                guard case .environment(let name, let arguments, _) = node.kind else { continue }
                uses[name, default: Use()].count += 1
                if arguments.first?.isOptional == true { uses[name]?.titled += 1 }
                if index + 1 < significant.count, let next = significant[index + 1].environmentName {
                    uses[name]?.followers[next, default: 0] += 1
                }
            }
        }
        var seen: Set<String> = []
        let own = definitions.reversed().filter { seen.insert("\($0.isEnvironment)\($0.name)").inserted }.reversed()
        let ownEnvironments = Dictionary(own.filter(\.isEnvironment).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })

        func add(_ definition: Definition, to template: inout SnippetTemplate) {
            template.append("\\begin{\(definition.name)}")
            let use = uses[definition.name] ?? Use()
            for (index, isOptional) in definition.arguments.enumerated() {
                if isOptional {
                    guard use.count > 0, use.titled * 2 >= use.count else { continue }
                    template.append("[")
                    template.append(SnippetBlank(name: String(localized: "title"), isOptional: true))
                    template.append("]")
                } else {
                    template.append("{")
                    template.append(SnippetBlank(name: definition.arguments.count > 1 ? String(localized: "argument \(index + 1)") : String(localized: "argument")))
                    template.append("}")
                }
            }
            template.append("\n\t")
            template.append(SnippetBlank(name: SnippetNames.content))
            template.append("\n\\end{\(definition.name)}")
        }

        var results: [PersonalSnippet] = []
        for definition in own {
            var template = SnippetTemplate()
            var name = SnippetNamer.words(definition.name)
            if definition.isEnvironment {
                add(definition, to: &template)
                if let use = uses[definition.name], let (next, count) = use.followers.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }),
                   count >= 2, count * 10 >= use.count * 6, next != definition.name, next == "proof" || ownEnvironments[next] != nil {
                    template.append("\n\n")
                    add(ownEnvironments[next] ?? Definition(name: next, isEnvironment: true, arguments: [true]), to: &template)
                    name = [name, SnippetNamer.words(next)].formatted(.list(type: .and))
                }
            } else {
                guard definition.arguments.contains(false) else { continue }
                template.append("\\" + definition.name)
                let required = definition.arguments.filter { !$0 }.count
                for index in 0..<required {
                    template.append("{")
                    template.append(SnippetBlank(name: required > 1 ? String(localized: "argument \(index + 1)") : String(localized: "argument")))
                    template.append("}")
                }
                name = "\\" + definition.name
            }
            let trigger = SnippetNamer.cleaned(definition.name)
            guard !trigger.isEmpty else { continue }
            results.append(PersonalSnippet(id: stableID(definition), name: name, trigger: trigger, template: template, count: uses[definition.name]?.count))
        }
        return results
    }

    /// The same each time the project is read, so lists keep their selection.
    private static func stableID(_ definition: Definition) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        for (index, byte) in "\(definition.isEnvironment ? "e" : "c")\(definition.name)".utf8.enumerated() {
            bytes[index % 16] = bytes[index % 16] &* 31 &+ byte
        }
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    // MARK: - What is typed again and again

    /// What makes two nodes the same structure. An environment's options count when they say
    /// what kind it is — a lettered list, a figure placed here — and so does how it starts.
    static func signature(_ node: SourceNode) -> String {
        signature(node, depth: 0)
    }

    private static func signature(_ node: SourceNode, depth: Int) -> String {
        guard case .environment(let name, let arguments, let body) = node.kind else {
            return SnippetGeneralizer.head(node)
        }
        let options = arguments.map { argument -> String in
            guard argument.isOptional else { return "{}" }
            let isPlacement = argument.inner.allSatisfy { "htbpH!".contains($0) }
            return isPlacement || argument.isKeyValue && LaTeXLanguage.listEnvironments.contains(name) ? argument.source : "[]"
        }.joined()
        var result = "{\(name)\(options)"
        if depth < 3, SnippetNames.wrapperEnvironments.contains(name),
           let inner = body.first(where: { node in
               if node.environmentName != nil { return true }
               return node.commandName.map { ["includegraphics", "caption"].contains($0) } ?? false
           }) {
            result += ">" + signature(inner, depth: depth + 1)
        }
        return result + "}"
    }

    private struct Instance {
        var nodes: [SourceNode]
        var document: Int
        /// Which list of nodes it's in: a list inside a problem is a structure of its own.
        var level = 0
        var range: NSRange {
            let start = nodes[0].range.location
            return NSRange(location: start, length: NSMaxRange(nodes[nodes.count - 1].range) - start)
        }
    }

    private struct Candidate {
        var key: String
        var instances: [Instance]
        var snippet: PersonalSnippet
        var savings: Int
    }

    private static func repeated(in documents: [[SourceNode]], ownNames: Set<String>, automatic: [PersonalSnippet]) -> [RepeatedStructure] {
        var groups: [String: [Instance]] = [:]
        var level = 0
        func record(_ nodes: [SourceNode], _ key: String, _ document: Int) {
            let instance = Instance(nodes: nodes, document: document, level: level)
            // `\medskip … \medskip \medskip` isn't three times the same.
            if let last = groups[key]?.last, last.document == document, NSIntersectionRange(last.range, instance.range).length > 0 { return }
            groups[key, default: []].append(instance)
        }
        forEachList(in: documents) { nodes, document in
            level += 1
            var run: [(index: Int, node: SourceNode)] = []
            func flush() {
                for start in run.indices where SnippetGeneralizer.startsLine(run[start].index, in: nodes) && SnippetGeneralizer.isBlock(run[start].node, at: run[start].index, in: nodes) {
                    guard run[start].node.commandName != "item", run[start].node.commandName != "label" else { continue }
                    for length in 1...6 where start + length <= run.count {
                        let part = run[start..<start + length]
                        // The spaces belong to it too.
                        let all = Array(nodes[part.first!.index...part.last!.index])
                        record(all, part.map { signature($0.node) }.joined(separator: " "), document)
                    }
                }
                run = []
            }
            for (index, node) in nodes.enumerated() where !node.isSpace && !node.isComment {
                switch node.kind {
                case .environment, .command: run.append((index, node))
                case .math, .group:
                    // A formula that starts a paragraph starts a sentence.
                    if run.isEmpty || nodes[run.last!.index..<index].contains(where: \.hasParagraphBreak) {
                        flush()
                        continue
                    }
                    run.append((index, node))
                default: flush()
                }
            }
            flush()
        }

        let covered = Set(automatic.map(\.template.shape))
        var candidates: [Candidate] = []
        for (key, instances) in groups where instances.count >= minimumCount {
            guard let candidate = candidate(key, instances, ownNames: ownNames, covered: covered) else { continue }
            candidates.append(candidate)
        }
        candidates += formulas(in: documents)
        candidates.sort { ($0.savings, $1.key) > ($1.savings, $0.key) }

        // Each place counts for one suggestion, the one that saves most.
        // By level; formulas are a level of their own in each document.
        func place(_ instance: Instance) -> Int { instance.level > 0 ? instance.level : -1 - instance.document }
        var used: [Int: [NSRange]] = [:]
        /// Figures and the like, whose drawing isn't another suggestion.
        var wrapped: [Int: [NSRange]] = [:]
        var results: [RepeatedStructure] = []
        for candidate in candidates where results.count < maximumSuggestions {
            let free = candidate.instances.filter { instance in
                !(used[place(instance)] ?? []).contains { NSIntersectionRange($0, instance.range).length > 0 }
                    && !(wrapped[instance.document] ?? []).contains { NSIntersectionRange($0, instance.range).length > 0 }
            }
            guard free.count * 2 > candidate.instances.count, free.count >= minimumCount else { continue }
            for instance in candidate.instances {
                used[place(instance), default: []].append(instance.range)
                for node in instance.nodes where node.environmentName.map(SnippetNames.wrapperEnvironments.contains) == true {
                    wrapped[instance.document, default: []].append(node.range)
                }
            }
            var snippet = candidate.snippet
            snippet.count = candidate.instances.count
            results.append(RepeatedStructure(
                id: candidate.key,
                snippet: snippet,
                count: candidate.instances.count,
                ranges: candidate.instances.filter { $0.document == 0 }.map(\.range)
            ))
        }
        return results
    }

    private static func candidate(_ key: String, _ instances: [Instance], ownNames: Set<String>, covered: Set<String>) -> Candidate? {
        let significant = instances[0].nodes.filter { !$0.isSpace && !$0.isComment }
        // Something other than room, and not ending or beginning with a stray formula.
        guard significant.contains(where: { node in
            if node.environmentName != nil { return true }
            return node.commandName.map { !SnippetNames.spacingCommands.contains($0) && $0 != "item" } ?? false
        }),
            // Each file is included once, and New File in Project does that.
            !significant.contains(where: { ["input", "include", "subfile"].contains($0.commandName) }) else { return nil }
        let template = SnippetGeneralizer.template(of: instances.map(\.nodes)).normalized()
        guard !covered.contains(template.shape) else { return nil }
        let blanks = template.blanks.count
        guard blanks <= 8 else { return nil }
        // An environment's own \begin and \end come with completion already.
        let free = significant.reduce(0) { total, node in
            guard let name = node.environmentName else { return total }
            return total + 13 + 2 * name.count
        }
        let fixed = template.fixedLength - free
        let isPair = significant.count(where: { $0.environmentName != nil }) > 1
        guard fixed + (isPair ? 14 : 0) >= 14, fixed >= 3 * blanks else { return nil }
        let name = SnippetNamer.name(of: significant)
        return Candidate(
            key: key,
            instances: instances,
            snippet: PersonalSnippet(name: name, trigger: "", template: template),
            savings: (template.fixedLength - 4 * blanks - 6) * (instances.count - 1)
        )
    }

    // MARK: - Formulas

    /// Phrases of math, such as `\equiv … \pmod{…}`: commands that come in the same order,
    /// with letters and numbers that may differ.
    private static func formulas(in documents: [[SourceNode]]) -> [Candidate] {
        struct Token { var key: String; var nodes: [SourceNode]; var isSlot: Bool }
        func tokens(_ body: [SourceNode]) -> [Token] {
            var result: [Token] = []
            for node in body where !node.isSpace && !node.isComment {
                // `\pmod 6` is `\pmod{6}`.
                if ["\\!", "\\,", "\\;", "\\:"].contains(node.source) { continue }
                if result.last?.key == "\\pmod" {
                    result[result.count - 1].key = "\\pmod{▢}"
                    result[result.count - 1].nodes.append(node)
                    continue
                }
                if node.commandName == "pmod", case .command(_, let arguments) = node.kind, arguments.count == 1 {
                    result.append(Token(key: "\\pmod{▢}", nodes: [node], isSlot: false))
                    continue
                }
                var isSlot = false
                if case .text = node.kind { isSlot = true }
                if node.source == "," || node.source == "_" { isSlot = true }
                if isSlot, result.last?.isSlot == true {
                    result[result.count - 1].nodes.append(node)
                } else if case .group = node.kind, result.last?.isSlot == true, result.last?.nodes.last?.source == "_" {
                    result[result.count - 1].nodes.append(node)
                } else {
                    result.append(Token(key: isSlot ? "▢" : node.source.filter { !$0.isWhitespace }, nodes: [node], isSlot: isSlot))
                }
            }
            return result
        }
        var groups: [String: [(Instance, [Token])]] = [:]
        func visitMath(_ body: [SourceNode], _ document: Int) {
            let list = tokens(body)
            for start in list.indices where !list[start].isSlot {
                for length in 2...9 where start + length <= list.count {
                    let part = Array(list[start..<start + length])
                    guard isBalanced(part.map(\.key)) else { continue }
                    let nodes = part.flatMap(\.nodes)
                    let instance = Instance(nodes: nodes, document: document)
                    let key = part.map(\.key).joined(separator: " ")
                    if let last = groups[key]?.last?.0, last.document == document, NSIntersectionRange(last.range, instance.range).length > 0 { continue }
                    groups[key, default: []].append((instance, part))
                }
            }
            for node in body {
                if case .environment(let name, _, let inner) = node.kind, name != "array" { visitMath(inner, document) }
            }
        }
        func visit(_ nodes: [SourceNode], _ document: Int) {
            for node in nodes {
                switch node.kind {
                case .math(_, let body, _): visitMath(body, document)
                case .environment(let name, _, let body):
                    if SourceParser.mathEnvironments.contains(name) { visitMath(body, document) } else if !SnippetNames.opaqueEnvironments.contains(name) { visit(body, document) }
                default: break
                }
            }
        }
        for (index, document) in documents.enumerated() { visit(document, index) }

        var results: [Candidate] = []
        for (key, entries) in groups where entries.count >= 6 {
            let first = entries[0].1
            var template = SnippetTemplate()
            var previousEnd: Int?
            for (index, token) in first.enumerated() {
                let location = token.nodes[0].range.location
                if let previousEnd, location > previousEnd { template.append(" ") }
                let end = NSMaxRange(token.nodes[token.nodes.count - 1].range)
                if token.key == "\\pmod{▢}" {
                    let moduli = entries.map { entry -> String in
                        let nodes = entry.1[index].nodes
                        if nodes.count > 1 { return nodes[1].source.trimmingCharacters(in: CharacterSet(charactersIn: "{}")) }
                        if case .command(_, let arguments) = nodes[0].kind { return arguments[0].inner }
                        return ""
                    }
                    template.append("\\pmod{")
                    if moduli.allSatisfy({ $0 == moduli[0] }) {
                        template.append(moduli[0])
                    } else {
                        template.append(SnippetBlank(name: String(localized: "number"), example: moduli[0]))
                    }
                    template.append("}")
                    previousEnd = end
                    continue
                }
                let source = token.nodes.map(\.source).joined()
                if entries.allSatisfy({ $0.1[index].nodes.map(\.source).joined() == source }) {
                    template.append(source)
                } else {
                    template.append(SnippetBlank(name: String(localized: "math"), example: source))
                }
                previousEnd = end
            }
            // A blank at the end is where the writer goes on anyway.
            if case .blank? = template.pieces.last { continue }
            let commands = first.count { !$0.isSlot && $0.key.hasPrefix("\\") }
            guard commands >= 2, template.fixedLength >= 12, template.blanks.count <= 3 else { continue }
            let instances = entries.map(\.0)
            results.append(Candidate(
                key: "$" + key,
                instances: instances,
                snippet: PersonalSnippet(name: SnippetNamer.mathName(of: SourceParser.nodes(in: "$" + template.text { _ in "…" } + "$").first.flatMap { node in
                    if case .math(_, let body, _) = node.kind { body } else { nil }
                } ?? []), trigger: "", template: template),
                savings: (template.fixedLength - template.blanks.count - 4) * (instances.count - 1)
            ))
        }
        return results
    }

    private static func isBalanced(_ tokens: [String]) -> Bool {
        var depth = 0
        for token in tokens {
            if ["(", "[", "\\{", "\\lvert", "\\langle", "\\left"].contains(token) { depth += 1 }
            if [")", "]", "\\}", "\\rvert", "\\rangle", "\\right"].contains(token) { depth -= 1 }
            if depth < 0 { return false }
        }
        guard depth == 0, let first = tokens.first, let last = tokens.last else { return false }
        return !["&", "^", "\\\\"].contains(first) && !["&", "^", "\\\\", "\\big", "\\bigl", "\\Big"].contains(last) && !tokens.contains("&") && !tokens.contains("\\\\")
    }
}
