//
//  ReferencePreview.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// A `\ref`, `\cite` or similar command in the source, with the keys it names.
nonisolated struct ReferenceUse: Sendable, Equatable {
    nonisolated struct Key: Sendable, Equatable {
        var name: String
        var range: NSRange
    }

    /// The whole command, with its arguments.
    var range: NSRange
    var isCitation: Bool
    var keys: [Key]

    /// Only the key at `location`, or all of them when it isn't on one.
    func narrowed(to location: Int) -> ReferenceUse {
        guard let key = keys.first(where: { location >= $0.range.location && location < NSMaxRange($0.range) }) else { return self }
        var copy = self
        copy.range = key.range
        copy.keys = [key]
        return copy
    }

    /// References Jump to Definition doesn't know, which name a label all the same.
    private static let moreReferences: Set<String> = ["Autoref", "Vref", "subref", "labelcref", "namecref", "nameCref", "vpageref"]
    private static let lists: Set<String> = ["cref", "Cref", "labelcref", "vref", "Vref"]
    private static let pattern = try! NSRegularExpression(
        pattern: #"\\("# + LaTeXLanguage.labelReferenceCommands.union(LaTeXLanguage.citationCommands).union(moreReferences)
            .sorted { $0.count > $1.count }.joined(separator: "|") + #")\*?\s*(?:\[[^\[\]]*\]\s*){0,2}\{([^{}]*)\}"#
    )

    /// The reference whose command the character at `location` is part of, outside comments.
    static func at(_ location: Int, in text: NSString) -> ReferenceUse? {
        guard location >= 0, location < text.length else { return nil }
        // Far enough back for a long list of citations.
        let start = max(location - 1_500, 0)
        let window = NSRange(location: start, length: min(location + 1_500, text.length) - start)
        guard let match = pattern.matches(in: text as String, range: window).first(where: { NSLocationInRange(location, $0.range) }),
              !DefinitionFinder.isInComment(match.range.location, in: text) else { return nil }
        var backslashes = 0
        while backslashes < match.range.location, text.character(at: match.range.location - 1 - backslashes) == Char.backslash { backslashes += 1 }
        guard backslashes % 2 == 0 else { return nil }

        let command = text.substring(with: match.range(at: 1))
        let isCitation = LaTeXLanguage.citationCommands.contains(command)
        let argument = match.range(at: 2)
        var keys: [Key] = []
        var index = argument.location
        func add(_ range: NSRange) {
            var range = range
            while range.length > 0, Char.isWhitespace(text.character(at: range.location)) { range.location += 1; range.length -= 1 }
            while range.length > 0, Char.isWhitespace(text.character(at: NSMaxRange(range) - 1)) { range.length -= 1 }
            guard range.length > 0 else { return }
            let name = text.substring(with: range)
            // #1 in a definition isn't a key, and \nocite{*} names them all.
            if !name.contains("#"), !name.contains("\\"), !name.contains("%"), name != "*" { keys.append(Key(name: name, range: range)) }
        }
        if isCitation || lists.contains(command) {
            while index <= NSMaxRange(argument) {
                let comma = text.range(of: ",", range: NSRange(location: index, length: NSMaxRange(argument) - index))
                let stop = comma.location == NSNotFound ? NSMaxRange(argument) : comma.location
                add(NSRange(location: index, length: stop - index))
                index = stop + 1
            }
        } else {
            // A label's own name can have a comma in it.
            add(argument)
        }
        return keys.isEmpty ? nil : ReferenceUse(range: match.range, isCitation: isCitation, keys: keys)
    }
}

// External TexLab specialist
/// What a reference points to, gathered from the source: shown when the pointer rests on it.
nonisolated struct ReferencePreview: Sendable, Equatable {
    nonisolated enum Kind: Sendable, Equatable {
        case equation, theorem, figure, table, listing, item, section, other, citation, missing

        var systemImage: String {
            switch self {
            case .equation: "function"
            case .theorem: "checkmark.seal"
            case .figure: "photo"
            case .table: "tablecells"
            case .listing: "curlybraces"
            case .item: "list.number"
            case .section: "number"
            case .other: "tag"
            case .citation: "quote.opening"
            case .missing: "questionmark.circle"
            }
        }
    }

    /// Where a click goes.
    nonisolated struct Place: Sendable, Equatable {
        /// The file, or nil for the one shown.
        var file: URL?
        /// 1-based.
        var line: Int
        /// The key where it's defined.
        var range: NSRange
    }

    var key: String
    var kind: Kind
    /// What it is, such as Theorem; or, for something missing, what is.
    var heading: String
    /// Its own name, such as a theorem's title or a section's heading.
    var title: String?
    /// The formulas of an equation, a theorem's text, a caption, or the lines around a label.
    var body: [ReferencePiece] = []
    /// The path of the picture a figure shows.
    var picture: String?
    /// The drawing, table or whole float to typeset.
    var drawing: MathRegion?
    /// Something to know about the key, such as another definition of it.
    var note: String?
    var place: Place?

    /// Everything to typeset.
    var regions: [MathRegion] {
        body.compactMap { if case .math(let region) = $0 { region } else { nil } } + [drawing].compactMap { $0 }
    }
}

