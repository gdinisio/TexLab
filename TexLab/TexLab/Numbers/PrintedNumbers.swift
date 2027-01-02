//
//  PrintedNumbers.swift
//  TexLab
//

import Foundation

// External TexLab specialist
/// The numbers TeX saved the last time it typeset a document, from its .aux files and, with
/// biblatex, its .bbl.
nonisolated struct PrintedNumbers: Sendable {
    nonisolated struct Label: Sendable, Equatable {
        var number: String
        var page: String
        /// The heading or caption it's in, for `\nameref`.
        var title: String
        /// What it numbers: hyperref's name for it, such as `figure`, and cleveref's.
        var anchor: String
        var type: String?
    }

    /// A line of the table of contents or a list of figures or tables.
    nonisolated struct Entry: Sendable, Equatable {
        var kind: String
        var number: String?
        var title: String
    }

    nonisolated struct Citation: Sendable, Equatable {
        /// The number in the bibliography, or the label of alphabetic styles.
        var number: String?
        var authors: String?
        var year: String?
    }

    var labels: [String: Label] = [:]
    var entries: [Entry] = []
    var citations: [String: Citation] = [:]
    /// The .bst file, whose punctuation natbib follows.
    var bibliographyStyle = ""

    init(buildDirectory: URL, jobName: String) {
        read("\(jobName).aux", in: buildDirectory, depth: 0)
        if citations.isEmpty, let source = Self.contents(buildDirectory.appending(path: "\(jobName).bbl")) {
            readBiblatex(source)
        }
    }

    private static func contents(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count < 20_000_000 else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static let linePattern = try! NSRegularExpression(
        pattern: #"^\\(newlabel|bibcite|@writefile|@input|bibstyle)\s*(?=\{)"#, options: [.anchorsMatchLines]
    )

    private mutating func read(_ name: String, in directory: URL, depth: Int) {
        guard depth < 4, !name.contains(".."), let source = Self.contents(directory.appending(path: name)) else { return }
        let string = source as NSString
        for match in Self.linePattern.matches(in: source, range: NSRange(location: 0, length: string.length)) {
            let command = string.substring(with: match.range(at: 1))
            let arguments = Self.groups(in: string, from: NSMaxRange(match.range), limit: 2)
            guard let first = arguments.first else { continue }
            switch command {
            case "@input":
                // The .aux of a file read with \include.
                read(first, in: directory, depth: depth + 1)
            case "bibstyle":
                bibliographyStyle = first
            case "newlabel" where arguments.count == 2:
                readLabel(first, arguments[1])
            case "bibcite" where arguments.count == 2:
                let parts = Self.groups(in: arguments[1] as NSString, from: 0, limit: 4)
                if parts.count == 4 {
                    // natbib: {number}{year}{{short authors}}{{all authors}}
                    citations[first] = Citation(number: Self.plain(parts[0]), authors: Self.plain(parts[2]), year: Self.plain(parts[1]))
                } else {
                    citations[first] = Citation(number: Self.plain(arguments[1]))
                }
            case "@writefile" where arguments.count == 2:
                if let entry = Self.entry(arguments[1]) { entries.append(entry) }
            default:
                break
            }
        }
    }

    private mutating func readLabel(_ key: String, _ value: String) {
        let parts = Self.groups(in: value as NSString, from: 0, limit: 5)
        guard parts.count >= 2 else { return }
        if key.hasSuffix("@cref") {
            // [figure][3][]3
            let name = String(key.dropLast(5))
            if parts[0].hasPrefix("["), let end = parts[0].firstIndex(of: "]") {
                labels[name]?.type = String(parts[0][parts[0].index(after: parts[0].startIndex)..<end])
            }
            return
        }
        guard let number = parts[0].isEmpty ? "" : Self.plain(parts[0]) else { return }
        let anchor = parts.count > 3 ? parts[3].split(separator: ".").first.map(String.init) ?? "" : ""
        labels[key] = Label(number: number, page: Self.plain(parts[1]) ?? "", title: parts.count > 2 ? OutlineParser.cleanTitle(parts[2]) : "", anchor: anchor)
    }

    /// `\contentsline {section}{\numberline {1}Introduction}{1}{section.1}`
    private static func entry(_ source: String) -> Entry? {
        let string = source as NSString
        let command = string.range(of: "\\contentsline")
        guard command.location != NSNotFound else { return nil }
        let parts = groups(in: string, from: NSMaxRange(command), limit: 2)
        guard parts.count == 2 else { return nil }
        let text = parts[1] as NSString
        for name in ["\\numberline", "\\chapternumberline", "\\partnumberline"] {
            let found = text.range(of: name)
            guard found.location != NSNotFound else { continue }
            var end = 0
            let number = groups(in: text, from: NSMaxRange(found), limit: 1, end: &end).first
            return Entry(kind: parts[0], number: number.flatMap(plain), title: text.substring(from: min(end, text.length)))
        }
        let ams = text.range(of: "\\tocsection")
        if ams.location != NSNotFound {
            let pieces = groups(in: text, from: NSMaxRange(ams), limit: 3)
            return Entry(kind: parts[0], number: pieces.count == 3 ? plain(pieces[1]) : nil, title: pieces.last ?? "")
        }
        // A part: I\hspace {1em}Title
        let gap = text.range(of: "\\hspace")
        if parts[0] == "part", gap.location != NSNotFound {
            return Entry(kind: parts[0], number: plain(text.substring(to: gap.location)), title: "\\")
        }
        return Entry(kind: parts[0], number: nil, title: parts[1])
    }

    // MARK: - biblatex

    private static let entryPattern = try! NSRegularExpression(pattern: #"\\entry\{([^{}]+)\}[\s\S]*?\\endentry"#)
    private static let fieldPattern = try! NSRegularExpression(pattern: #"\\field\{(labelalpha|extraalpha|year|extradate|labelprefix)\}\{([^{}]*)\}"#)
    private static let namePattern = try! NSRegularExpression(pattern: #"\\name\{(author|editor|translator)\}\{(\d+)\}"#)
    private static let familyPattern = try! NSRegularExpression(pattern: #"family=\{((?:[^{}]|\{[^{}]*\})*)\}"#)

    private mutating func readBiblatex(_ source: String) {
        var number = 0
        let string = source as NSString
        for match in Self.entryPattern.matches(in: source, range: NSRange(location: 0, length: string.length)) {
            let key = string.substring(with: match.range(at: 1))
            guard citations[key] == nil else { continue }
            number += 1
            let body = string.substring(with: match.range) as NSString
            let whole = NSRange(location: 0, length: body.length)
            var fields: [String: String] = [:]
            for field in Self.fieldPattern.matches(in: body as String, range: whole) {
                fields[body.substring(with: field.range(at: 1))] = body.substring(with: field.range(at: 2))
            }
            func letter(_ name: String) -> String {
                fields[name].flatMap { Int($0) }.map { VisualScanner.letters($0, uppercase: false) } ?? ""
            }
            var citation = Citation(number: fields["labelalpha"].map { $0 + letter("extraalpha") } ?? (fields["labelprefix"] ?? "") + String(number))
            citation.year = fields["year"].map { $0 + letter("extradate") }
            if let name = Self.namePattern.firstMatch(in: body as String, range: whole) {
                let count = Int(body.substring(with: name.range(at: 2))) ?? 0
                let rest = NSRange(location: NSMaxRange(name.range), length: body.length - NSMaxRange(name.range))
                let families = Self.familyPattern.matches(in: body as String, range: rest).prefix(count).compactMap { Self.plain(body.substring(with: $0.range(at: 1))) }
                if families.count == count, let first = families.first {
                    citation.authors = switch count {
                    case 1: first
                    case 2: families.joined(separator: " and ")
                    case 3: "\(first), \(families[1]), and \(families[2])"
                    default: first + " et al."
                    }
                }
            }
            citations[key] = citation
        }
    }

    // MARK: - Reading TeX

    private static func groups(in string: NSString, from start: Int, limit: Int) -> [String] {
        var end = 0
        return groups(in: string, from: start, limit: limit, end: &end)
    }

    /// The braced groups that follow one another from `start`.
    private static func groups(in string: NSString, from start: Int, limit: Int, end: inout Int) -> [String] {
        var groups: [String] = []
        var index = start
        while groups.count < limit {
            while index < string.length, Char.isWhitespace(string.character(at: index)) { index += 1 }
            guard index < string.length, string.character(at: index) == Char.openBrace else { break }
            let open = index + 1
            var depth = 1
            index = open
            while index < string.length {
                let character = string.character(at: index)
                if character == Char.backslash { index += 1 }
                if character == Char.openBrace { depth += 1 }
                if character == Char.closeBrace { depth -= 1 }
                if depth == 0 { break }
                index += 1
            }
            guard depth == 0 else { break }
            groups.append(string.substring(with: NSRange(location: open, length: index - open)))
            index += 1
        }
        end = index
        return groups
    }

    /// A number or name as plain text, or nil when there's markup in it this can't read.
    private static func plain(_ source: String) -> String? {
        let text = source.replacingOccurrences(of: #"\\(?:relax|protect|nobreakspace|bibnamedelim[a-d])(?![A-Za-z])\s*"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "").replacingOccurrences(of: "~", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty || text.contains("\\") || text.contains("$") ? nil : text
    }
}
