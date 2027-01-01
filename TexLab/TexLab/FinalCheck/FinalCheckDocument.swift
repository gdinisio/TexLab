//
//  FinalCheckDocument.swift
//  TexLab
//
//  External TexLab specialist
//

import Foundation

// External TexLab specialist
/// A whole document, read for the final check: the main file, every file it includes, in
/// reading order, and its bibliographies.
nonisolated struct FinalCheckDocument: Sendable {
    let input: FinalCheckInput
    let folder: URL?
    /// The LaTeX files, in reading order.
    private(set) var sources: [FinalCheckSource] = []
    /// The text of each file, bibliographies included, as it was read.
    private(set) var texts: [String: String] = [:]
    private(set) var bibliography: [BibEntry] = []
    private let preamble: String
    private let languageName: String?

    private typealias Finding = FinalCheckFinding
    private typealias Location = FinalCheckFinding.Location

    private static func key(_ file: URL?) -> String { file.map(SourceMap.canonicalPath) ?? "" }

    init(_ input: FinalCheckInput) {
        self.input = input
        folder = input.mainFile?.deletingLastPathComponent()
        let mainKey = Self.key(input.mainFile)
        func read(_ url: URL) -> String? {
            let path = SourceMap.canonicalPath(url)
            return path == mainKey ? input.mainText : input.openTexts[path] ?? ProjectIndex.contents(of: url)
        }
        // Listings may be defined in a package of the project's own.
        var verbatim = LiveChecker.verbatimEnvironmentDefinitions(in: input.mainText)
        if let folder {
            for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where ["sty", "cls"].contains(file.pathExtension.lowercased()) {
                if let text = read(file) { verbatim.formUnion(LiveChecker.verbatimEnvironmentDefinitions(in: text)) }
            }
        }
        let first = FinalCheckSource(file: input.mainFile, text: input.mainText, verbatimEnvironments: verbatim)
        preamble = (first.active as NSString).substring(to: first.bodyStart)
        languageName = FinalCheckLanguage.declaredName(in: preamble)
        let main = languageName == nil ? first : FinalCheckSource(file: input.mainFile, text: input.mainText, verbatimEnvironments: verbatim, mainLanguage: languageName)
        sources = [main]
        texts[mainKey] = input.mainText

        guard let mainFile = input.mainFile else { return }
        // Inclusions are followed in the text TeX reads, not in comments or listings.
        var read1: [String: FinalCheckSource] = [mainKey: main]
        let language = languageName
        func source(_ url: URL) -> FinalCheckSource? {
            let path = SourceMap.canonicalPath(url)
            if let known = read1[path] { return known }
            guard let text = read(url) else { return nil }
            let source = FinalCheckSource(file: url, text: text, verbatimEnvironments: verbatim, mainLanguage: language)
            read1[path] = source
            return source
        }
        var visited: Set<String> = [mainKey]
        var order: [FinalCheckSource] = [main]
        var bibliographies: [URL] = []
        func follow(_ file: FinalCheckSource, _ url: URL, depth: Int) {
            bibliographies += Self.resources(in: file.active).compactMap { Self.existing($0.path, in: mainFile.deletingLastPathComponent(), extensions: ["bib"]) }
            guard depth < 8 else { return }
            for inclusion in DocumentStructure.inclusions(in: file.active, of: url, mainFolder: mainFile.deletingLastPathComponent()) {
                guard order.count < 300, visited.insert(SourceMap.canonicalPath(inclusion.url)).inserted, let part = source(inclusion.url) else { continue }
                order.append(part)
                follow(part, inclusion.url, depth: depth + 1)
            }
        }
        follow(main, mainFile, depth: 0)
        sources = order
        for part in order.dropFirst() { texts[Self.key(part.file)] = part.text }
        var seen: Set<String> = []
        for url in bibliographies where seen.insert(SourceMap.canonicalPath(url)).inserted {
            guard let text = read(url) else { continue }
            texts[SourceMap.canonicalPath(url)] = text
            bibliography += ReferenceScanner.bibEntries(in: text, file: url)
        }
    }

    // MARK: - Finding things in the text

    private static func regex(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern, options: options)
    }

    private static func matches(_ pattern: NSRegularExpression, in text: String, from start: Int = 0) -> [NSTextCheckingResult] {
        let length = (text as NSString).length
        return start >= length ? [] : pattern.matches(in: text, range: NSRange(location: start, length: length - start))
    }

    private static func items(_ list: String) -> [String] {
        list.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private static let includeCommand = regex(#"\\include\s*\{([^{}]+)\}"#)

    static func includeFolders(in text: String) -> [String] {
        matches(includeCommand, in: text).compactMap { match in
            let folder = ((text as NSString).substring(with: match.range(at: 1)) as NSString).deletingLastPathComponent
            return folder.isEmpty || folder.hasPrefix("/") || folder.contains("..") || folder.contains("\\") ? nil : folder
        }
    }

    private static let resourceCommand = regex(#"\\(bibliography|addbibresource|addglobalbib)\s*(?:\[[^\]]*\])?\s*\{([^{}]+)\}"#)

    private static func resources(in active: String) -> [(path: String, offset: Int)] {
        matches(resourceCommand, in: active).flatMap { match in
            items((active as NSString).substring(with: match.range(at: 2))).map { ($0, match.range.location) }
        }
    }

    private static func existing(_ path: String, in folder: URL, extensions: [String]) -> URL? {
        let base = path.hasPrefix("/") ? URL(filePath: path) : folder.appending(path: path)
        return ([base] + extensions.map { base.appendingPathExtension($0) }).first { url in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.filePath, isDirectory: &isFolder) && !isFolder.boolValue
        }
    }

    private func source(for file: SourceFile?) -> FinalCheckSource? {
        switch file {
        case .currentDocument?: sources.first
        case .file(let url)?: sources.first { Self.key($0.file) == SourceMap.canonicalPath(url) }
        case nil: nil
        }
    }

    // MARK: - References

    private static let labelCommand = regex(#"\\label\s*(?:<[^>]*>)?\s*\{([^{}]+)\}"#)
    private static let labelOption = regex(#"[\[,]\s*label\s*=\s*\{?([^,\]{}\\]+)"#)
    private static let referenceCommand = regex(#"\\(ref|eqref|pageref|autoref|nameref|vref|Vref|cref|Cref|cpageref|labelcref|subref|Autoref|footref)\*?\s*\{([^{}]+)\}"#)
    private static let rangeCommand = regex(#"\\[cC](?:page)?refrange\*?\s*\{([^{}]+)\}\s*\{([^{}]+)\}"#)
    private static let citationCommand = regex(#"\\([A-Za-z]*[cC]ite[A-Za-z]*)\*?\s*(?:\[[^\]]*\]\s*){0,2}\{([^{}]+)\}"#)
    private static let bibItemCommand = regex(#"\\bibitem\s*(?:\[[^\]]*\])?\s*\{([^{}]+)\}"#)
    private static let argument = regex(#"(?<!\\label)[\{\[]([^{}\[\]]+)[\}\]]"#)

    private static func isPlain(_ key: String) -> Bool { !key.isEmpty && !key.contains("#") && !key.contains("\\") }

    func referenceFindings(log: FinalCheckLog?) -> [FinalCheckFinding] {
        var labels: [String: [Location]] = [:]
        var labelOrder: [String] = []
        var optionLabels: Set<String> = []
        var used: Set<String> = []
        var references: [(key: String, location: Location)] = []
        var citations: [(key: String, location: Location)] = []
        var bibItems: Set<String> = []
        var outside = false
        for source in sources {
            let string = source.active as NSString
            for match in Self.matches(Self.labelCommand, in: source.active) {
                let key = string.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
                guard Self.isPlain(key) else { continue }
                if labels[key] == nil { labelOrder.append(key) }
                labels[key, default: []].append(source.location(at: match.range.location, match: string.substring(with: match.range), name: key))
            }
            for match in Self.matches(Self.labelOption, in: source.active) { optionLabels.insert(string.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)) }
            for match in Self.matches(Self.argument, in: source.active) { used.formUnion(Self.items(string.substring(with: match.range(at: 1)))) }
            for match in Self.matches(Self.referenceCommand, in: source.active) {
                let list = string.substring(with: match.range(at: 2))
                let isList = string.substring(with: match.range(at: 1)).lowercased().contains("cref") || string.substring(with: match.range(at: 1)) == "cpageref"
                for key in isList ? Self.items(list) : [list.trimmingCharacters(in: .whitespaces)] where Self.isPlain(key) {
                    references.append((key, source.location(at: match.range.location, match: string.substring(with: match.range))))
                }
            }
            for match in Self.matches(Self.rangeCommand, in: source.active) {
                for group in 1...2 where Self.isPlain(string.substring(with: match.range(at: group))) {
                    references.append((string.substring(with: match.range(at: group)), source.location(at: match.range.location, match: string.substring(with: match.range))))
                }
            }
            for match in Self.matches(Self.citationCommand, in: source.active) where !["citestyle", "citereset", "citesetup", "DeclareCiteCommand"].contains(string.substring(with: match.range(at: 1))) {
                for key in Self.items(string.substring(with: match.range(at: 2))) where Self.isPlain(key) && key != "*" {
                    citations.append((key, source.location(at: match.range.location, match: string.substring(with: match.range))))
                }
            }
            for match in Self.matches(Self.bibItemCommand, in: source.active) { bibItems.insert(string.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)) }
            if source.active.contains("\\externaldocument") { outside = true }
        }
        let settled = log?.isSettled == true
        var findings: [Finding] = []

        // TeX knows which references it could follow; before it has settled, the source does.
        func broken(_ uses: [(key: String, location: Location)], isKnown: (String) -> Bool, undefined: Set<String>?, entries: String, message: (String) -> String, detail: String) {
            var order: [String] = []
            var places: [String: [Location]] = [:]
            for use in uses where undefined.map({ $0.contains(use.key) }) ?? !isKnown(use.key) {
                if places[use.key] == nil { order.append(use.key) }
                places[use.key, default: []].append(use.location)
            }
            // References a command of the document's own makes.
            for key in (undefined ?? []).subtracting(places.keys).sorted() {
                order.append(key)
                places[key] = sources.flatMap { source -> [Location] in
                    let found = (source.active as NSString).range(of: "{\(key)}")
                    return found.location == NSNotFound ? [] : [source.location(at: found.location, match: key)]
                }
            }
            for key in order {
                findings.append(Finding(id: "\(entries):\(key)", severity: .mustFix, topic: .references, message: message(key), detail: detail, locations: places[key] ?? []))
            }
        }
        broken(references, isKnown: { labels[$0] != nil || optionLabels.contains($0) || outside }, undefined: settled ? log?.undefinedReferences : nil, entries: "reference",
               message: { String(localized: "A reference points to ‘\($0)’, but nothing has that label") },
               detail: String(localized: "It prints as ?? in the PDF."))
        let keys = Set(bibliography.map(\.key)).union(bibItems)
        let bibliographyIsKnown = !keys.isEmpty || sources.allSatisfy { Self.resources(in: $0.active).isEmpty }
        broken(citations, isKnown: { keys.contains($0) || !bibliographyIsKnown }, undefined: settled ? log?.undefinedCitations : nil, entries: "citation",
               message: { String(localized: "‘\($0)’ is cited, but the bibliography has no such entry") },
               detail: String(localized: "It prints as a question mark or the bare key in the PDF."))

        for key in labelOrder {
            guard let places = labels[key], places.count > 1, !settled || log?.duplicateLabels.contains(key) == true else { continue }
            findings.append(Finding(id: "duplicate:\(key)", severity: .mustFix, topic: .references,
                                    message: String(localized: "The label ‘\(key)’ is defined \(places.count) times"),
                                    detail: String(localized: "References to it go to the last one, which may be the wrong place."), locations: places))
        }
        let unused = labelOrder.filter { !used.contains($0) }
        if !unused.isEmpty {
            findings.append(Finding(id: "unused:" + unused.sorted().joined(separator: ","), severity: .note, topic: .references,
                                    message: unused.count == 1 ? String(localized: "The label ‘\(unused[0])’ is never referred to") : String(localized: "\(unused.count) labels are never referred to"),
                                    detail: String(localized: "Harmless, unless the text was meant to mention them."),
                                    locations: unused.compactMap { labels[$0]?.first }))
        }
        return findings
    }

    // MARK: - Files

    private static let pictureCommand = regex(#"\\(includegraphics|includesvg|includepdf)\*?\s*(?:<[^>]*>)?\s*(?:\[[^\]]*\]\s*){0,2}\{([^{}]+)\}"#)
    private static let inputCommand = regex(#"\\(input|include|subfile|lstinputlisting|verbatiminput|import|subimport)\*?\s*(?:\[[^\]]*\]\s*)?\{([^{}]*)\}(?:\s*\{([^{}]+)\})?"#)
    private static let pictureExtensions = ["pdf", "png", "jpg", "jpeg", "eps", "mps", "jp2", "svg"]

    private func pictureFolders() -> [URL] {
        guard let folder else { return [] }
        let named = sources.flatMap { VisualScanner.graphicsFolders(in: $0.active as NSString) }
        return [folder] + named.map { $0.hasPrefix("/") ? URL(filePath: $0) : folder.appending(path: $0) }
    }

    private func pictures() -> [(path: String, location: Location, url: URL?)] {
        let folders = pictureFolders()
        return sources.flatMap { source in
            Self.matches(Self.pictureCommand, in: source.active).compactMap { match in
                let path = (source.active as NSString).substring(with: match.range(at: 2)).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                guard Self.isPlain(path) else { return nil }
                let url = folders.lazy.compactMap { Self.existing(path, in: $0, extensions: Self.pictureExtensions) }.first
                return (path, source.location(at: match.range.location, match: path), url)
            }
        }
    }

    func pictureDates() -> [URL: Date] {
        var dates: [URL: Date] = [:]
        for url in pictures().compactMap(\.url) { dates[url] = Self.date(of: url) }
        return dates
    }

    static func date(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.filePath)[.modificationDate]) as? Date
    }

    func fileFindings(result: TypesetResult?, distribution: TeXDistribution?, buildDirectory: URL) async -> [FinalCheckFinding] {
        // An untitled document has no folder to look in.
        guard let folder else { return [] }
        var missing: [(kind: String, path: String, location: Location)] = []
        for picture in pictures() where picture.url == nil { missing.append(("picture", picture.path, picture.location)) }
        for source in sources {
            let string = source.active as NSString
            for match in Self.matches(Self.inputCommand, in: source.active) {
                let command = string.substring(with: match.range(at: 1))
                var path = string.substring(with: match.range(at: 2))
                var base = folder
                if command.hasSuffix("import") {
                    guard match.range(at: 3).location != NSNotFound else { continue }
                    path = (path.isEmpty || path.hasSuffix("/") ? path : path + "/") + string.substring(with: match.range(at: 3))
                    if command == "subimport", let file = source.file { base = file.deletingLastPathComponent() }
                }
                path = path.trimmingCharacters(in: .whitespacesAndNewlines)
                guard Self.isPlain(path), Self.existing(path, in: base, extensions: ["tex"]) == nil else { continue }
                missing.append(("file", path, source.location(at: match.range.location, match: path)))
            }
            for resource in Self.resources(in: source.active) where Self.isPlain(resource.path) && !resource.path.hasPrefix("http") && Self.existing(resource.path, in: folder, extensions: ["bib"]) == nil {
                missing.append(("bibliography", resource.path, source.location(at: resource.offset, match: resource.path)))
            }
        }
        let log = result.map(FinalCheckLog.init)
        var findings: [Finding] = []
        for item in missing {
            let id = "missing:\(item.path)"
            if let index = findings.firstIndex(where: { $0.id == id }) {
                findings[index].locations.append(item.location)
                continue
            }
            let isNamed = log?.missingFiles.contains(FinalCheckLog.name(item.path)) == true
            if !isNamed, item.kind != "bibliography", log?.isSettled == true { continue }
            // Not next to the document, but TeX has files of its own, such as glyphtounicode.
            if !isNamed, let distribution, await Self.texHas(item.path, kind: item.kind, distribution, buildDirectory) { continue }
            let message = switch item.kind {
            case "picture": String(localized: "The picture ‘\(item.path)’ can’t be found")
            case "bibliography": String(localized: "The bibliography ‘\(item.path)’ can’t be found")
            default: String(localized: "The file ‘\(item.path)’ can’t be found")
            }
            findings.append(Finding(id: id, severity: .mustFix, topic: .references, message: message,
                                    detail: String(localized: "It was moved, renamed or never added to the project."), locations: [item.location]))
        }
        return findings
    }

    private static func texHas(_ path: String, kind: String, _ distribution: TeXDistribution, _ buildDirectory: URL) async -> Bool {
        guard let tool = distribution.executable("kpsewhich") else { return false }
        var environment = ProcessRunner.toolEnvironment
        environment["PATH"] = distribution.searchPath
        let extensions = switch kind {
        case "picture": [""] + ["pdf", "png", "jpg", "eps"].map { "." + $0 }
        case "bibliography": ["", ".bib"]
        default: ["", ".tex"]
        }
        try? FileManager.default.createDirectory(at: buildDirectory, withIntermediateDirectories: true)
        let result = await ProcessRunner.run(tool, arguments: extensions.map { path + $0 }, in: buildDirectory, environment: environment,
                                             outputFile: buildDirectory.appending(path: "kpsewhich.txt"), timeout: 20)
        return !result.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && result.launchError == nil
    }

    // MARK: - Typesetting

    private static let namedFilePattern = regex(#"[`'‘“"]([^`'’”"\n]+)['’”"]"#)

    private func quoted(_ message: String) -> String {
        message.replacingOccurrences(of: "`", with: "‘").replacingOccurrences(of: "'", with: "’")
    }

    private func location(of entry: LogEntry, in result: TypesetResult) -> Location? {
        guard let line = entry.line else { return nil }
        guard let source = source(for: entry.file.map(result.sourceMap.resolve)), line <= source.lineCount else { return nil }
        let command = entry.message.range(of: #"\\[A-Za-z@]+"#, options: .regularExpression).map { String(entry.message[$0]) }
        return source.location(line: line, match: command.flatMap { source.lineText(line).contains($0) ? $0 : nil })
    }

    /// Files the source names that aren't there, which have a finding of their own.
    private func missingNames() -> Set<String> {
        var names = Set(pictures().filter { $0.url == nil }.map { FinalCheckLog.name($0.path) })
        guard let folder else { return names }
        for source in sources {
            for match in Self.matches(Self.inputCommand, in: source.active) {
                let group = match.range(at: 3).location == NSNotFound ? 2 : 3
                let path = (source.active as NSString).substring(with: match.range(at: group))
                if Self.existing(path, in: folder, extensions: ["tex"]) == nil { names.insert(FinalCheckLog.name(path)) }
            }
            for resource in Self.resources(in: source.active) where Self.existing(resource.path, in: folder, extensions: ["bib"]) == nil { names.insert(FinalCheckLog.name(resource.path)) }
        }
        return names
    }

    func typesettingFindings(_ result: TypesetResult) -> [FinalCheckFinding] {
        var findings: [Finding] = []
        let log = FinalCheckLog(result)
        let missing = missingNames()
        var order: [String] = []
        var errors: [String: [Location]] = [:]
        for entry in result.entries where entry.severity == .error {
            let named = Self.matches(Self.namedFilePattern, in: entry.message).map { FinalCheckLog.name((entry.message as NSString).substring(with: $0.range(at: 1))) }
            if !missing.isDisjoint(with: named) { continue }
            // Biber and BibTeX name files without quotes.
            if missing.contains(where: { entry.message.contains($0 + ".bib") }) { continue }
            let message = quoted(entry.message)
            if errors[message] == nil {
                order.append(message)
                errors[message] = []
            }
            if let location = location(of: entry, in: result), errors[message]?.contains(where: { $0.line == location.line && $0.file == location.file }) == false { errors[message]?.append(location) }
        }
        // One mistake often makes several errors; the first are the ones to fix.
        for message in order.prefix(15) {
            findings.append(Finding(id: "error:\(message)", severity: .mustFix, topic: .typesetting, message: String(localized: "TeX reports an error: \(message)"),
                                    detail: errors[message]?.isEmpty == true ? String(localized: "TeX didn’t say where. Typeset the document and choose Show Log to read more.") : nil,
                                    locations: errors[message] ?? []))
        }
        if order.count > 15 {
            findings.append(Finding(id: "errors:more", severity: .mustFix, topic: .typesetting, message: String(localized: "TeX reports \(order.count - 15) more errors"),
                                    detail: String(localized: "They often go away once the first ones are fixed.")))
        }
        if result.pdfData != nil, !log.isSettled {
            findings.append(Finding(id: "unsettled", severity: .worthALook, topic: .typesetting, message: String(localized: "Page numbers and references may still be changing"),
                                    detail: String(localized: "TeX asked to run again. Choose Check Again; if this stays, a reference moves each time the document is typeset.")))
        }
        if !log.missingCharacters.isEmpty {
            let places = log.missingCharacters.flatMap { character in
                sources.compactMap { source -> Location? in
                    let found = (source.active as NSString).range(of: character, range: NSRange(location: source.bodyStart, length: (source.active as NSString).length - source.bodyStart))
                    return found.location == NSNotFound || character.utf8.count == 1 ? nil : source.location(at: found.location, match: character, name: character)
                }
            }
            findings.append(Finding(id: "characters:" + log.missingCharacters.joined(), severity: .mustFix, topic: .typesetting,
                                    message: String(localized: "Characters are missing from the PDF: \(log.missingCharacters.prefix(8).joined(separator: " "))"),
                                    detail: String(localized: "The document’s font doesn’t have them, so nothing is printed in their place."), locations: places))
        }

        // What TeX only remarks on, apart from what the other checks say better.
        let covered = ["undefined", "multiply defined", "could not be found in the database", "didn’t find a database entry", "didn't find a database entry",
                       "Label(s) may have changed", "Please (re)run", "No \\author given", "No \\title given", "Float too large"]
        let harmless = ["Token not allowed in a PDF string", "Font shape", "Some font shapes", "Size substitutions", "float specifier changed", "Unused global option",
                        "Marginpar on page", "contains only floats", "No file ", "destination with the same identifier", "Difference", "Composite letter", "PDF inclusion"]
        let warnings = result.entries.filter { entry in
            entry.severity == .warning && !(covered + harmless).contains { entry.message.contains($0) }
        }
        if !warnings.isEmpty {
            let first = quoted(warnings[0].message)
            findings.append(Finding(id: "warnings:" + Set(warnings.map(\.message)).sorted().joined(separator: "|"), severity: .note, topic: .typesetting,
                                    message: warnings.count == 1 ? String(localized: "TeX has a remark: \(first)") : String(localized: "TeX has \(warnings.count) remarks, such as: \(first)"),
                                    detail: String(localized: "The PDF was still made. The Issues navigator lists them all after typesetting."),
                                    locations: warnings.compactMap { entry in
                                        location(of: entry, in: result).map { place in var place = place; place.name = quoted(entry.message); return place }
                                    }))
        }
        return findings
    }

    /// Braces and environments without a partner, for when TeX can't run.
    func balanceFindings() -> [FinalCheckFinding] {
        sources.flatMap { source in
            LiveChecker.check(source.active, context: LiveCheckContext()).filter { $0.severity == .error }.map { issue in
                Finding(id: "balance:\(issue.message):\(source.lineText(issue.line))", severity: .mustFix, topic: .typesetting, message: issue.message, locations: [source.location(line: issue.line)])
            }
        }
    }

    // MARK: - Layout

    private static let boxPattern = regex(#"Overfull \\([hv])box \(([0-9.]+)pt too (wide|high)\)"#)
    private static let floatPattern = regex(#"Float too large for page by ([0-9.]+)pt"#)

    private static func millimetres(_ value: Double) -> String {
        Measurement(value: value, unit: UnitLength.millimeters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(value < 10 ? 1 : 0))))
    }

    func layoutFindings(_ result: TypesetResult) -> [FinalCheckFinding] {
        var findings: [Finding] = []
        var beyond: [(file: URL?, line: Int)] = []

        // What is cut off at the edge of the paper, from the pages themselves.
        if let data = result.pdfData {
            for overhang in FinalCheckPages.overhangs(in: data) {
                var place: Location?
                if let hit = result.synctex?.sourcePoint(pageIndex: overhang.page, point: overhang.point), let source = source(for: result.sourceMap.resolve(hit.path)), hit.line <= source.lineCount {
                    // SyncTeX gives a paragraph's last line, or the blank one after it.
                    var line = hit.line
                    if overhang.isPicture, let picture = (max(1, line - 4)...line).last(where: { source.lineText($0).contains("\\include") }) {
                        line = picture
                    }
                    while line > 1, source.lineText(line).isEmpty { line -= 1 }
                    place = source.location(line: line, match: overhang.isPicture && source.lineText(line).contains("\\includegraphics") ? "\\includegraphics" : nil)
                }
                let amount = Self.millimetres(Double(overhang.amount) * 25.4 / 72)
                let edge = switch overhang.edge {
                case .left: String(localized: "left")
                case .right: String(localized: "right")
                case .top: String(localized: "top")
                case .bottom: String(localized: "bottom")
                }
                let id = "beyond:\(overhang.isPicture):\(place?.lineText ?? "page \(overhang.page)")"
                if let index = findings.firstIndex(where: { $0.id == id }) {
                    if let place, findings[index].locations.isEmpty { findings[index].locations = [place] }
                    continue
                }
                if let place { beyond.append((place.file, place.line)) }
                findings.append(Finding(id: id, severity: .mustFix, topic: .layout,
                                        message: overhang.isPicture
                                            ? String(localized: "A picture is cut off at the \(edge) edge of page \(overhang.page + 1)")
                                            : String(localized: "Text runs off the \(edge) edge of page \(overhang.page + 1)"),
                                        detail: String(localized: "\(amount) of it is beyond the paper."), locations: place.map { [$0] } ?? []))
            }
        }

        // Lines and tables wider than their column, from TeX's log.
        var boxes: [(amount: Double, isTall: Bool, isTable: Bool, location: Location?)] = []
        for entry in result.entries where entry.severity == .badBox {
            let string = entry.message as NSString
            guard let match = Self.matches(Self.boxPattern, in: entry.message).first, let amount = Double(string.substring(with: match.range(at: 2))), amount > 1 else { continue }
            let place = location(of: entry, in: result)
            // Already told, if it is in the same paragraph as something cut off.
            if let place, beyond.contains(where: { other in
                guard other.file == place.file, abs(other.line - place.line) <= 50, let source = sources.first(where: { $0.file == place.file }) else { return false }
                return (min(other.line, place.line)...max(other.line, place.line)).allSatisfy { !source.lineText($0).isEmpty }
            }) { continue }
            let isTable = result.log.contains(entry.message + " in alignment at lines \(entry.line ?? -1)--")
            if let place, let index = boxes.firstIndex(where: { $0.location?.file == place.file && $0.location?.line == place.line }) {
                if boxes[index].amount < amount { boxes[index].amount = amount }
                continue
            }
            boxes.append((amount * 25.4 / 72.27, string.substring(with: match.range(at: 1)) == "v", isTable, place))
        }
        var slight: [Location] = []
        for box in boxes {
            if box.amount < 1, !box.isTall, let place = box.location {
                slight.append(place)
                continue
            }
            let amount = Self.millimetres(box.amount)
            let message = box.isTall ? String(localized: "The contents of a page are \(amount) too tall for it")
                : box.isTable ? String(localized: "This table is \(amount) too wide for the page’s text")
                : String(localized: "A line here sticks out by \(amount)")
            findings.append(Finding(id: "overfull:\(box.location?.lineText ?? entryID(box.amount))", severity: box.amount < 1 ? .note : .worthALook, topic: .layout, message: message,
                                    detail: box.isTall ? nil : String(localized: "TeX found no good place to break it. Rewording it usually helps."), locations: box.location.map { [$0] } ?? []))
        }
        if !slight.isEmpty {
            findings.append(Finding(id: "overfull:slight:" + slight.map(\.lineText).joined(separator: "|"), severity: .note, topic: .layout,
                                    message: slight.count == 1 ? String(localized: "A line sticks out by less than 1 mm") : String(localized: "\(slight.count) lines stick out by less than 1 mm"),
                                    detail: String(localized: "Hardly visible in print."), locations: slight))
        }
        for entry in result.entries where entry.severity == .warning {
            guard let match = Self.matches(Self.floatPattern, in: entry.message).first, let amount = Double((entry.message as NSString).substring(with: match.range(at: 1))), amount > 1 else { continue }
            let place = location(of: entry, in: result)
            findings.append(Finding(id: "float:\(place?.lineText ?? "")\(Int(amount))", severity: .worthALook, topic: .layout,
                                    message: String(localized: "A figure or table is \(Self.millimetres(amount * 25.4 / 72.27)) too tall for its page"), locations: place.map { [$0] } ?? []))
        }
        return findings
    }

    private func entryID(_ amount: Double) -> String { String(Int(amount * 10)) }

    // MARK: - Leftovers

    private static let leftoverWord = regex(#"(?<![\p{L}\p{N}])(TODO|FIXME|XXX|TBD|TBC)(?![\p{L}\p{N}])|\?\?\?+"#)
    private static let todoCommand = regex(#"\\(todo|TODO|fixme|FIXME|fxnote|fxwarning|fxerror|fxfatal|missingfigure)\*?(?![A-Za-z])\s*(?:\[[^\]]*\])?\s*(?:\{((?:[^{}]|\{[^{}]*\})*)\})?"#)
    private static let fillerCommand = regex(#"\\(lipsum|blindtext|Blindtext|blinddocument|Blinddocument|kant)(?![A-Za-z])"#)
    private static let fillerText = regex(#"lorem\s+ipsum"#, .caseInsensitive)
    private static let placeholder = regex(#"⟨[a-z]+⟩|(?<!\p{L})(?:Your Name(?: Here)?|Author Name|First(?:name)? Last(?:name)?|Your (?:Title|University|Institution|Affiliation)|Title (?:of the Paper|Goes Here)|Student Name|Insert [a-z ]{3,30} here)(?!\p{L})"#)
    private static let emptyBox = regex(#"\{\\centering Figure\}\}|\\address\{Street \\\\ City \\\\ Country\}|\{Recipient \\\\ Street \\\\ City\}"#)
    private static let classOptions = regex(#"\\documentclass\s*\[([^\]]*)\]"#)
    private static let packageLoad = regex(#"\\usepackage\s*(?:\[([^\]]*)\])?\s*\{([^{}]+)\}"#)
    private static let includeOnly = regex(#"\\includeonly\s*\{"#)
    private static let noteToSelf = regex(
        #"\b(?:TODO|FIXME|XXX|HACK|TBD|TBC)\b|\?\?\?|\b(?:fix (?:this|me|later|it)|check (?:this|that|with|again|if|whether)|double[- ]check|not sure|needs? to|don['’]?t forget|remember to|rewrite|rephrase|reword|come back to|is this (?:right|correct|true)|finish this|citation needed|needs? (?:a )?(?:citation|source)|ask (?:the |my |prof|dr))\b"#,
        .caseInsensitive)
    private static let emptyEnvironment = regex(#"\\begin\{(proof|solution|answer|abstract|figure\*?|table\*?|itemize|enumerate|theorem|lemma|definition|frame)\}(?:\[[^\]]*\])?(?:\s|\\centering|\\label\{[^{}]*\})*\\end\{\1\}"#)
    private static let emptyCaption = regex(#"\\caption\*?(?:\[[^\]]*\])?\{\s*\}"#)

    func leftoverFindings() -> [FinalCheckFinding] {
        var findings: [Finding] = []
        func add(_ id: String, _ severity: Finding.Severity, _ message: String, _ detail: String?, _ place: Location?) {
            if let index = findings.firstIndex(where: { $0.id == id }) {
                if let place { findings[index].locations.append(place) }
            } else {
                findings.append(Finding(id: id, severity: severity, topic: .leftovers, message: message, detail: detail, locations: place.map { [$0] } ?? []))
            }
        }
        let packages = Self.matches(Self.packageLoad, in: preamble).flatMap { match -> [(name: String, options: [String])] in
            let options = match.range(at: 1).location == NSNotFound ? [] : Self.items((preamble as NSString).substring(with: match.range(at: 1)))
            return Self.items((preamble as NSString).substring(with: match.range(at: 2))).map { ($0, options) }
        }
        let todosAreHidden = packages.contains { $0.name == "todonotes" && ($0.options.contains("disable") || $0.options.contains("disable=true")) }
        // "todo" is a word in some languages, which titles write in capitals.
        let isIberian = ["spanish", "portuguese", "portuges", "brazilian", "brazil", "galician"].contains(languageName ?? "")
        let templates = Self.templateLines

        for source in sources {
            let string = source.active as NSString
            let length = string.length
            let body = source.bodyStart
            func offset(_ range: NSRange) -> Location { source.location(at: range.location, match: string.substring(with: range)) }

            if !todosAreHidden {
                for match in Self.matches(Self.todoCommand, in: source.active, from: body) {
                    let command = string.substring(with: match.range(at: 1))
                    let note = match.range(at: 2).location == NSNotFound ? "" : OutlineParser.cleanTitle(string.substring(with: match.range(at: 2)))
                    add("todo:\(note):\(source.lineText(source.line(at: match.range.location)))", .mustFix,
                        command == "missingfigure" ? String(localized: "A figure is still to be made") : String(localized: "A to-do note is still in the document"),
                        note.isEmpty ? nil : "‘\(note)’", source.location(at: match.range.location, match: "\\" + command))
                }
            }
            // In the words a reader sees; ??? may be in a formula.
            let prose = source.prose as NSString
            for match in Self.matches(Self.leftoverWord, in: source.prose) {
                let word = prose.substring(with: match.range)
                if word == "TODO", isIberian { continue }
                let isPlain = word == "TODO" || word == "FIXME"
                add("word:\(word):\(source.lineText(source.line(at: match.range.location)))", isPlain ? .mustFix : .worthALook,
                    String(localized: "‘\(word)’ is still in the text"), nil, source.location(at: match.range.location, match: word))
            }
            for region in LaTeXTokenizer.scan(string, range: NSRange(location: body, length: max(length - body, 0))).regions {
                let found = string.range(of: "???", range: region.range)
                if found.location != NSNotFound { add("word:???:\(source.lineText(source.line(at: found.location)))", .worthALook, String(localized: "‘???’ is still in a formula"), nil, offset(found)) }
            }
            for match in Self.matches(Self.fillerCommand, in: source.active, from: body) {
                add("filler:\\\(string.substring(with: match.range(at: 1)))", .mustFix, String(localized: "Filler text is still in the document: \(string.substring(with: match.range))"),
                    String(localized: "It prints paragraphs of made-up text."), offset(match.range))
            }
            for match in Self.matches(Self.fillerText, in: source.active, from: body) { add("filler:lorem", .mustFix, String(localized: "“Lorem ipsum” filler text is still in the document"), nil, offset(match.range)) }
            for match in Self.matches(Self.placeholder, in: source.active) {
                let text = string.substring(with: match.range)
                add("placeholder:\(text)", .mustFix, String(localized: "A placeholder was never filled in: ‘\(text)’"), nil, offset(match.range))
            }
            for match in Self.matches(Self.emptyBox, in: source.active) {
                let isFigure = string.substring(with: match.range).contains("Figure")
                add("template:\(string.substring(with: match.range))", .mustFix, isFigure ? String(localized: "A figure is still an empty box") : String(localized: "An address is still the template’s"), nil, offset(match.range))
            }

            // Lines exactly as TexLab's templates have them, a paragraph at a time.
            var lastLine = -10, lastID = ""
            for line in stride(from: source.line(at: body), through: source.lineCount, by: 1) {
                let text = source.lineText(line)
                guard templates.contains(text) else { continue }
                if line - lastLine > 2 {
                    lastID = "template:\(text)"
                    let shown = OutlineParser.cleanTitle(text)
                    add(lastID, .mustFix, String(localized: "Sample text from the template is still here"), "‘\(shown.count > 70 ? String(shown.prefix(69)) + "…" : shown)’", source.location(line: line))
                }
                lastLine = line
            }

            for match in Self.matches(Self.emptyEnvironment, in: source.active, from: body) {
                let name = string.substring(with: match.range(at: 1)).replacingOccurrences(of: "*", with: "")
                add("empty:\(name):\(line(after: match.range, in: source))", .worthALook, String(localized: "There is an empty \(name) here"), nil, source.location(at: match.range.location, match: "\\begin{\(string.substring(with: match.range(at: 1)))}"))
            }
            for match in Self.matches(Self.emptyCaption, in: source.active, from: body) {
                add("caption:\(line(after: match.range, in: source))", .worthALook, String(localized: "A caption is empty"), nil, offset(match.range))
            }
        }

        // Draft settings.
        let main = sources[0]
        func inPreamble(_ match: NSTextCheckingResult, _ text: String) -> Location { main.location(at: match.range.location, match: text) }
        if let match = Self.matches(Self.classOptions, in: preamble).first,
           Self.items((preamble as NSString).substring(with: match.range(at: 1))).contains(where: { ["draft", "draft=true"].contains($0.replacingOccurrences(of: " ", with: "")) }) {
            add("draft:class", .mustFix, String(localized: "The document is in draft mode"), String(localized: "Pictures are left out and long lines are marked with black bars. Remove “draft” from the document class."), inPreamble(match, "draft"))
        }
        for match in Self.matches(Self.packageLoad, in: preamble) {
            let options = match.range(at: 1).location == NSNotFound ? [] : Self.items((preamble as NSString).substring(with: match.range(at: 1)))
            let names = Self.items((preamble as NSString).substring(with: match.range(at: 2)))
            if options.contains("draft") || options.contains("draft=true") {
                add("draft:\(names.joined())", .mustFix, String(localized: "The package \(names.joined(separator: ", ")) is in draft mode"), String(localized: "Remove “draft” from its options."), inPreamble(match, "draft"))
            }
            for name in names where ["showkeys", "showlabels", "showframe", "draftwatermark", "layouts"].contains(name) {
                add("draft:\(name)", .worthALook, String(localized: "The package \(name) is for working on a document"), name == "draftwatermark" ? String(localized: "It prints a watermark on every page.") : String(localized: "It prints guides or label names on the pages."), inPreamble(match, name))
            }
            if options.contains("showframe") { add("draft:showframe", .worthALook, String(localized: "The page’s frame is printed"), String(localized: "Remove “showframe” from the options."), inPreamble(match, "showframe")) }
        }
        if let match = Self.matches(Self.includeOnly, in: preamble).first {
            add("draft:includeonly", .mustFix, String(localized: "Some chapters are left out"), String(localized: "\\includeonly typesets only the chapters it names. Remove it for the whole document."), inPreamble(match, "\\includeonly"))
        }

        findings += emptySections()

        // Comments don't print, but the file may be handed in too.
        let notes = sources.flatMap { source in
            source.comments.compactMap { comment -> Location? in
                guard comment.text.range(of: #"^\s*!\s*TEX"#, options: [.regularExpression, .caseInsensitive]) == nil, !Self.matches(Self.noteToSelf, in: comment.text).isEmpty else { return nil }
                let text = comment.text.trimmingCharacters(in: CharacterSet(charactersIn: "% \t"))
                return source.location(at: comment.location, match: text, name: text.count > 50 ? String(text.prefix(49)) + "…" : text)
            }
        }
        if !notes.isEmpty {
            findings.append(Finding(id: "comments:" + notes.compactMap(\.name).joined(separator: "|"), severity: .note, topic: .leftovers,
                                    message: notes.count == 1 ? String(localized: "A comment looks like a note to yourself: ‘\(notes[0].name ?? "")’") : String(localized: "\(notes.count) comments look like notes to yourself"),
                                    detail: String(localized: "Comments don’t print. They matter if you hand in the source too."), locations: notes))
        }
        return findings
    }

    private func line(after range: NSRange, in source: FinalCheckSource) -> String {
        // Two empty proofs differ in what comes before them.
        let line = source.line(at: range.location)
        return source.lineText(max(line - 1, 1)) + source.lineText(line)
    }

    /// The sentences TexLab's templates start a document with. Title pages and settings stay
    /// in a finished document, so only the text to write over counts.
    private static let templateLines: Set<String> = {
        var lines: Set<String> = []
        for template in DocumentTemplate.allCases {
            for file in template.projectFiles where file.path.hasSuffix(".tex") {
                var text = file.text
                if let begin = text.range(of: "\\begin{document}") { text = String(text[begin.upperBound...]) }
                var isTitlePage = false
                for line in text.components(separatedBy: "\n") {
                    if line.contains("\\begin{titlepage}") { isTitlePage = true }
                    defer { if line.contains("\\end{titlepage}") { isTitlePage = false } }
                    let trimmed = line.replacingOccurrences(of: "⟨bib⟩", with: "").replacingOccurrences(of: "⟨nobib⟩", with: "").trimmingCharacters(in: .whitespaces)
                    guard !isTitlePage, !trimmed.hasPrefix("%"), !trimmed.contains("⟨") else { continue }
                    let plain = OutlineParser.cleanTitle(trimmed.replacingOccurrences(of: #"\$[^$]*\$"#, with: "", options: .regularExpression))
                    let words = plain.split(separator: " ").filter { $0.filter(\.isLetter).count >= 2 }
                    if words.count >= 4 || ["The one thing to remember.", "What comes next."].contains(where: trimmed.contains) { lines.insert(trimmed) }
                }
            }
        }
        return lines
    }()

    private static let headingCommand = regex(#"\\(part|chapter|section|subsection|subsubsection)\*?\s*(?:\[[^\]]*\])?\s*\{"#)
    private static let layoutCommand = regex(#"\\(?:(?:label|vspace|hspace|addcontentsline|markboth|markright|thispagestyle|pagestyle|setcounter|index)\*?(?:\s*\{[^{}]*\})+|(?:clearpage|newpage|cleardoublepage|medskip|bigskip|smallskip|noindent|par|centering|appendix|backmatter|mainmatter|phantomsection)(?![A-Za-z]))"#)

    /// Headings with nothing below them before the next one, across files.
    private func emptySections() -> [FinalCheckFinding] {
        struct Heading { var level: Int; var title: String; var location: Location }
        let levels = ["part": 0, "chapter": 1, "section": 2, "subsection": 3, "subsubsection": 4]
        var open: Heading?
        var findings: [Finding] = []
        func close(before level: Int) {
            guard let heading = open else { return }
            open = nil
            // A chapter that starts with a section isn't empty.
            guard level <= heading.level else { return }
            findings.append(Finding(id: "section:\(heading.title)", severity: .worthALook, topic: .leftovers, message: String(localized: "The section ‘\(heading.title)’ is empty"),
                                    detail: String(localized: "Nothing follows its heading."), locations: [heading.location]))
        }
        func text(_ part: String) {
            guard open != nil else { return }
            let rest = Self.layoutCommand.stringByReplacingMatches(in: part, range: NSRange(location: 0, length: (part as NSString).length), withTemplate: "")
            if rest.contains(where: { !$0.isWhitespace && $0 != "{" && $0 != "}" }) { open = nil }
        }
        var visiting: Set<String> = []
        func walk(_ source: FinalCheckSource) {
            guard visiting.insert(Self.key(source.file)).inserted else { return }
            defer { visiting.remove(Self.key(source.file)) }
            let string = source.active as NSString
            var events: [(range: NSRange, heading: Int?, url: URL?)] = []
            for match in Self.matches(Self.headingCommand, in: source.active, from: source.bodyStart) {
                var depth = 1, end = NSMaxRange(match.range)
                while end < string.length, depth > 0 {
                    let c = string.character(at: end)
                    if c == Char.backslash { end += 1 } else if c == Char.openBrace { depth += 1 } else if c == Char.closeBrace { depth -= 1 }
                    end += 1
                }
                events.append((NSRange(location: match.range.location, length: min(end, string.length) - match.range.location), levels[string.substring(with: match.range(at: 1))], nil))
            }
            if let file = source.file, let folder {
                for inclusion in DocumentStructure.inclusions(in: source.active, of: file, mainFolder: folder) where inclusion.location >= source.bodyStart {
                    let line = string.range(of: "}", range: NSRange(location: inclusion.location, length: string.length - inclusion.location))
                    events.append((NSRange(location: inclusion.location, length: max(NSMaxRange(line) - inclusion.location, 1)), nil, inclusion.url))
                }
            }
            var position = source.bodyStart
            for event in events.sorted(by: { $0.range.location < $1.range.location }) where event.range.location >= position {
                text(string.substring(with: NSRange(location: position, length: event.range.location - position)))
                position = NSMaxRange(event.range)
                if let level = event.heading {
                    close(before: level)
                    let heading = string.substring(with: event.range)
                    let title = OutlineParser.cleanTitle(heading.range(of: "{").map { String(heading[$0.lowerBound...]) } ?? heading)
                    open = Heading(level: level, title: title, location: source.location(at: event.range.location, match: heading.contains("\n") ? nil : heading))
                } else if let url = event.url {
                    if let part = sources.first(where: { Self.key($0.file) == SourceMap.canonicalPath(url) }) { walk(part) } else { open = nil }
                }
            }
            let rest = string.substring(from: min(position, string.length)).replacingOccurrences(of: "\\end{document}", with: "")
            text(rest)
        }
        walk(sources[0])
        close(before: 0)
        return findings
    }

    // MARK: - Title and author

    private static let titleBlock = regex(#"\\begin\{(?:titlepage|center|frontmatter)\}|\\(?:titlepage|centering|Large|LARGE|huge|Huge|maketitle|titlepage|makecover|opening)(?![A-Za-z])"#)

    func titleFindings() -> [FinalCheckFinding] {
        let main = sources[0]
        guard main.bodyStart > 0 else { return [] }
        let texts = FinalCheckSource.preambleTexts(in: main.active)
        let body = (main.active as NSString).substring(from: main.bodyStart)
        let usesMakeTitle = sources.contains { $0.active.range(of: #"\\(maketitle|titlepage)(?![A-Za-z])"#, options: .regularExpression) != nil }
        var findings: [Finding] = []
        func add(_ id: String, _ message: String, _ detail: String?, _ offset: Int?, _ match: String? = nil) {
            findings.append(Finding(id: id, severity: .worthALook, topic: .writing, message: message, detail: detail, locations: [main.location(at: offset ?? main.bodyStart, match: match)]))
        }
        /// What \title{\papertitle} comes to: nil if it isn't set, "" if it is empty.
        func value(_ name: String) -> (text: String, location: Int)? {
            guard var found = texts.last(where: { $0.name == name }) else { return nil }
            for _ in 0..<3 {
                let inner = found.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard inner.hasPrefix("\\"), let definition = texts.last(where: { $0.name == inner }) else { break }
                found = definition
            }
            return (found.text.trimmingCharacters(in: .whitespacesAndNewlines), found.location)
        }
        if usesMakeTitle {
            for (name, missing, empty) in [
                ("title", String(localized: "The document has no title"), String(localized: "The title is empty")),
                ("author", String(localized: "The document has no author"), String(localized: "The author is empty")),
            ] {
                // Classes of journals have commands of their own, such as \IEEEauthorblockN.
                if let value = value(name) {
                    if value.text.isEmpty { add("no\(name)", empty, nil, value.location, "\\\(name)") }
                } else if main.active.range(of: "\\\\[A-Za-z]*\(name)[A-Za-z]*\\s*[\\[{]", options: .regularExpression) == nil {
                    let at = (main.active as NSString).range(of: "\\maketitle")
                    add("no\(name)", missing, String(localized: "Add \\\(name){…} before \\begin{document}."), at.location == NSNotFound ? nil : at.location, "\\maketitle")
                }
            }
        } else {
            // Made by hand, as TexLab's templates do: the details must be filled in.
            for text in texts where text.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let name = text.name.lowercased()
                guard name.hasSuffix("title") || name.hasSuffix("author"), (body as NSString).range(of: text.name).location != NSNotFound else { continue }
                add(name.hasSuffix("title") ? "notitle" : "noauthor", name.hasSuffix("title") ? String(localized: "The title is empty") : String(localized: "The author is empty"), nil, text.location, text.name)
            }
            if value("title") != nil {
                add("titleunused", String(localized: "The title is set but never printed"), String(localized: "Add \\maketitle where it should appear."), (main.active as NSString).range(of: "\\title").location, "\\title")
            } else {
                let opening = ([body] + sources.dropFirst().prefix(1).map(\.active)).map { String($0.prefix(1500)) }.joined()
                let isLetter = preamble.range(of: #"\\documentclass[^{}]*\{(?:letter|scrlttr2|standalone|minimal)\}"#, options: .regularExpression) != nil
                if !isLetter, Self.matches(Self.titleBlock, in: opening).isEmpty {
                    add("notitle", String(localized: "The document has no title or author"), String(localized: "Add \\title, \\author and \\maketitle, unless it goes without."), nil)
                }
            }
        }
        for text in texts where text.name.lowercased().hasSuffix("title") && text.text == "Untitled" {
            add("untitled", String(localized: "The title is still “Untitled”"), nil, text.location, "Untitled")
        }
        return findings
    }

    // MARK: - Writing

    func repeatedWordFindings() -> [FinalCheckFinding] {
        sources.flatMap { source in
            FinalCheckWriting.repeatedWords(in: source).map { item in
                Finding(id: "repeated:\(item.word):\(item.location.lineText)", severity: .worthALook, topic: .writing,
                        message: String(localized: "‘\(item.word)’ is there twice in a row"), locations: [item.location])
            }
        }
    }

    private static let definedName = regex(#"\\([A-Za-z]{3,})"#)

    func spellingFindings(available: Set<String>, check: FinalChecker.Spelling) async -> [FinalCheckFinding] {
        guard !available.isEmpty else { return [] }
        let language = FinalCheckLanguage.of(preamble: preamble, prose: sources.map(\.prose).joined(separator: "\n"), available: available)
        guard !language.codes.isEmpty else {
            return [Finding(id: "nospelling", severity: .note, topic: .writing, message: String(localized: "The spelling wasn’t checked: this Mac has no dictionary for \(language.name ?? "")"))]
        }
        var known = sources.reduce(into: Set<String>()) { $0.formUnion($1.knownWords) }
        // Filler text is one finding, not a misspelling a word.
        for source in sources {
            let prose = source.prose as NSString
            for match in Self.matches(Self.fillerText, in: source.prose) {
                let rest = prose.substring(from: match.range.location).components(separatedBy: "\n\n")[0]
                for word in rest.components(separatedBy: CharacterSet.letters.inverted) { known.insert(word.lowercased()) }
            }
        }
        for entry in bibliography {
            for word in (entry.authors + " " + entry.title + " " + entry.key).components(separatedBy: CharacterSet.letters.inverted) { known.insert(word.lowercased()) }
        }
        let uses = FinalCheckWriting.words(in: sources, known: known)
        let wrong = await check(uses.keys.sorted(), language)
        let total = uses.values.reduce(0) { $0 + $1.count }
        if wrong.count > 40, wrong.count * 3 > uses.count {
            // Not a hundred mistakes, but another language.
            return [Finding(id: "wronglanguage", severity: .worthALook, topic: .writing, message: String(localized: "\(wrong.count) of \(total) words aren’t in the \(language.name ?? "English") dictionary"),
                            detail: String(localized: "The document may be in another language than the one its preamble names, so its spelling wasn’t checked."))]
        }
        return wrong.compactMap { item in
            guard let use = uses[item.word], let first = use.locations.first else { return nil }
            // Names, and terms used again and again, are rarely mistakes.
            let isTerm = use.isName || (use.count >= 3 && item.suggestion == nil)
            let message = use.count == 1 ? String(localized: "‘\(item.word)’ isn’t in the dictionary") : String(localized: "‘\(item.word)’ isn’t in the dictionary, and is used \(use.count) times")
            return Finding(id: "spelling:\(item.word.lowercased())", severity: isTerm ? .note : .worthALook, topic: .writing, message: message,
                           detail: isTerm ? String(localized: "It looks like a name or a term.") : item.suggestion.map { String(localized: "Perhaps ‘\($0)’.") },
                           locations: [first] + use.locations.dropFirst(), word: item.word)
        }
    }

    // MARK: - Order

    /// By seriousness, then what it is about, then where it is in the document.
    func ordered(_ findings: [FinalCheckFinding]) -> [FinalCheckFinding] {
        var seen: Set<String> = []
        let places = Dictionary(sources.enumerated().map { (Self.key($1.file), $0) }, uniquingKeysWith: { first, _ in first })
        func rank(_ finding: FinalCheckFinding) -> (Int, Int, Int, Int) {
            let place = finding.locations.first
            return (finding.severity.rawValue, finding.topic.rawValue, place.map { places[Self.key($0.file)] ?? 999 } ?? -1, place?.line ?? 0)
        }
        return findings.filter { seen.insert($0.id).inserted }.sorted { rank($0) < rank($1) }
    }
}