// MARK: - Reading files

// External TexLab specialist
/// A file as the previews need it, read once: what is in it isn't worked out until asked for.
nonisolated final class ReferenceSource: @unchecked Sendable {
    let string: NSString
    private let lock = NSRecursiveLock()

    nonisolated struct Label: Sendable {
        var key: String
        /// Where it is: inside what it labels.
        var location: Int
        var keyRange: NSRange
    }

    nonisolated struct Environment: Sendable {
        var name: String
        /// Its `\begin{…}`.
        var opening: NSRange
        /// Where its `\end` starts, or the end of the text.
        var contentEnd: Int
        var content: NSRange { NSRange(location: NSMaxRange(opening), length: max(contentEnd - NSMaxRange(opening), 0)) }
    }

    init(_ text: String) {
        string = NSString(string: text)
    }

    private func once<Value>(_ stored: ReferenceWritableKeyPath<ReferenceSource, Value?>, _ make: () -> Value) -> Value {
        lock.withLock {
            if let value = self[keyPath: stored] { return value }
            let value = make()
            self[keyPath: stored] = value
            return value
        }
    }

    private var storedExclusions: Exclusions?
    /// Comments and verbatim text.
    var excluded: Exclusions {
        once(\.storedExclusions) {
            let scan = LaTeXTokenizer.scan(string, range: body)
            return Exclusions(scan.tokens.filter { $0.kind == .comment || $0.kind == .verbatim }.map(\.range))
        }
    }

    private var storedRegions: [MathRegion]?
    /// The formulas, drawings, tables and floats, as the editor finds them, so both use the
    /// same typeset version.
    var regions: [MathRegion] {
        once(\.storedRegions) { MathScanner.scan(string as String).sorted { $0.range.location < $1.range.location } }
    }

    private var storedBibliography: BibliographyFile?
    var bibliography: BibliographyFile {
        once(\.storedBibliography) { BibliographyFile.parse(string as String) }
    }

    /// From `\begin{document}`, where there is one.
    var body: NSRange {
        let begin = string.range(of: "\\begin{document}")
        let start = begin.location == NSNotFound ? 0 : NSMaxRange(begin)
        return NSRange(location: start, length: string.length - start)
    }

    private var storedEnvironments: [(name: String, isBegin: Bool, range: NSRange)]?
    private static let environmentPattern = try! NSRegularExpression(pattern: #"\\(begin|end)\s*\{([^{}\n]*)\}"#)
    var environmentMarks: [(name: String, isBegin: Bool, range: NSRange)] {
        let excluded = excluded
        return once(\.storedEnvironments) {
            Self.environmentPattern.matches(in: string as String, range: body).filter { !excluded.overlaps($0.range) }.map {
                (string.substring(with: $0.range(at: 2)).trimmingCharacters(in: .whitespaces), $0.range(at: 1).length == 5, $0.range)
            }
        }
    }

    private static let labelPattern = try! NSRegularExpression(pattern: #"\\label\s*(?:\[[^\[\]]*\]\s*)?\{([^{}]+)\}"#)
    /// Labels given as an option, by listings, thmtools and beamer: `\begin{lstlisting}[label=…]`.
    private static let labelOptionPattern = try! NSRegularExpression(
        pattern: #"\\begin\s*\{[^{}\n]+\}\s*(?:\{[^{}]*\}\s*)*\[(?:[^\]{}]|\{[^{}]*\})*?\blabel\s*=\s*(?:\{([^{}]+)\}|([^,\]{}\s]+))"#
    )

    /// Where `\label{key}` is, outside comments and verbatim text.
    func labels(for key: String) -> [Label] {
        guard string.range(of: key).location != NSNotFound else { return [] }
        let text = string as String
        var found: [Label] = []
        for match in Self.labelPattern.matches(in: text, range: body) where !excluded.overlaps(match.range) {
            guard string.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines) == key else { continue }
            found.append(Label(key: key, location: match.range.location, keyRange: match.range(at: 1)))
        }
        for match in Self.labelOptionPattern.matches(in: text, range: body) where !excluded.overlaps(NSRange(location: match.range.location, length: 6)) {
            let range = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
            guard string.substring(with: range) == key else { continue }
            found.append(Label(key: key, location: range.location, keyRange: range))
        }
        return found.sorted { $0.location < $1.location }
    }

    /// The environments open at `location`, innermost first.
    func environments(at location: Int) -> [Environment] {
        let marks = environmentMarks
        var open: [(name: String, range: NSRange)] = []
        var next = marks.count
        for (index, mark) in marks.enumerated() {
            guard mark.range.location < location else {
                next = index
                break
            }
            if mark.isBegin {
                open.append((mark.name, mark.range))
            } else if let index = open.lastIndex(where: { $0.name == mark.name }) {
                open.removeSubrange(index...)
            }
        }
        return open.reversed().map { environment in
            var depth = 0
            for mark in marks[next...] where mark.name == environment.name {
                if mark.isBegin {
                    depth += 1
                } else if depth == 0 {
                    return Environment(name: environment.name, opening: environment.range, contentEnd: mark.range.location)
                } else {
                    depth -= 1
                }
            }
            return Environment(name: environment.name, opening: environment.range, contentEnd: string.length)
        }
    }

    func line(at location: Int) -> Int {
        LineIndex.lineBreaks(in: string, range: NSRange(location: 0, length: min(location, string.length))).count + 1
    }
}

// External TexLab specialist
/// Keeps the files read for previews until they change.
nonisolated final class ReferenceSourceCache: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: (text: String?, date: Date?, source: ReferenceSource)] = [:]

    func source(text: String, name: String) -> ReferenceSource {
        lock.withLock {
            if let entry = entries[name], entry.text == text { return entry.source }
            let source = ReferenceSource(text)
            keep((text, nil, source), as: name)
            return source
        }
    }

    func source(at url: URL) -> ReferenceSource? {
        let name = SourceMap.canonicalPath(url)
        let date = (try? URL(filePath: name).resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let entry = lock.withLock({ entries[name] }), entry.text == nil, entry.date == date { return entry.source }
        guard let text = ProjectIndex.contents(of: url) else { return nil }
        let source = ReferenceSource(text)
        lock.withLock { keep((nil, date, source), as: name) }
        return source
    }

    private func keep(_ entry: (String?, Date?, ReferenceSource), as name: String) {
        if entries.count >= 80 { entries.removeAll() }
        entries[name] = entry
    }
}

