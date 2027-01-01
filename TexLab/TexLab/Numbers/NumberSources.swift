//
//  NumberSources.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// Something in the source that has a number, or that changes the numbers after it.
nonisolated struct NumberToken: Codable, Sendable, Equatable {
    nonisolated enum Kind: String, Codable, Sendable {
        case heading, caption, theorem, equation, subequations, item, setting
    }

    var kind: Kind
    /// `section`, `figure`, the theorem's environment, or what a setting says.
    var name: String
    var level = 0
    var isNumbered = true
    var isInSubequations = false
    /// What `\tag` names an equation.
    var tag: String?
    var labels: [String] = []
    /// The heading or caption, as written.
    var title = ""
    /// Where it is in its file.
    var location = 0

    /// The same for what is numbered the same way: its text, its place and its labels don't
    /// change the numbers.
    var signature: String { "\(kind.rawValue)|\(name)|\(isNumbered)|\(tag ?? "")" }
}

// External TexLab specialist
/// The definitions that decide how a document counts.
nonisolated struct NumberDefinitions: Codable, Sendable, Equatable {
    nonisolated struct Theorem: Codable, Sendable, Equatable {
        /// The counter it shares with others, or its own.
        var counter: String
        var isNumbered = true
        /// What is printed before the number; empty when that isn't clear.
        var title: String
    }

    var theorems: [String: Theorem] = [:]
    /// The counter each counter starts again with, and is printed after: 2.1.
    var within: [String: String] = [:]
    /// Counters that start again without showing it, which a new heading can change.
    var hasHiddenResets = false
    var documentClass = ""

    private static let signatures: [String: String] = [
        "newtheorem": "momo", "declaretheorem": "om", "newenvironment": "moomm", "renewenvironment": "moomm",
        "NewDocumentEnvironment": "mmmm", "DeclareDocumentEnvironment": "mmmm", "newcounter": "mo",
        "numberwithin": "mm", "counterwithin": "mm", "@addtoreset": "mm", "documentclass": "om", "renewcommand": "moom",
    ]
    private static let pattern = try! NSRegularExpression(
        pattern: #"\\("# + signatures.keys.sorted { $0.count > $1.count }.joined(separator: "|") + #")(?![A-Za-z@])(\*?)"#
    )
    private static let stepPattern = try! NSRegularExpression(pattern: #"\\(?:ref)?stepcounter\s*\{([A-Za-z]+)\}"#)
    private static let beginPattern = try! NSRegularExpression(pattern: #"\\begin\s*\{([^{}]+)\}"#)
    private static let numberFormatPattern = try! NSRegularExpression(pattern: #"^\\the([A-Za-z]+)\s*\.\s*\\arabic\s*\{([A-Za-z]+)\}$"#)

    /// The definitions in a file as written, which is all that is read of it again.
    static func source(in text: String) -> String {
        let string = text as NSString
        var end = 0
        return pattern.matches(in: text, range: NSRange(location: 0, length: string.length)).compactMap { match -> String? in
            guard match.range.location >= end, !VisualBlockScanner.isCommentedOut(match.range.location, in: string) else { return nil }
            let name = string.substring(with: match.range(at: 1))
            guard let signature = signatures[name],
                  let (arguments, stop) = LayoutScanner.read(signature, from: NSMaxRange(match.range), in: string, end: string.length, overLines: true),
                  name != "renewcommand" || arguments[0]?.hasPrefix("\\the") == true else { return nil }
            end = stop
            return string.substring(with: NSRange(location: match.range.location, length: stop - match.range.location))
        }.joined(separator: "\n")
    }

    init(_ source: String) {
        let string = source as NSString
        var end = 0
        for match in Self.pattern.matches(in: source, range: NSRange(location: 0, length: string.length)) where match.range.location >= end {
            let name = string.substring(with: match.range(at: 1))
            let isStarred = match.range(at: 2).length > 0
            guard let signature = Self.signatures[name],
                  let (values, stop) = LayoutScanner.read(signature, from: NSMaxRange(match.range), in: string, end: string.length, overLines: true) else { continue }
            end = stop
            func argument(_ index: Int) -> String { (values[index] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
            switch name {
            case "documentclass":
                documentClass = argument(1)
                if ["report", "book", "scrreprt", "scrbook", "memoir"].contains(documentClass) { within["equation"] = "chapter" }
            case "newtheorem":
                theorems[argument(0)] = Theorem(counter: values[1] == nil ? argument(0) : argument(1), isNumbered: !isStarred, title: OutlineParser.cleanTitle(argument(2)))
                if values[3] != nil { within[argument(0)] = argument(3) }
            case "declaretheorem":
                declare(argument(1), options: argument(0))
            case "newcounter":
                if values[1] != nil { hasHiddenResets = true }
            case "numberwithin", "counterwithin":
                if isStarred { hasHiddenResets = true } else { within[argument(0)] = argument(1) }
            case "@addtoreset":
                hasHiddenResets = true
            case "renewcommand":
                let counter = String(argument(0).dropFirst(4))
                let body = argument(3)
                let whole = NSRange(location: 0, length: (body as NSString).length)
                if let format = Self.numberFormatPattern.firstMatch(in: body, range: whole), (body as NSString).substring(with: format.range(at: 2)) == counter {
                    within[counter] = (body as NSString).substring(with: format.range(at: 1))
                }
            default:
                defineEnvironment(argument(0), body: argument(name.hasSuffix("DocumentEnvironment") ? 2 : 3))
            }
        }
    }

    private mutating func declare(_ names: String, options: String) {
        var values: [String: String] = [:]
        for option in options.split(separator: ",") {
            let parts = option.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " {}\n\t")) }
            if parts.count == 2 { values[parts[0]] = parts[1] }
        }
        for name in names.split(separator: ",").map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) {
            let shared = values["sibling"] ?? values["numberlike"] ?? values["sharenumber"] ?? values["sharecounter"]
            theorems[name] = Theorem(counter: shared ?? name, isNumbered: values["numbered"] != "no", title: values["name"] ?? values["title"] ?? name.prefix(1).uppercased() + name.dropFirst())
            if let parent = values["numberwithin"] ?? values["within"] ?? values["parent"] { within[name] = parent }
        }
    }

    /// An environment of the document's own is numbered if it steps a counter, or starts an
    /// environment that is.
    private mutating func defineEnvironment(_ name: String, body: String) {
        let string = body as NSString
        let whole = NSRange(location: 0, length: string.length)
        if let step = Self.stepPattern.firstMatch(in: body, range: whole) {
            let counter = string.substring(with: step.range(at: 1))
            var title = ""
            let printed = string.range(of: "\\the\(counter)")
            if printed.location != NSNotFound {
                let before = string.substring(to: printed.location).replacingOccurrences(of: "~", with: " ").replacingOccurrences(of: "\\ ", with: " ")
                title = before.split { !$0.isLetter && $0 != "\\" }.last.map(String.init) ?? ""
            }
            theorems[name] = Theorem(counter: counter, title: title.contains("\\") ? "" : title)
        } else if let inner = Self.beginPattern.matches(in: body, range: whole).compactMap({ theorems[string.substring(with: $0.range(at: 1))] }).first {
            theorems[name] = inner
        } else {
            theorems[name] = nil
        }
    }
}

// External TexLab specialist
/// What the numbers need from one file.
nonisolated struct NumberSource: Sendable {
    nonisolated struct Scan: Sendable {
        var tokens: [NumberToken] = []
        /// Every label in the file.
        var labels: Set<String> = []
        var citations: [(location: Int, key: String)] = []
    }

    let text: String
    let definitions: String
    /// The files it reads, and where.
    let inclusions: [(location: Int, url: URL)]
    /// Tells two versions of the text apart, also from one launch to the next.
    let fingerprint: UInt64
    private(set) var scan = Scan()
    private var scannedWith: NumberDefinitions?

    init(_ text: String, file: URL, folder: URL) {
        self.text = text
        definitions = NumberDefinitions.source(in: text)
        inclusions = DocumentStructure.inclusions(in: text, of: file, mainFolder: folder)
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3 }
        fingerprint = hash
    }

    mutating func prepare(_ definitions: NumberDefinitions) {
        guard scannedWith != definitions else { return }
        scannedWith = definitions
        scan = Self.scan(text, definitions: definitions)
    }

    // MARK: - Scanning

    static let levels: [String: Int] = ["part": 0, "chapter": 1, "section": 2, "subsection": 3, "subsubsection": 4, "paragraph": 5, "subparagraph": 6]
    /// Equations with one number, and those with a number for each line.
    private static let singleEquations: Set<String> = ["equation", "multline"]
    private static let lineEquations: Set<String> = ["align", "flalign", "alignat", "gather", "eqnarray"]
    private static let floats: [String: String] = [
        "figure": "figure", "table": "table", "wrapfigure": "figure", "wraptable": "table", "sidewaysfigure": "figure", "sidewaystable": "table",
        "SCfigure": "figure", "SCtable": "table", "longtable": "table", "marginfigure": "figure", "margintable": "table",
        "subfigure": "subfigure", "subtable": "subtable",
    ]
    private static let enumerations: Set<String> = ["enumerate", "compactenum", "asparaenum", "inparaenum"]

    private static let pattern = try! NSRegularExpression(pattern: #"\\\\|\\(begin|end)\s*\{([^{}\n]+)\}|\\(label|tag|notag|nonumber|item|caption|captionof|appendix|setcounter|addtocounter|stepcounter|refstepcounter|part|chapter|section|subsection|subsubsection|paragraph|subparagraph|numberwithin|counterwithin|mainmatter|backmatter|frontmatter|end|[A-Za-z]*cite[a-z]*|bibitem)(?![A-Za-z@])(\*?)"#)
    private static let skippedPattern = try! NSRegularExpression(pattern: #"\\iffalse(?![A-Za-z])[\s\S]*?\\fi(?![A-Za-z])"#)

    private static func scan(_ text: String, definitions: NumberDefinitions) -> Scan {
        let string = text as NSString
        var result = Scan()
        let start = VisualScanner.bodyStart(in: string)
        let ending = string.range(of: "\\end{document}", range: NSRange(location: start, length: string.length - start))
        let body = NSRange(location: start, length: (ending.location == NSNotFound ? string.length : ending.location) - start)
        let excluded = Exclusions(
            LaTeXTokenizer.scan(string, range: body).tokens.filter { $0.kind == .comment || $0.kind == .verbatim }.map(\.range)
                + skippedPattern.matches(in: text, range: body).map(\.range)
        )

        /// The environments around, each with what a label in the one outside it names.
        var open: [(name: String, outer: Int?)] = []
        var current: Int?
        func append(_ token: NumberToken) {
            result.tokens.append(token)
            current = result.tokens.count - 1
        }
        /// The name of the equation whose own lines are being read.
        var equation: String? {
            guard let name = open.last?.name else { return nil }
            let base = name.hasSuffix("*") ? String(name.dropLast()) : name
            return singleEquations.contains(base) || lineEquations.contains(base) ? base : nil
        }
        func read(_ signature: String, _ match: NSTextCheckingResult) -> [String?]? {
            LayoutScanner.read(signature, from: NSMaxRange(match.range), in: string, end: NSMaxRange(body), overLines: true)?.values
        }

        for match in pattern.matches(in: text, range: body) where !excluded.overlaps(match.range) {
            let location = match.range.location
            if match.range(at: 1).location != NSNotFound {
                let name = string.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                guard match.range(at: 1).length == 5 else {
                    if let index = open.lastIndex(where: { $0.name == name }) {
                        current = open[index].outer
                        open.removeSubrange(index...)
                    }
                    continue
                }
                open.append((name, current))
                let base = name.hasSuffix("*") ? String(name.dropLast()) : name
                if equation != nil {
                    append(NumberToken(kind: .equation, name: "equation", isNumbered: base == name, isInSubequations: open.contains { $0.name == "subequations" }, location: location))
                } else if name == "subequations" {
                    append(NumberToken(kind: .subequations, name: name, location: location))
                } else if ["dmath", "empheq", "numcases", "subnumcases", "IEEEeqnarray", "dgroup"].contains(name) {
                    // Numbered in a way that isn't followed here.
                    append(NumberToken(kind: .setting, name: "equation=?", location: location))
                } else if let theorem = definitions.theorems[name], theorem.isNumbered {
                    append(NumberToken(kind: .theorem, name: name, location: location))
                }
                continue
            }
            guard match.range(at: 3).location != NSNotFound else {
                // \\ starts a line with a number of its own.
                if let equation, lineEquations.contains(equation) {
                    append(NumberToken(kind: .equation, name: "equation", isNumbered: open.last?.name == equation, isInSubequations: open.contains { $0.name == "subequations" }, location: location))
                }
                continue
            }
            let command = string.substring(with: match.range(at: 3))
            let isStarred = match.range(at: 4).length > 0
            switch command {
            case "label":
                guard let key = read("m", match)?[0]?.trimmingCharacters(in: .whitespacesAndNewlines) else { continue }
                result.labels.insert(key)
                if let current { result.tokens[current].labels.append(key) }
            case "tag":
                if equation != nil || open.contains(where: { $0.name.hasPrefix("equation") }), let current, let tag = read("m", match)?[0] {
                    result.tokens[current].tag = isStarred ? tag : "(\(tag))"
                }
            case "notag", "nonumber":
                if let current, result.tokens[current].kind == .equation { result.tokens[current].isNumbered = false }
            case "item":
                if let name = open.last?.name, enumerations.contains(name), read("o", match)?[0] == nil {
                    append(NumberToken(kind: .item, name: "item", location: location))
                }
            case "caption", "captionof":
                guard !isStarred, let values = read(command == "caption" ? "om" : "mom", match) else { continue }
                let float = command == "captionof" ? values[0] ?? "" : open.reversed().lazy.compactMap { entry in
                    floats[entry.name.hasSuffix("*") ? String(entry.name.dropLast()) : entry.name]
                }.first ?? "figure"
                append(NumberToken(kind: .caption, name: float, title: (command == "caption" ? values[0] : values[1]) ?? values.last.flatMap { $0 } ?? "", location: location))
            case "appendix", "mainmatter", "backmatter", "frontmatter", "numberwithin", "counterwithin", "stepcounter", "refstepcounter", "setcounter", "addtocounter":
                var name = command
                if command.hasSuffix("counter") || command.hasSuffix("within") {
                    guard let values = read(command.hasPrefix("step") || command.hasPrefix("refstep") ? "m" : "mm", match) else { continue }
                    if values[0] == "page" { continue }
                    name = command + "=" + values.compactMap { $0 }.joined(separator: "=")
                }
                result.tokens.append(NumberToken(kind: .setting, name: name, location: location))
            case "bibitem":
                if let key = read("om", match)?[1] { result.citations.append((location, "item:" + key)) }
            case _ where command.contains("cite"):
                if let values = read("oom", match) ?? read("om", match), let keys = values.last ?? nil {
                    result.citations += keys.split(separator: ",").map { (location, $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                }
            default:
                guard let level = levels[command], let title = read("om", match)?[1] else { continue }
                append(NumberToken(kind: .heading, name: command, level: level, isNumbered: !isStarred, title: title, location: location))
            }
        }
        // Lines without a number don't count.
        result.tokens.removeAll { $0.kind == .equation && !$0.isNumbered && $0.tag == nil }
        return result
    }
}

// External TexLab specialist
/// The files of a document, in the order TeX reads them.
nonisolated struct NumberSources: Sendable {
    nonisolated struct Placed: Sendable {
        var path: String
        var token: NumberToken
    }

    /// What is saved beside the numbers, to know later which source they came from.
    nonisolated struct Record: Codable, Sendable {
        var auxDate: Date
        var tokens: [NumberToken]
        var citations: [String]
        var definitions: NumberDefinitions
        var preamble: String
        var fingerprint: UInt64
    }

    let main: URL
    var files: [String: NumberSource]
    /// The project's packages and class, and what they say of references.
    var packages: [String]
    var bibliographies: [URL]

    private(set) var placed: [Placed] = []
    private(set) var citations: [String] = []
    private(set) var labels: Set<String> = []
    private(set) var definitions = NumberDefinitions("")
    /// Changes with any change to the text.
    private(set) var fingerprint: UInt64 = 0

    /// Reads the document from `openTexts`, by canonical path, and the disk.
    static func load(main: URL, openTexts: [String: String], packages: [URL], bibliographies: [URL]) -> NumberSources {
        let folder = main.deletingLastPathComponent()
        var files: [String: NumberSource] = [:]
        func add(_ url: URL, depth: Int) {
            let path = SourceMap.canonicalPath(url)
            guard files[path] == nil, files.count < 300, depth < 9, let text = openTexts[path] ?? ProjectIndex.contents(of: url) else { return }
            let source = NumberSource(text, file: url, folder: folder)
            files[path] = source
            for inclusion in source.inclusions { add(inclusion.url, depth: depth + 1) }
        }
        add(main, depth: 0)
        var sources = NumberSources(
            main: main, files: files,
            packages: packages.prefix(50).compactMap { openTexts[SourceMap.canonicalPath($0)] ?? ProjectIndex.contents(of: $0) },
            bibliographies: bibliographies
        )
        sources.arrange()
        return sources
    }

    /// The text of the preamble and the project's packages.
    var preamble: String {
        let text = files[SourceMap.canonicalPath(main)]?.text ?? ""
        let begin = (text as NSString).range(of: "\\begin{document}")
        return (packages + [begin.location == NSNotFound ? text : (text as NSString).substring(to: begin.location)]).joined(separator: "\n")
    }

    /// Takes in the text of a file as it is now. Returns whether it changed.
    mutating func update(_ path: String, text: String) -> Bool {
        guard let known = files[path], known.text != text else { return false }
        files[path] = NumberSource(text, file: URL(filePath: path), folder: main.deletingLastPathComponent())
        arrange()
        return true
    }

    /// Puts what the files have in reading order.
    private mutating func arrange() {
        definitions = NumberDefinitions((packages.map(NumberDefinitions.source) + files.sorted { $0.key < $1.key }.map(\.value.definitions)).joined(separator: "\n"))
        placed = []
        citations = []
        labels = []
        fingerprint = 0
        var visited: Set<String> = []
        func walk(_ path: String) {
            guard visited.insert(path).inserted, files[path] != nil else {
                if files[path] == nil { placed.append(Placed(path: path, token: NumberToken(kind: .setting, name: "missing=\(path)"))) }
                return
            }
            files[path]?.prepare(definitions)
            guard let file = files[path] else { return }
            fingerprint = (fingerprint ^ file.fingerprint) &* 0x0000_0100_0000_01B3
            labels.formUnion(file.scan.labels)
            var token = 0
            var citation = 0
            func take(before location: Int) {
                while token < file.scan.tokens.count, file.scan.tokens[token].location < location {
                    placed.append(Placed(path: path, token: file.scan.tokens[token]))
                    token += 1
                }
                while citation < file.scan.citations.count, file.scan.citations[citation].location < location {
                    citations.append(file.scan.citations[citation].key)
                    citation += 1
                }
            }
            for inclusion in file.inclusions {
                take(before: inclusion.location)
                walk(SourceMap.canonicalPath(inclusion.url))
            }
            take(before: .max)
        }
        walk(SourceMap.canonicalPath(main))
        var seen: Set<String> = []
        citations = citations.filter { seen.insert($0).inserted }
    }

    func record(auxDate: Date) -> Record {
        Record(auxDate: auxDate, tokens: placed.map(\.token), citations: citations, definitions: definitions, preamble: preamble, fingerprint: fingerprint)
    }
}