// MARK: - Gathering

// External TexLab specialist
/// Finds what references point to and what to show of it, from the text of the project's
/// files: as open in the window, or as saved. It touches no view, and reads files, so it's
/// used off the main thread.
nonisolated struct ReferencePreviewBuilder: Sendable {
    /// The shown file and its text.
    var file: URL?
    var text: String
    /// The text of the files open in the window, by canonical path.
    var openTexts: [String: String] = [:]
    /// Nil before the project is known, or for a document that hasn't been saved.
    var project: ProjectSnapshot?
    var cache = ReferenceSourceCache()

    /// What each key of `use` points to. A key nothing defines says so, once the whole project
    /// is known; before, it's left out.
    func previews(for use: ReferenceUse) -> [ReferencePreview] {
        use.keys.compactMap { use.isCitation ? citation($0.name) : label($0.name) }
    }

    // MARK: Files

    private typealias File = (url: URL?, source: ReferenceSource)

    private var shown: File {
        (nil, cache.source(text: text, name: file.map(SourceMap.canonicalPath) ?? "untitled"))
    }

    private func isShown(_ url: URL) -> Bool {
        file.map { SourceMap.canonicalPath($0) == SourceMap.canonicalPath(url) } ?? false
    }

    private func read(_ url: URL) -> File? {
        let path = SourceMap.canonicalPath(url)
        if let text = openTexts[path] { return (url, cache.source(text: text, name: path)) }
        return cache.source(at: url).map { (url, $0) }
    }

    /// The other LaTeX files of the document in reading order, and then those of its folder
    /// that aren't part of it.
    private var otherFiles: (parts: [URL], rest: [URL]) {
        guard let project else { return ([], []) }
        var seen: Set<String> = []
        func new(_ urls: [URL]) -> [URL] {
            urls.filter { !isShown($0) && seen.insert(SourceMap.canonicalPath($0)).inserted }
        }
        let parts = new(project.parts.filter { $0.kind != .bibliography }.map(\.url))
        return (parts, new(project.tree.files.filter { $0.kind == .latex }.prefix(200).map(\.url)))
    }

    private func place(_ range: NSRange, in file: File) -> ReferencePreview.Place {
        ReferencePreview.Place(file: file.url, line: file.source.line(at: range.location), range: range)
    }

    /// The path of `url` as the document would write it.
    func name(of url: URL) -> String {
        project.map { PathUtilities.relativePath(of: url, from: $0.folder) } ?? url.lastPathComponent
    }

    // MARK: Labels

    private func label(_ key: String) -> ReferencePreview? {
        var found: [(file: File, label: ReferenceSource.Label)] = []
        func look(in file: File) {
            found += file.source.labels(for: key).map { (file, $0) }
        }
        look(in: shown)
        let others = otherFiles
        others.parts.compactMap(read).forEach(look)
        // A file the document doesn't use matters only when nothing else has the label.
        if found.isEmpty { others.rest.compactMap(read).forEach(look) }
        guard let (file, label) = found.first else {
            guard project != nil || self.file == nil else { return nil }
            return ReferencePreview(key: key, kind: .missing, heading: String(localized: "Label not found"),
                                    body: [.text(String(localized: "Nothing in this project has \\label{\(key)}."), [])])
        }
        var preview = describe(label, in: file)
        preview.place = place(label.keyRange, in: file)
        if let other = found.dropFirst().first {
            let line = other.file.source.line(at: other.label.location)
            preview.note = other.file.url == file.url
                ? String(localized: "This label is defined more than once: also on line \(line).")
                : String(localized: "This label is defined more than once: also on line \(line) of \(other.file.url.map(name) ?? self.file?.lastPathComponent ?? "").")
        }
        return preview
    }

    private static let floats: [String: ReferencePreview.Kind] = [
        "figure": .figure, "subfigure": .figure, "wrapfigure": .figure, "SCfigure": .figure, "sidewaysfigure": .figure, "marginfigure": .figure,
        "table": .table, "subtable": .table, "wraptable": .table, "sidewaystable": .table, "margintable": .table, "longtable": .table,
        "algorithm": .listing, "listing": .listing, "lstlisting": .listing, "minted": .listing,
    ]

    private func describe(_ label: ReferenceSource.Label, in file: File) -> ReferencePreview {
        let source = file.source
        let string = source.string
        let key = label.key
        // An equation, or the row of it that has the label.
        if let region = source.regions.first(where: { !$0.isBlock && NSLocationInRange(label.location, $0.range) }) {
            return ReferencePreview(key: key, kind: .equation, heading: String(localized: "Equation"),
                                    body: [.math(Self.row(of: region, at: label.location, in: string))])
        }
        let catalog = VisualCatalog(string, definitions: (project?.visualDefinitions ?? "")
            + (file.url == nil ? "" : "\n" + VisualCatalog.definitionSource(in: text)))

        for environment in source.environments(at: label.location) {
            let name = environment.name.replacingOccurrences(of: "*", with: "")
            if name == "subequations" {
                let formulas = source.regions.filter { $0.isDisplay && !$0.isBlock && NSLocationInRange($0.range.location, environment.content) }
                guard !formulas.isEmpty else { continue }
                return ReferencePreview(key: key, kind: .equation, heading: String(localized: "Equations"),
                                        body: formulas.prefix(3).map { .math($0) })
            }
            if let kind = Self.floats[name] {
                return float(key, kind: kind, environment: environment, in: source, catalog: catalog)
            }
            if string.range(of: "\\captionof", range: environment.content).location != NSNotFound, catalog.theorem(for: environment.name) == nil {
                // A figure or table that doesn't float: a minipage with \captionof.
                let isTable = string.range(of: "\\captionof{table}", range: environment.content).location != NSNotFound
                return float(key, kind: isTable ? .table : .figure, environment: environment, in: source, catalog: catalog)
            }
            if catalog.list(for: environment.name) != nil {
                return item(key, at: label.location, in: environment, source: source, catalog: catalog)
            }
            if let theorem = catalog.theorem(for: environment.name) {
                let heading = catalog.heading(of: theorem, at: NSMaxRange(environment.opening), in: string)
                let text = NSRange(location: heading.end, length: max(environment.contentEnd - heading.end, 0))
                return ReferencePreview(key: key, kind: .theorem, heading: heading.text, title: heading.title,
                                        body: ReferenceText.pieces(in: text, of: string, regions: source.regions, catalog: catalog, budget: 900, showsBlocks: true))
            }
        }
        return section(key, at: label.location, in: source, catalog: catalog) ?? surroundings(key, at: label.location, in: source, catalog: catalog)
    }

    // MARK: Equations

    private static let aligned: Set<String> = ["align", "flalign", "alignat", "eqnarray", "gather"]
    private static let rowMarkup = try! NSRegularExpression(
        pattern: #"\\label(?:\[[^\[\]]*\])?\{[^{}]*\}|\\tag\*?\{[^{}]*\}|\\(?:nonumber|notag|displaybreak)\b(?:\[\d\])?|\\(?:short)?intertext\{[^{}]*\}|(?<!\\)%[^\n]*\n?"#
    )

    /// The row of `region` that has `location`, for an environment that numbers each row, with
    /// the rows above it that it goes on from: one that starts with `&=` has its left side there.
    static func row(of region: MathRegion, at location: Int, in string: NSString) -> MathRegion {
        let source = string.substring(with: region.range) as NSString
        guard source.hasPrefix("\\begin{"), region.contentRange.length > 0 else { return region }
        let name = source.substring(with: NSRange(location: 7, length: max(source.range(of: "}").location - 7, 0)))
        let plainName = name.replacingOccurrences(of: "*", with: "")
        guard aligned.contains(plainName) else { return region }

        var rows: [(source: String, end: Int)] = []
        var start = region.contentRange.location
        let end = NSMaxRange(region.contentRange)
        if plainName == "alignat", let (_, stop) = LayoutScanner.read("m", from: start, in: string, end: end) { start = stop }
        var index = start
        var depth = 0
        func finish(at stop: Int) {
            let text = string.substring(with: NSRange(location: start, length: stop - start))
            let clean = rowMarkup.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: "")
            rows.append((clean.trimmingCharacters(in: .whitespacesAndNewlines), stop))
        }
        while index < end {
            switch string.character(at: index) {
            case Char.openBrace: depth += 1
            case Char.closeBrace: depth -= 1
            case Char.percent:
                while index < end, string.character(at: index) != Char.newline { index += 1 }
            case Char.backslash where index + 1 < end:
                let rest = string.substring(with: NSRange(location: index, length: min(7, end - index)))
                if rest.hasPrefix("\\begin{") {
                    depth += 1
                    index += 6
                    continue
                }
                if rest.hasPrefix("\\end{") {
                    depth -= 1
                    index += 4
                    continue
                }
                if depth == 0, rest.hasPrefix("\\\\") {
                    finish(at: index)
                    index += 2
                    if index < end, string.character(at: index) == Char.star { index += 1 }
                    if let (values, stop) = LayoutScanner.read("o", from: index, in: string, end: end), values[0] != nil { index = stop }
                    start = index
                    continue
                }
                index += 1
            default: break
            }
            index += 1
        }
        finish(at: end)
        guard let labelled = rows.firstIndex(where: { location < $0.end }), !rows[labelled].source.isEmpty else { return region }
        var first = labelled
        while plainName != "gather", first > 0, rows[first].source.hasPrefix("&") { first -= 1 }
        let wanted = rows[first...labelled].map(\.source)
        // All of it: the editor has it typeset already.
        guard wanted.count < rows.filter({ !$0.source.isEmpty }).count else { return region }
        let inner = plainName == "gather" ? "gathered" : "aligned"
        var copy = region
        copy.snippet = "\\begin{\(inner)}\(wanted.joined(separator: " \\\\ "))\\end{\(inner)}"
        return copy
    }

    // MARK: Figures, tables and listings

    private static let captionPattern = try! NSRegularExpression(
        pattern: #"\\caption(?:of\s*\{[^{}]*\}|setup)?\*?\s*(?:\[(?:[^\]{}]|\{[^{}]*\})*\]\s*)?\{"#
    )
    private static let graphicsPattern = try! NSRegularExpression(pattern: #"\\includegraphics\*?\s*(?:\[[^\]]*\]\s*)?\{([^{}]+)\}"#)
    private static let captionOptionPattern = try! NSRegularExpression(pattern: #"\bcaption\s*=\s*(?:\{((?:[^{}]|\{[^{}]*\})*)\}|([^,\]]+))"#)

    private func float(_ key: String, kind: ReferencePreview.Kind, environment: ReferenceSource.Environment, in source: ReferenceSource, catalog: VisualCatalog) -> ReferencePreview {
        let string = source.string
        let heading = switch kind {
        case .table: String(localized: "Table")
        case .listing: environment.name.hasPrefix("algorithm") ? String(localized: "Algorithm") : String(localized: "Listing")
        default: String(localized: "Figure")
        }
        var preview = ReferencePreview(key: key, kind: kind, heading: heading)
        let content = environment.content

        // Its own caption, not one of a part of it.
        for match in Self.captionPattern.matches(in: string as String, range: content) where !source.excluded.overlaps(match.range) {
            guard !string.substring(with: match.range).hasPrefix("\\captionsetup"),
                  let close = LayoutScanner.closingBrace(from: NSMaxRange(match.range), in: string, limit: NSMaxRange(content)) else { continue }
            let owner = source.environments(at: match.range.location).first {
                Self.floats[$0.name.replacingOccurrences(of: "*", with: "")] != nil || NSEqualRanges($0.opening, environment.opening)
            }
            guard let owner, NSEqualRanges(owner.opening, environment.opening) else { continue }
            let caption = NSRange(location: NSMaxRange(match.range), length: close - NSMaxRange(match.range))
            preview.body = ReferenceText.pieces(in: caption, of: string, regions: source.regions, catalog: catalog, budget: 400)
            break
        }

        if kind == .listing {
            describeListing(&preview, environment: environment, in: source)
            return preview
        }
        let pictures = Self.graphicsPattern.matches(in: string as String, range: content)
            .filter { !source.excluded.overlaps($0.range) }
            .map { string.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines) }
        let blocks = source.regions.filter {
            $0.isBlock && !$0.isFloat && $0.range.location >= content.location && NSMaxRange($0.range) <= NSMaxRange(content)
        }
        if pictures.count == 1, blocks.isEmpty {
            preview.picture = pictures[0]
        } else if pictures.isEmpty, blocks.count == 1 {
            preview.drawing = blocks[0]
        } else if let whole = source.regions.first(where: { $0.isFloat && $0.range.location == environment.opening.location }) {
            // Several pictures or drawings: the whole figure, arranged as it is, with its caption.
            preview.drawing = whole
            preview.picture = pictures.first
        } else {
            preview.picture = pictures.first
            preview.drawing = pictures.isEmpty ? blocks.first : nil
        }
        if preview.body.isEmpty, preview.picture == nil, preview.drawing == nil {
            preview.body = ReferenceText.pieces(in: content, of: string, regions: source.regions, catalog: catalog, budget: 400)
        }
        return preview
    }

    /// The first lines of code, below the caption.
    private func describeListing(_ preview: inout ReferencePreview, environment: ReferenceSource.Environment, in source: ReferenceSource) {
        let string = source.string
        var code = environment.content
        let firstLine = string.lineRange(for: NSRange(location: environment.opening.location, length: 0))
        let options = string.substring(with: NSIntersectionRange(firstLine, NSUnionRange(environment.opening, code)))
        if preview.body.isEmpty, let match = Self.captionOptionPattern.firstMatch(in: options, range: NSRange(location: 0, length: (options as NSString).length)) {
            let range = match.range(at: 1).location == NSNotFound ? match.range(at: 2) : match.range(at: 1)
            preview.body = ReferenceText.pieces(of: (options as NSString).substring(with: range))
        }
        if let inner = source.environmentMarks.first(where: { $0.isBegin && NSLocationInRange($0.range.location, environment.content) }) {
            // algorithmic, or a listing in a float.
            code = NSRange(location: NSMaxRange(inner.range), length: NSMaxRange(code) - NSMaxRange(inner.range))
        }
        // The options and the rest of the line of \begin aren't code.
        let line = string.lineRange(for: NSRange(location: code.location, length: 0))
        guard NSMaxRange(line) < NSMaxRange(code) else { return }
        let lines = string.substring(with: NSRange(location: NSMaxRange(line), length: NSMaxRange(code) - NSMaxRange(line)))
            .components(separatedBy: .newlines)
            .filter { !$0.contains("\\label{") && !$0.contains("\\caption") && !$0.hasPrefix("\\end{") }
            .reversed().drop { $0.trimmingCharacters(in: .whitespaces).isEmpty }.reversed()
        let shown = lines.prefix(10).joined(separator: "\u{2028}") + (lines.count > 10 ? "\u{2028}…" : "")
        guard !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if !preview.body.isEmpty { preview.body.append(.paragraph) }
        preview.body.append(.text(shown, .code))
    }

    // MARK: Items, sections and the rest

    private static let itemPattern = try! NSRegularExpression(pattern: #"\\item(?![A-Za-z@])"#)

    private func item(_ key: String, at location: Int, in environment: ReferenceSource.Environment, source: ReferenceSource, catalog: VisualCatalog) -> ReferencePreview {
        let string = source.string
        // The list's own items, not those of a list in one of them.
        var start = NSMaxRange(environment.opening)
        var end = environment.contentEnd
        for match in Self.itemPattern.matches(in: string as String, range: environment.content) where !source.excluded.overlaps(match.range) {
            let list = source.environments(at: match.range.location).first { catalog.list(for: $0.name) != nil }
            guard let list, NSEqualRanges(list.opening, environment.opening) else { continue }
            if match.range.location < location {
                start = NSMaxRange(match.range)
            } else {
                end = match.range.location
                break
            }
        }
        var title: String?
        if let (values, stop) = LayoutScanner.read("o", from: start, in: string, end: end), let label = values[0] {
            title = ListFormat.plainText(label)
            start = stop
        }
        return ReferencePreview(key: key, kind: .item, heading: String(localized: "List Item"), title: title,
                                body: ReferenceText.pieces(in: NSRange(location: start, length: max(end - start, 0)), of: string, regions: source.regions, catalog: catalog, budget: 500))
    }

    private static let headingPattern = try! NSRegularExpression(
        pattern: #"\\(part|chapter|section|subsection|subsubsection|paragraph|subparagraph|addchap|addsec|frametitle)\*?\s*(?:\[(?:[^\]{}]|\{[^{}]*\})*\]\s*)?\{"#
    )
    private static let betweenPattern = try! NSRegularExpression(
        pattern: #"^(?:\s|%[^\n]*\n|\\(?:label|index|markboth|markright|addcontentsline|thispagestyle|sectionmark|chaptermark)\*?(?:\{[^{}]*\})+|\\phantomsection)*$"#
    )

    private nonisolated struct Heading {
        var name: String
        var start: Int
        var title: NSRange
    }

    private func headings(in source: ReferenceSource) -> [Heading] {
        let string = source.string
        return Self.headingPattern.matches(in: string as String, range: source.body).compactMap { match in
            guard !source.excluded.overlaps(match.range),
                  let close = LayoutScanner.closingBrace(from: NSMaxRange(match.range), in: string, limit: string.length) else { return nil }
            return Heading(name: string.substring(with: match.range(at: 1)), start: match.range.location,
                           title: NSRange(location: NSMaxRange(match.range), length: close - NSMaxRange(match.range)))
        }
    }

    /// The section a label names, if it's in its heading or directly after it.
    private func section(_ key: String, at location: Int, in source: ReferenceSource, catalog: VisualCatalog) -> ReferencePreview? {
        let string = source.string
        let headings = headings(in: source)
        guard let index = headings.lastIndex(where: { $0.start < location }) else { return nil }
        let heading = headings[index]
        let after = NSMaxRange(heading.title) + 1
        if location > after {
            let between = string.substring(with: NSRange(location: after, length: location - after))
            guard between.utf16.count < 600,
                  Self.betweenPattern.firstMatch(in: between, range: NSRange(location: 0, length: between.utf16.count)) != nil else { return nil }
        }
        var end = headings.indices.contains(index + 1) ? headings[index + 1].start : string.length
        for mark in ["\\end{document}", "\\begin{thebibliography}"] {
            let found = string.range(of: mark, range: NSRange(location: after, length: max(end - after, 0)))
            if found.location != NSNotFound { end = found.location }
        }
        let kind = switch heading.name {
        case "part": String(localized: "Part")
        case "chapter", "addchap": String(localized: "Chapter")
        case "section", "addsec": String(localized: "Section")
        case "subsection", "subsubsection": String(localized: "Subsection")
        case "frametitle": String(localized: "Frame")
        default: String(localized: "Paragraph")
        }
        return ReferencePreview(key: key, kind: .section, heading: kind, title: plain(heading.title, in: source, catalog: catalog),
                                body: ReferenceText.pieces(in: NSRange(location: after, length: max(end - after, 0)), of: string, regions: source.regions, catalog: catalog, budget: 320))
    }

    private func plain(_ range: NSRange, in source: ReferenceSource, catalog: VisualCatalog) -> String? {
        let text = ReferenceText.pieces(in: range, of: source.string, regions: source.regions, catalog: catalog, budget: 200).map { piece in
            switch piece {
            case .text(let text, _): text
            case .math(let region): ListFormat.plainText(region.snippet)
            case .paragraph: " "
            }
        }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The paragraph around a label that is just somewhere in the text.
    private func surroundings(_ key: String, at location: Int, in source: ReferenceSource, catalog: VisualCatalog) -> ReferencePreview {
        let string = source.string
        func isBlank(_ line: NSRange) -> Bool {
            string.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        var range = string.lineRange(for: NSRange(location: location, length: 0))
        let start = source.body.location
        while range.location > start {
            let before = string.lineRange(for: NSRange(location: range.location - 1, length: 0))
            if isBlank(before) || location - before.location > 600 { break }
            range = NSUnionRange(before, range)
        }
        while NSMaxRange(range) < string.length {
            let next = string.lineRange(for: NSRange(location: NSMaxRange(range), length: 0))
            if isBlank(next) || NSMaxRange(next) - location > 1_200 { break }
            range = NSUnionRange(range, next)
        }
        if range.location < start { range = NSRange(location: start, length: NSMaxRange(range) - start) }
        // A formula that starts before the first line taken is taken whole.
        for region in source.regions where !region.isBlock && region.range.location < range.location && NSMaxRange(region.range) > range.location {
            range = NSUnionRange(range, region.range)
        }
        let heading = headings(in: source).last { $0.start < location }.flatMap { plain($0.title, in: source, catalog: catalog) }
        return ReferencePreview(key: key, kind: .other, heading: String(localized: "Label"), title: heading.map { String(localized: "in “\($0)”") },
                                body: ReferenceText.pieces(in: range, of: string, regions: source.regions, catalog: catalog, budget: 450))
    }

    // MARK: Citations

    private static let bibItemPattern = try! NSRegularExpression(pattern: #"\\bibitem\s*(?:\[(?:[^\]{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\]\s*)?\{([^{}]+)\}"#)

    private func citation(_ key: String) -> ReferencePreview? {
        var databases = project?.tree.files.filter { $0.kind == .bibliography && !isShown($0.url) }.map(\.url) ?? []
        // The document's own first.
        let parts = Set(project?.parts.filter { $0.kind == .bibliography }.map { SourceMap.canonicalPath($0.url) } ?? [])
        databases = databases.filter { parts.contains(SourceMap.canonicalPath($0)) } + databases.filter { !parts.contains(SourceMap.canonicalPath($0)) }
        for url in databases {
            guard let file = read(url), file.source.string.range(of: key).location != NSNotFound,
                  let entry = file.source.bibliography.entries.first(where: { $0.key == key }) else { continue }
            var preview = describe(entry, in: file.source)
            preview.place = place(entry.keyRange, in: file)
            return preview
        }
        let others = otherFiles
        for file in [shown] + (others.parts + others.rest).lazy.compactMap(read) where file.source.string.range(of: "\\bibitem").location != NSNotFound {
            let source = file.source
            let matches = Self.bibItemPattern.matches(in: source.string as String, range: source.body).filter { !source.excluded.overlaps($0.range) }
            guard let index = matches.firstIndex(where: {
                source.string.substring(with: $0.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines) == key
            }) else { continue }
            let start = NSMaxRange(matches[index].range)
            var end = matches.indices.contains(index + 1) ? matches[index + 1].range.location : source.string.length
            let close = source.string.range(of: "\\end{thebibliography}", range: NSRange(location: start, length: end - start))
            if close.location != NSNotFound { end = close.location }
            return ReferencePreview(
                key: key, kind: .citation, heading: String(localized: "Citation"),
                body: ReferenceText.pieces(in: NSRange(location: start, length: end - start), of: source.string, regions: source.regions, catalog: VisualCatalog(source.string), budget: 600),
                place: place(matches[index].range(at: 1), in: file)
            )
        }
        guard project != nil || file == nil else { return nil }
        return ReferencePreview(key: key, kind: .missing, heading: String(localized: "Citation not found"),
                                body: [.text(String(localized: "This project’s bibliography has no entry called \(key)."), [])])
    }

    private static let macroPattern = try! NSRegularExpression(pattern: #"@string\s*[{(]\s*([^\s=]+)\s*=\s*(?:"([^"]*)"|\{([^{}]*)\})"#, options: [.caseInsensitive])

    private func describe(_ entry: BibliographyEntry, in source: ReferenceSource) -> ReferencePreview {
        let parent = entry.field("crossref").flatMap { field in source.bibliography.entries.first { $0.key == field.value } }
        func value(_ names: String...) -> String? {
            for name in names {
                // A paper's book is its proceedings' title.
                let field = entry.field(name) ?? parent?.field(name) ?? (name == "booktitle" ? parent?.field("title") : nil)
                guard let field, !field.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                guard field.delimiter == .bare, Int(field.value) == nil else { return field.value }
                let string = source.string
                let macro = Self.macroPattern.matches(in: string as String, range: NSRange(location: 0, length: string.length)).first {
                    string.substring(with: $0.range(at: 1)).lowercased() == field.value.lowercased()
                }
                guard let macro else { return field.value }
                return string.substring(with: macro.range(at: 2).location == NSNotFound ? macro.range(at: 3) : macro.range(at: 2))
            }
            return nil
        }
        var body: [ReferencePiece] = []
        func add(_ pieces: [ReferencePiece], style: ReferencePiece.Style = []) {
            guard !pieces.isEmpty else { return }
            if !body.isEmpty { body.append(.paragraph) }
            body += pieces.map { if case .text(let text, let own) = $0 { .text(text, own.union(style)) } else { $0 } }
        }
        func text(_ value: String?) -> [ReferencePiece] { value.map { ReferenceText.pieces(of: $0) } ?? [] }

        add(text(value("title", "booktitle")), style: .bold)
        let year = value("year") ?? value("date").map { String($0.prefix(4)) }
        let people = value("author", "editor", "organization").map(Self.people)
        add(text([people, year].compactMap { $0 }.joined(separator: " · ")))

        var venue = text(value("journal", "journaltitle", "booktitle", "school", "institution", "howpublished") ?? value("publisher"))
            .map { piece -> ReferencePiece in if case .text(let text, let own) = piece { .text(text, own.union(.italic)) } else { piece } }
        if entry.field("title") == nil { venue = [] }
        var details = ""
        if let volume = value("volume") { details += " " + volume + (value("number").map { "(\($0))" } ?? "") }
        if let pages = value("pages") { details += (details.isEmpty ? " " : ", ") + String(localized: "pp. \(pages)") }
        if value("journal", "journaltitle", "booktitle", "school", "institution", "howpublished") != nil, let publisher = value("publisher") {
            details += ", " + publisher
        }
        if venue.isEmpty, let address = value("eprint").map({ "arXiv:" + $0 }) ?? value("doi") ?? value("url") {
            venue = [.text(address, [])]
        }
        if !details.isEmpty { venue += [.text(venue.isEmpty ? "" : details.hasPrefix(",") ? ", " : " ", [])] + text(details.trimmingCharacters(in: CharacterSet(charactersIn: " ,"))) }
        add(venue)
        return ReferencePreview(key: entry.key, kind: .citation, heading: BibliographyCatalog.title(ofType: entry.type), body: body)
    }

    /// "Knuth, Donald E. and Lamport, Leslie" as "Donald E. Knuth and Leslie Lamport".
    static func people(_ value: String) -> String {
        // Not at an “and” in braces, as in {Barnes and Noble}.
        var names = [""]
        var depth = 0
        for word in value.components(separatedBy: .whitespacesAndNewlines) where !word.isEmpty {
            if depth == 0, word == "and" {
                names.append("")
            } else {
                names[names.count - 1] += (names[names.count - 1].isEmpty ? "" : " ") + word
            }
            depth += word.filter { $0 == "{" }.count - word.filter { $0 == "}" }.count
        }
        let readable = names.filter { !$0.isEmpty }.map { name -> String in
            let parts = name.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard !name.hasPrefix("{") else { return name }
            switch parts.count {
            case 2: return parts[1] + " " + parts[0]
            case 3: return parts[2] + " " + parts[0] + ", " + parts[1]
            default: return name
            }
        }
        if readable.last == "others" || readable.count > 4 {
            return String(localized: "\(readable.filter { $0 != "others" }.prefix(3).joined(separator: ", ")) et al.")
        }
        return readable.formatted(.list(type: .and))
    }
}
